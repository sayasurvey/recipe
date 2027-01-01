import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/auth/data/auth_service.dart';
import 'package:recipe_pocket/features/auth/domain/app_user.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/settings/presentation/settings_screen.dart';

class _FakeSettingsUser extends Fake implements User {
  @override
  String get uid => 'settings-uid';

  @override
  String? get displayName => 'テスト太郎';

  @override
  String? get email => 'taro@example.com';

  @override
  String? get photoURL => null;
}

class _FakeSettingsAuthService extends Fake implements AuthService {
  int signOutCallCount = 0;
  int deleteAccountCallCount = 0;
  Future<void> Function()? onSignOut;
  Future<void> Function()? onDeleteAccount;

  @override
  Future<void> signOut() async {
    signOutCallCount++;
    if (onSignOut != null) {
      await onSignOut!();
    }
  }

  @override
  Future<void> deleteAccount() async {
    deleteAccountCallCount++;
    if (onDeleteAccount != null) {
      await onDeleteAccount!();
    }
  }
}

void main() {
  late _FakeSettingsAuthService fakeAuthService;

  setUp(() {
    fakeAuthService = _FakeSettingsAuthService();
  });

  Widget buildSubject({MonthlyAiUsage? monthlyAiUsage}) {
    final user = _FakeSettingsUser();
    final appUser = AppUser(
      uid: 'settings-uid',
      displayName: 'テスト太郎',
      email: 'taro@example.com',
      monthlyAiUsage:
          monthlyAiUsage ??
          MonthlyAiUsage(
            yearMonth: MonthlyAiUsage.currentEmpty().yearMonth,
            extractCount: 3,
            imageGenCount: 2,
            nutritionCount: 1,
          ),
    );

    return ProviderScope(
      overrides: [
        authServiceProvider.overrideWithValue(fakeAuthService),
        authStateChangesProvider.overrideWith((ref) => Stream.value(user)),
        currentAppUserProvider.overrideWith((ref) => Stream.value(appUser)),
      ],
      child: const MaterialApp(home: SettingsScreen()),
    );
  }

  testWidgets('アカウント情報とAI利用回数サマリーが表示される', (WidgetTester tester) async {
    final currentYearMonth = MonthlyAiUsage.currentEmpty().yearMonth;
    await tester.pumpWidget(buildSubject());
    await tester.pumpAndSettle();

    expect(find.text('テスト太郎'), findsOneWidget);
    expect(find.text('taro@example.com'), findsOneWidget);
    expect(find.text('今月の AI 利用回数（$currentYearMonth）'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets('前月のAI利用回数データが保存されている場合は当月0回として表示される', (WidgetTester tester) async {
    final currentYearMonth = MonthlyAiUsage.currentEmpty().yearMonth;
    await tester.pumpWidget(
      buildSubject(
        monthlyAiUsage: const MonthlyAiUsage(
          yearMonth: '2020-01',
          extractCount: 10,
          imageGenCount: 8,
          nutritionCount: 5,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('今月の AI 利用回数（$currentYearMonth）'), findsOneWidget);
    expect(find.text('0'), findsNWidgets(3));
  });

  testWidgets('ログアウト確定で AuthService.signOut が呼ばれる', (WidgetTester tester) async {
    await tester.pumpWidget(buildSubject());
    await tester.pumpAndSettle();

    await tester.tap(find.text('ログアウト'));
    await tester.pumpAndSettle();

    expect(find.text('ログアウトしますか？'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'ログアウト'));
    await tester.pumpAndSettle();

    expect(fakeAuthService.signOutCallCount, 1);
  });

  testWidgets('アカウント削除確定で AuthService.deleteAccount が呼ばれる', (WidgetTester tester) async {
    await tester.pumpWidget(buildSubject());
    await tester.pumpAndSettle();

    await tester.tap(find.text('アカウント削除（退会）'));
    await tester.pumpAndSettle();

    expect(find.text('アカウントを削除しますか？'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '削除する'));
    await tester.pumpAndSettle();

    expect(fakeAuthService.deleteAccountCallCount, 1);
  });

  testWidgets('処理中はローディングオーバーレイが表示されエラー時は SnackBar が出る', (WidgetTester tester) async {
    final completer = Completer<void>();
    fakeAuthService.onSignOut = () => completer.future;

    await tester.pumpWidget(buildSubject());
    await tester.pumpAndSettle();

    await tester.tap(find.text('ログアウト'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'ログアウト'));
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    completer.completeError(const AuthFailure('ログアウトエラーが発生しました'));
    await tester.pumpAndSettle();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('ログアウトエラーが発生しました'), findsOneWidget);
  });

  testWidgets('利用規約・免責事項ダイアログが表示され閉じられる', (WidgetTester tester) async {
    await tester.pumpWidget(buildSubject());
    await tester.pumpAndSettle();

    await tester.tap(find.text('利用規約・免責事項'));
    await tester.pumpAndSettle();

    expect(find.textContaining('個人の私的利用'), findsOneWidget);
    await tester.tap(find.text('閉じる'));
    await tester.pumpAndSettle();

    expect(find.textContaining('個人の私的利用'), findsNothing);
  });

  testWidgets('currentAppUserProvider がロード中・エラー時は当月0回としてフォールバック表示される', (
    WidgetTester tester,
  ) async {
    final currentYearMonth = MonthlyAiUsage.currentEmpty().yearMonth;
    final user = _FakeSettingsUser();

    // ロード中
    final loadingController = StreamController<AppUser?>();
    addTearDown(loadingController.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWithValue(fakeAuthService),
          authStateChangesProvider.overrideWith((ref) => Stream.value(user)),
          currentAppUserProvider.overrideWith(
            (ref) => loadingController.stream,
          ),
        ],
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pump();

    expect(find.text('今月の AI 利用回数（$currentYearMonth）'), findsOneWidget);
    expect(find.text('0'), findsNWidgets(3));

    // エラー時
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWithValue(fakeAuthService),
          authStateChangesProvider.overrideWith((ref) => Stream.value(user)),
          currentAppUserProvider.overrideWith(
            (ref) => Stream<AppUser?>.error(Exception('load failed')),
          ),
        ],
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pump();

    expect(find.text('今月の AI 利用回数（$currentYearMonth）'), findsOneWidget);
    expect(find.text('0'), findsNWidgets(3));
  });
}
