import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/folders/presentation/folder_providers.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';
import 'package:recipe_pocket/main.dart';

class _FakeUser extends Fake implements User {
  _FakeUser({this.displayName = 'テストユーザー'});

  @override
  String get uid => 'test-uid';

  @override
  final String? displayName;

  @override
  String? get email => 'yona@example.com';

  @override
  String? get photoURL => null;
}

void main() {
  testWidgets('認証状態の読み込み中はローディング表示となりホーム画面が見えない', (WidgetTester tester) async {
    final controller = StreamController<User?>();
    addTearDown(controller.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateChangesProvider.overrideWith((ref) => controller.stream),
        ],
        child: const RecipePocketApp(),
      ),
    );
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('ようこそ、Google ユーザー さん'), findsNothing);
    expect(find.text('Googleでログイン'), findsNothing);
  });

  testWidgets('未ログイン時はログイン画面へリダイレクトされる', (WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateChangesProvider.overrideWith((ref) => Stream.value(null)),
        ],
        child: const RecipePocketApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Recipe Pocket'), findsOneWidget);
    expect(find.text('Googleでログイン'), findsOneWidget);
  });

  testWidgets('ログイン済み時はホーム画面が表示され、タブ切り替えでフォルダ・設定画面へ遷移する', (WidgetTester tester) async {
    final user = _FakeUser(displayName: 'Yona');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateChangesProvider.overrideWith((ref) => Stream.value(user)),
          currentAppUserProvider.overrideWith((ref) => Stream.value(null)),
          recipesProvider.overrideWith((ref) => Stream.value(const [])),
          foldersProvider.overrideWith((ref) => Stream.value(const [])),
        ],
        child: const RecipePocketApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('ようこそ、Yona さん'), findsOneWidget);
    expect(find.text('Googleでログイン'), findsNothing);

    await tester.tap(find.text('フォルダ'));
    await tester.pumpAndSettle();
    expect(find.text('まだフォルダがありません'), findsOneWidget);

    await tester.tap(find.text('設定'));
    await tester.pumpAndSettle();
    expect(find.text('利用規約・免責事項'), findsOneWidget);
  });
}
