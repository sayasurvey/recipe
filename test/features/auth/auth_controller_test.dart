import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_pocket/features/auth/data/auth_service.dart';
import 'package:recipe_pocket/features/auth/domain/app_user.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';

class _FakeUserCredential extends Fake implements UserCredential {}

class _FakeUser extends Fake implements User {
  _FakeUser({required this.uid, this.displayName});

  @override
  final String uid;

  @override
  final String? displayName;
}

class _FakeAuthService extends Fake implements AuthService {
  Future<UserCredential?> Function()? onSignIn;
  Future<void> Function()? onSignOut;
  Future<void> Function()? onDeleteAccount;
  int watchAppUserCallCount = 0;

  @override
  Stream<User?> get authStateChanges => Stream.value(null);

  @override
  User? get currentUser => null;

  @override
  Stream<AppUser?> watchAppUser(String uid) {
    watchAppUserCallCount++;
    return Stream.value(
      AppUser(
        uid: uid,
        monthlyAiUsage: const MonthlyAiUsage(yearMonth: '2026-12'),
      ),
    );
  }

  @override
  Future<UserCredential?> signInWithGoogle() async {
    return onSignIn != null ? onSignIn!() : null;
  }

  @override
  Future<void> signOut() async {
    if (onSignOut != null) {
      await onSignOut!();
    }
  }

  @override
  Future<void> deleteAccount() async {
    if (onDeleteAccount != null) {
      await onDeleteAccount!();
    }
  }
}

void main() {
  late _FakeAuthService fakeAuthService;
  late ProviderContainer container;

  setUp(() {
    fakeAuthService = _FakeAuthService();
    container = ProviderContainer(
      overrides: [
        authServiceProvider.overrideWithValue(fakeAuthService),
      ],
    );
  });

  tearDown(() {
    container.dispose();
  });

  group('AuthController', () {
    test('signInWithGoogle がキャンセル(null)の場合は false を返しエラーにならない', () async {
      fakeAuthService.onSignIn = () async => null;

      final result = await container
          .read(authControllerProvider.notifier)
          .signInWithGoogle();

      expect(result, isFalse);
      expect(container.read(authControllerProvider).hasError, isFalse);
    });

    test('signInWithGoogle で AuthFailure が発生するとエラーメッセージが state に設定される', () async {
      fakeAuthService.onSignIn = () async {
        throw const AuthFailure('ログインエラー詳細');
      };

      final controller = container.read(authControllerProvider.notifier);
      final result = await controller.signInWithGoogle();

      expect(result, isFalse);
      expect(container.read(authControllerProvider).hasError, isTrue);
      expect(container.read(authControllerProvider).error, 'ログインエラー詳細');

      controller.clearError();
      expect(container.read(authControllerProvider).hasError, isFalse);
    });

    test('signOut の成功時は true を返す', () async {
      final result = await container
          .read(authControllerProvider.notifier)
          .signOut();

      expect(result, isTrue);
      expect(container.read(authControllerProvider).hasError, isFalse);
    });

    test('deleteAccount で想定外例外が発生すると汎用エラーメッセージが設定される', () async {
      fakeAuthService.onDeleteAccount = () async {
        throw Exception('unexpected');
      };

      final result = await container
          .read(authControllerProvider.notifier)
          .deleteAccount();

      expect(result, isFalse);
      expect(container.read(authControllerProvider).hasError, isTrue);
      expect(
        container.read(authControllerProvider).error,
        'アカウント削除に失敗しました。',
      );
    });

    test('signInWithGoogle 成功時は true を返す', () async {
      fakeAuthService.onSignIn = () async => _FakeUserCredential();

      final result = await container
          .read(authControllerProvider.notifier)
          .signInWithGoogle();

      expect(result, isTrue);
      expect(container.read(authControllerProvider).hasError, isFalse);
    });

    test('signOut 失敗時はエラー状態に遷移する', () async {
      fakeAuthService.onSignOut = () async =>
          throw const AuthFailure('ログアウト失敗');

      final result = await container
          .read(authControllerProvider.notifier)
          .signOut();

      expect(result, isFalse);
      expect(container.read(authControllerProvider).hasError, isTrue);
      expect(container.read(authControllerProvider).error, 'ログアウト失敗');
    });

    test('非同期処理中に dispose された場合は false を返し例外を出さない', () async {
      final completer = Completer<UserCredential?>();
      fakeAuthService.onSignIn = () => completer.future;

      final future = container
          .read(authControllerProvider.notifier)
          .signInWithGoogle();
      container.dispose();
      completer.complete(_FakeUserCredential());

      final result = await future;
      expect(result, isFalse);
      // tearDown での再 dispose を安全にするため新コンテナへ差し替え
      container = ProviderContainer();
    });
  });

  group('currentAppUserProvider & resolveUserDisplayName', () {
    test('uid が null のとき null を返し watchAppUser を呼ばない', () async {
      final localContainer = ProviderContainer(
        overrides: [
          authServiceProvider.overrideWithValue(fakeAuthService),
          authStateChangesProvider.overrideWith((ref) => Stream.value(null)),
        ],
      );
      addTearDown(localContainer.dispose);

      final sub = localContainer.listen(currentAppUserProvider, (_, _) {});
      addTearDown(sub.close);

      await localContainer.read(authStateChangesProvider.future);
      final user = await localContainer.read(currentAppUserProvider.future);

      expect(user, isNull);
      expect(fakeAuthService.watchAppUserCallCount, 0);
    });

    test('同一 uid の User 更新では watchAppUser を再購読しない', () async {
      final authStream = StreamController<User?>();
      addTearDown(authStream.close);

      final localContainer = ProviderContainer(
        overrides: [
          authServiceProvider.overrideWithValue(fakeAuthService),
          authStateChangesProvider.overrideWith((ref) => authStream.stream),
        ],
      );
      addTearDown(localContainer.dispose);

      final sub = localContainer.listen(currentAppUserProvider, (_, _) {});
      addTearDown(sub.close);

      authStream.add(_FakeUser(uid: 'same-uid', displayName: 'A'));
      await Future<void>.delayed(Duration.zero);
      authStream.add(_FakeUser(uid: 'same-uid', displayName: 'B'));
      await Future<void>.delayed(Duration.zero);

      expect(fakeAuthService.watchAppUserCallCount, 1);
    });

    test('resolveUserDisplayName は未設定・空文字で共通フォールバックを返す', () {
      expect(resolveUserDisplayName(null), defaultUserDisplayName);
      expect(
        resolveUserDisplayName(_FakeUser(uid: 'u', displayName: '')),
        defaultUserDisplayName,
      );
      expect(
        resolveUserDisplayName(_FakeUser(uid: 'u', displayName: 'Yona')),
        'Yona',
      );
    });
  });
}
