import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/auth/data/auth_service.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/auth/presentation/login_screen.dart';

class _FakeLoginAuthService extends Fake implements AuthService {
  int signInCallCount = 0;
  Future<UserCredential?> Function()? onSignIn;

  @override
  Future<UserCredential?> signInWithGoogle() async {
    signInCallCount++;
    return onSignIn != null ? onSignIn!() : null;
  }
}

void main() {
  late _FakeLoginAuthService fakeAuthService;

  setUp(() {
    fakeAuthService = _FakeLoginAuthService();
  });

  Widget buildSubject() {
    return ProviderScope(
      overrides: [
        authServiceProvider.overrideWithValue(fakeAuthService),
      ],
      child: const MaterialApp(home: LoginScreen()),
    );
  }

  testWidgets('ボタンタップで signInWithGoogle が呼ばれる', (WidgetTester tester) async {
    await tester.pumpWidget(buildSubject());

    await tester.tap(find.text('Googleでログイン'));
    await tester.pumpAndSettle();

    expect(fakeAuthService.signInCallCount, 1);
  });

  testWidgets('ローディング中はスピナー表示となり二重タップできない', (WidgetTester tester) async {
    final completer = Completer<UserCredential?>();
    fakeAuthService.onSignIn = () => completer.future;

    await tester.pumpWidget(buildSubject());

    await tester.tap(find.text('Googleでログイン'));
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    expect(fakeAuthService.signInCallCount, 1);

    completer.complete(null);
    await tester.pumpAndSettle();
  });

  testWidgets('エラー発生時に SnackBar が表示される', (WidgetTester tester) async {
    fakeAuthService.onSignIn = () async {
      throw const AuthFailure('ログインに失敗しましたテスト');
    };

    await tester.pumpWidget(buildSubject());

    await tester.tap(find.text('Googleでログイン'));
    await tester.pumpAndSettle();

    expect(find.text('ログインに失敗しましたテスト'), findsOneWidget);
  });
}
