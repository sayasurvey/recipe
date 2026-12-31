import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:recipe_pocket/core/constants/firestore_collections.dart';
import 'package:recipe_pocket/features/auth/domain/app_user.dart';
import 'package:recipe_pocket/firebase_options.dart';

/// 認証処理で発生したユーザー向けメッセージ付き例外。
class AuthFailure implements Exception {
  const AuthFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Firebase Authentication + Google Sign-In + Firestore ユーザー管理を担当するサービス。
class AuthService {
  AuthService({
    FirebaseAuth? firebaseAuth,
    FirebaseFirestore? firestore,
    GoogleSignIn? googleSignIn,
  }) : _auth = firebaseAuth ?? FirebaseAuth.instance,
       _firestore = firestore ?? FirebaseFirestore.instance,
       _googleSignIn = googleSignIn ?? GoogleSignIn.instance;

  static const String usersCollection = FirestoreCollections.users;
  static const String recipesCollection = FirestoreCollections.recipes;
  static const String foldersCollection = FirestoreCollections.folders;
  static const int deleteBatchSize = 400;

  final FirebaseAuth _auth;
  final FirebaseFirestore _firestore;
  final GoogleSignIn _googleSignIn;

  Future<void>? _googleInitFuture;

  /// デバッグビルド時のみ詳細ログを出力する（リリースビルドでの情報漏洩防止）。
  void _logDebug(String message) {
    if (kDebugMode) {
      debugPrint(message);
    }
  }

  /// Firebase Auth の認証状態ストリーム。
  Stream<User?> get authStateChanges => _auth.authStateChanges();

  /// 現在サインイン中のユーザー。
  User? get currentUser => _auth.currentUser;

  /// 指定ユーザーの Firestore プロフィールをリアルタイム購読する。
  Stream<AppUser?> watchAppUser(String uid) {
    return _firestore.collection(usersCollection).doc(uid).snapshots().map((snapshot) {
      if (!snapshot.exists) {
        return null;
      }
      return AppUser.fromFirestore(snapshot);
    });
  }

  /// `google_sign_in` 7.x の初期化を一度だけ行う。
  ///
  /// 一時的なエラーで失敗した場合はキャッシュを破棄し、次回の再試行を可能にする。
  Future<void> _ensureGoogleSignInInitialized() async {
    if (kIsWeb) {
      return;
    }
    final future = _googleInitFuture ??= _googleSignIn.initialize(
      serverClientId: DefaultFirebaseOptions.googleServerClientId,
    );
    try {
      await future;
    } catch (_) {
      _googleInitFuture = null;
      rethrow;
    }
  }

  /// Google アカウントでログインし、Firestore の `users/{uid}` を作成・更新する。
  ///
  /// ユーザーがアカウント選択をキャンセルした場合は `null` を返す。
  Future<UserCredential?> signInWithGoogle() async {
    try {
      final UserCredential credential;

      if (kIsWeb) {
        final provider = GoogleAuthProvider();
        credential = await _auth.signInWithPopup(provider);
      } else {
        await _ensureGoogleSignInInitialized();
        final googleUser = await _googleSignIn.authenticate();
        final idToken = googleUser.authentication.idToken;
        if (idToken == null || idToken.isEmpty) {
          throw const AuthFailure('Google認証トークンの取得に失敗しました。再度お試しください。');
        }
        final oauthCredential = GoogleAuthProvider.credential(idToken: idToken);
        credential = await _auth.signInWithCredential(oauthCredential);
      }

      final user = credential.user;
      if (user != null) {
        await _upsertUserProfile(user);
      }
      return credential;
    } on GoogleSignInException catch (e) {
      // ユーザーによるキャンセルはエラー扱いにせず静かに戻す
      if (e.code == GoogleSignInExceptionCode.canceled) {
        return null;
      }
      throw AuthFailure(mapGoogleSignInError(e));
    } on FirebaseAuthException catch (e) {
      throw AuthFailure(mapFirebaseAuthError(e));
    } on AuthFailure {
      rethrow;
    } catch (e, st) {
      _logDebug('signInWithGoogle unexpected error: $e\n$st');
      throw const AuthFailure('ログイン中に予期しないエラーが発生しました。通信環境をご確認ください。');
    }
  }

  /// Firestore の `users/{uid}` ドキュメントを仕様書スキーマに従って保存・更新する。
  ///
  /// トランザクションを使用し、初回作成時の `createdAt` や `monthlyAiUsage` の
  /// 競合による上書きを防止する。
  Future<void> _upsertUserProfile(User user) async {
    final userRef = _firestore.collection(usersCollection).doc(user.uid);
    final now = FieldValue.serverTimestamp();

    await _firestore.runTransaction((transaction) async {
      final snapshot = await transaction.get(userRef);
      if (!snapshot.exists) {
        transaction.set(userRef, {
          'displayName': user.displayName,
          'email': user.email,
          'photoUrl': user.photoURL,
          'monthlyAiUsage': MonthlyAiUsage.currentEmpty().toMap(),
          'createdAt': now,
          'updatedAt': now,
        });
      } else {
        final data = snapshot.data();
        final hasProfileChanged =
            data == null ||
            data['displayName'] != user.displayName ||
            data['email'] != user.email ||
            data['photoUrl'] != user.photoURL;
        if (!hasProfileChanged) {
          return;
        }
        transaction.set(userRef, {
          'displayName': user.displayName,
          'email': user.email,
          'photoUrl': user.photoURL,
          'updatedAt': now,
        }, SetOptions(merge: true));
      }
    });
  }

