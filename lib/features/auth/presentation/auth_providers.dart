import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/auth/data/auth_service.dart';
import 'package:recipe_pocket/features/auth/domain/app_user.dart';

/// ユーザーの表示名が未設定・空の場合に使用する共通フォールバック文言。
const String defaultUserDisplayName = 'Google ユーザー';

/// Firebase [User] から表示用のユーザー名を解決する。
String resolveUserDisplayName(User? user) {
  final displayName = user?.displayName;
  if (displayName != null && displayName.isNotEmpty) {
    return displayName;
  }
  return defaultUserDisplayName;
}

/// [AuthService] のシングルトン Provider。
final authServiceProvider = Provider<AuthService>((ref) {
  return AuthService();
});

/// Firebase Authentication のサインイン状態を購読する Provider。
final authStateChangesProvider = StreamProvider<User?>((ref) {
  return ref.watch(authServiceProvider).authStateChanges;
});

/// 現在の認証済みユーザー UID を一貫した方法で取得する共通ヘルパー。
///
/// ストリームが既に値を持っていれば即座に返し、ロード直後であれば初回イベントを待機する。
Future<String?> resolveCurrentUid(Ref ref) async {
  final user =
      ref.read(authStateChangesProvider).value ??
      await ref.read(authStateChangesProvider.future);
  return user?.uid;
}

/// ログイン中ユーザーの Firestore プロフィール（`users/{uid}`）を購読する Provider。
///
/// `uid` のみを select することで、トークン更新等による同一ユーザーの
/// 不要な Firestore 再購読を防止する。
final currentAppUserProvider = StreamProvider<AppUser?>((ref) {
  final uid = ref.watch(
    authStateChangesProvider.select((asyncUser) => asyncUser.value?.uid),
  );
  if (uid == null) {
    return Stream.value(null);
  }
  return ref.watch(authServiceProvider).watchAppUser(uid);
});

/// ログイン・ログアウト・アカウント削除の非同期状態を管理する Notifier。
class AuthController extends Notifier<AsyncValue<void>> {
  @override
  AsyncValue<void> build() => const AsyncData(null);

  Future<bool> signInWithGoogle() => _runAuthAction(
    () async {
      final credential = await ref.read(authServiceProvider).signInWithGoogle();
      return credential != null;
    },
    fallbackErrorMessage: 'ログインに失敗しました。',
  );

  Future<bool> signOut() => _runAuthAction(
    () async {
      await ref.read(authServiceProvider).signOut();
      return true;
    },
    fallbackErrorMessage: 'ログアウトに失敗しました。',
  );

  Future<bool> deleteAccount() => _runAuthAction(
    () async {
      await ref.read(authServiceProvider).deleteAccount();
      return true;
    },
    fallbackErrorMessage: 'アカウント削除に失敗しました。',
  );

  /// 認証関連の非同期処理とエラー状態遷移を共通化するヘルパー。
  Future<bool> _runAuthAction(
    Future<bool> Function() action, {
    required String fallbackErrorMessage,
  }) async {
    state = const AsyncLoading();
    try {
      final result = await action();
      if (!ref.mounted) {
        return false;
      }
      state = const AsyncData(null);
      return result;
    } on AuthFailure catch (e, st) {
      if (!ref.mounted) {
        return false;
      }
      state = AsyncError(e.message, st);
      return false;
    } catch (_, st) {
      if (!ref.mounted) {
        return false;
      }
      state = AsyncError(fallbackErrorMessage, st);
      return false;
    }
  }

  void clearError() {
    if (state.hasError) {
      state = const AsyncData(null);
    }
  }
}

/// 認証アクション（ログイン / ログアウト / 退会）を実行する Provider。
final authControllerProvider =
    NotifierProvider<AuthController, AsyncValue<void>>(AuthController.new);

/// [authControllerProvider] のエラーを監視し、SnackBar 表示と状態クリアを行う拡張。
extension AuthErrorListenerX on WidgetRef {
  void listenAuthError(BuildContext context) {
    listen<AsyncValue<void>>(authControllerProvider, (_, next) {
      if (next.hasError && context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(next.error.toString()),
              behavior: SnackBarBehavior.floating,
            ),
          );
        read(authControllerProvider.notifier).clearError();
      }
    });
  }
}