  /// ログアウトを実行する。
  ///
  /// Google 側のサインアウトに失敗しても Firebase Auth のサインアウトは必ず試みる。
  Future<void> signOut() async {
    try {
      if (!kIsWeb) {
        try {
          await _ensureGoogleSignInInitialized();
          await _googleSignIn.signOut();
        } catch (e, st) {
          _logDebug('Google signOut failed (continuing Firebase signOut): $e\n$st');
        }
      }
      await _auth.signOut();
    } catch (e, st) {
      _logDebug('signOut unexpected error: $e\n$st');
      throw const AuthFailure('ログアウトに失敗しました。もう一度お試しください。');
    }
  }

  /// アカウントと Firestore 上の全ユーザーデータを削除（退会）する。
  ///
  /// データのみ消失してアカウントが残る事態を防ぐため、
  /// 削除前に必ず Google アカウントでの再認証を行う。
  Future<void> deleteAccount() async {
    final user = _auth.currentUser;
    if (user == null) {
      return;
    }

    try {
      // 再認証がキャンセル・失敗した場合はデータを削除せず中断する
      await _reauthenticateWithGoogle(user);

      // 再認証完了後にサブコレクションとユーザードキュメントを削除する
      // TODO(Phase 3): Cloud Storage（users/{uid}/**）の画像削除も組み込む。
      // TODO(将来): 途中失敗時の部分消失を防ぐため Cloud Functions 側での一括削除へ移行検討。
      await _deleteUserFirestoreData(user.uid);
      await user.delete();

      // アカウント削除後の Google 連携解除はベストエフォートとする
      if (!kIsWeb) {
        try {
          await _ensureGoogleSignInInitialized();
          await _googleSignIn.disconnect();
        } catch (e, st) {
          _logDebug('Google disconnect failed after account deletion: $e\n$st');
        }
      }
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        throw const AuthFailure('再認証がキャンセルされたため、アカウント削除を中断しました。');
      }
      throw AuthFailure(mapGoogleSignInError(e));
    } on FirebaseAuthException catch (e) {
      throw AuthFailure(mapFirebaseAuthError(e));
    } on AuthFailure {
      rethrow;
    } catch (e, st) {
      _logDebug('deleteAccount unexpected error: $e\n$st');
      throw const AuthFailure('アカウントの削除に失敗しました。時間をおいて再度お試しください。');
    }
  }

  /// 再ログインが必要な操作（退会など）のために Google アカウントで再認証する。
  Future<void> _reauthenticateWithGoogle(User user) async {
    if (kIsWeb) {
      await user.reauthenticateWithProvider(GoogleAuthProvider());
      return;
    }
    await _ensureGoogleSignInInitialized();
    final googleUser = await _googleSignIn.authenticate();
    final idToken = googleUser.authentication.idToken;
    if (idToken == null || idToken.isEmpty) {
      throw const AuthFailure('再認証トークンの取得に失敗しました。');
    }
    final credential = GoogleAuthProvider.credential(idToken: idToken);
    await user.reauthenticateWithCredential(credential);
  }

  /// `users/{uid}` 配下のサブコレクション（recipes / folders）と親ドキュメントを削除する。
  Future<void> _deleteUserFirestoreData(String uid) async {
    final userRef = _firestore.collection(usersCollection).doc(uid);

    for (final subCollection in const [recipesCollection, foldersCollection]) {
      await _deleteCollection(userRef.collection(subCollection));
    }

    await userRef.delete();
  }

  /// Firestore のバッチ上限（500件）を考慮してコレクション内の全ドキュメントを削除する。
  Future<void> _deleteCollection(
    CollectionReference<Map<String, dynamic>> collection,
  ) async {
    while (true) {
      final snapshot = await collection.limit(deleteBatchSize).get();
      if (snapshot.docs.isEmpty) {
        break;
      }
      final batch = _firestore.batch();
      for (final doc in snapshot.docs) {
        batch.delete(doc.reference);
      }
      await batch.commit();
      if (snapshot.docs.length < deleteBatchSize) {
        break;
      }
    }
  }

  @visibleForTesting
  String mapGoogleSignInError(GoogleSignInException error) {
    switch (error.code) {
      case GoogleSignInExceptionCode.interrupted:
        return 'Googleログインが中断されました。再度お試しください。';
      case GoogleSignInExceptionCode.clientConfigurationError:
      case GoogleSignInExceptionCode.providerConfigurationError:
        return 'Googleログインの設定エラーが発生しました。管理者にご確認ください。';
      case GoogleSignInExceptionCode.uiUnavailable:
        return 'ログイン画面を表示できませんでした。';
      default:
        return 'Googleログインに失敗しました。通信環境をご確認のうえ再度お試しください。';
    }
  }

  @visibleForTesting
  String mapFirebaseAuthError(FirebaseAuthException error) {
    switch (error.code) {
      case 'network-request-failed':
        return 'ネットワークに接続できませんでした。通信環境をご確認ください。';
      case 'user-disabled':
        return 'このアカウントは無効化されています。';
      case 'user-mismatch':
        return '現在ログイン中のGoogleアカウントを選択してください。';
      case 'account-exists-with-different-credential':
        return '別のログイン方法で登録済みのメールアドレスです。';
      case 'requires-recent-login':
        return '安全のため、もう一度ログインし直してから操作してください。';
      default:
        _logDebug('Unhandled FirebaseAuthException code: ${error.code}');
        return '認証エラーが発生しました。時間をおいて再度お試しください。';
    }
  }
}
