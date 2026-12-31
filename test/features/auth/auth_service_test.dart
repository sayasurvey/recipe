// ignore_for_file: subtype_of_sealed_class
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:recipe_pocket/features/auth/data/auth_service.dart';

/// テスト用の簡易ドキュメント参照。
class _FakeDocumentReference extends Fake
    implements DocumentReference<Map<String, dynamic>> {
  _FakeDocumentReference(this.path, this._store, this._events);

  @override
  final String path;
  final Map<String, Map<String, dynamic>> _store;
  final List<String> _events;

  @override
  String get id => path.split('/').last;

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    return _FakeCollectionReference('$path/$collectionPath', _store, _events);
  }

  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) {
    final data = _store[path];
    return Stream.value(_FakeDocumentSnapshot(id, this, data));
  }

  @override
  Future<void> delete() async {
    _events.add('delete:$path');
    _store.remove(path);
  }
}

/// テスト用の簡易ドキュメントスナップショット。
class _FakeDocumentSnapshot extends Fake
    implements DocumentSnapshot<Map<String, dynamic>> {
  _FakeDocumentSnapshot(this.id, this.reference, this._data);

  @override
  final String id;

  @override
  final DocumentReference<Map<String, dynamic>> reference;

  final Map<String, dynamic>? _data;

  @override
  bool get exists => _data != null;

  @override
  Map<String, dynamic>? data() =>
      _data == null ? null : Map<String, dynamic>.from(_data);
}

class _FakeQueryDocumentSnapshot extends Fake
    implements QueryDocumentSnapshot<Map<String, dynamic>> {
  _FakeQueryDocumentSnapshot(this.id, this.reference, this._data);

  @override
  final String id;

  @override
  final DocumentReference<Map<String, dynamic>> reference;

  final Map<String, dynamic> _data;

  @override
  bool get exists => true;

  @override
  Map<String, dynamic> data() => Map<String, dynamic>.from(_data);
}

class _FakeQuerySnapshot extends Fake
    implements QuerySnapshot<Map<String, dynamic>> {
  _FakeQuerySnapshot(this.docs);

  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
}

class _FakeCollectionReference extends Fake
    implements CollectionReference<Map<String, dynamic>> {
  _FakeCollectionReference(this.path, this._store, this._events);

  @override
  final String path;
  final Map<String, Map<String, dynamic>> _store;
  final List<String> _events;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? docPath]) {
    return _FakeDocumentReference('$path/$docPath', _store, _events);
  }

  @override
  Query<Map<String, dynamic>> limit(int limit) {
    return _FakeQuery(path, limit, _store, _events);
  }
}

class _FakeQuery extends Fake implements Query<Map<String, dynamic>> {
  _FakeQuery(this._collectionPath, this._limit, this._store, this._events);

  final String _collectionPath;
  final int _limit;
  final Map<String, Map<String, dynamic>> _store;
  final List<String> _events;

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    final prefix = '$_collectionPath/';
    final matches = _store.entries
        .where(
          (entry) =>
              entry.key.startsWith(prefix) &&
              !entry.key.substring(prefix.length).contains('/'),
        )
        .take(_limit)
        .map(
          (entry) => _FakeQueryDocumentSnapshot(
            entry.key.substring(prefix.length),
            _FakeDocumentReference(entry.key, _store, _events),
            entry.value,
          ),
        )
        .toList();
    return _FakeQuerySnapshot(matches);
  }
}

class _FakeTransaction extends Fake implements Transaction {
  _FakeTransaction(this._store, this._events);

  final Map<String, Map<String, dynamic>> _store;
  final List<String> _events;
  int setCallCount = 0;

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(
    DocumentReference<T> documentReference,
  ) async {
    return _FakeDocumentSnapshot(
      documentReference.id,
      documentReference as DocumentReference<Map<String, dynamic>>,
      _store[documentReference.path],
    ) as DocumentSnapshot<T>;
  }

  @override
  Transaction set<T>(
    DocumentReference<T> documentReference,
    T data, [
    SetOptions? options,
  ]) {
    setCallCount++;
    final path = documentReference.path;
    final mapData = Map<String, dynamic>.from(data as Map<String, dynamic>);
    if (options?.merge == true && _store.containsKey(path)) {
      _store[path] = {..._store[path]!, ...mapData};
    } else {
      _store[path] = mapData;
    }
    _events.add('tx_set:$path');
    return this;
  }
}

class _FakeWriteBatch extends Fake implements WriteBatch {
  _FakeWriteBatch(this._store, this._events);

  final Map<String, Map<String, dynamic>> _store;
  final List<String> _events;
  final List<String> _pathsToDelete = [];

  @override
  void delete(DocumentReference<Object?> document) {
    _pathsToDelete.add(document.path);
  }

  @override
  Future<void> commit() async {
    _events.add('batch_commit:${_pathsToDelete.length}');
    for (final path in _pathsToDelete) {
      _store.remove(path);
    }
  }
}

class _FakeFirebaseFirestore extends Fake implements FirebaseFirestore {
  final Map<String, Map<String, dynamic>> store = {};
  final List<String> events = [];
  int transactionSetCount = 0;
  int batchCommitCount = 0;

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    return _FakeCollectionReference(collectionPath, store, events);
  }

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    final tx = _FakeTransaction(store, events);
    final result = await transactionHandler(tx);
    transactionSetCount += tx.setCallCount;
    return result;
  }

  @override
  WriteBatch batch() {
    batchCommitCount++;
    return _FakeWriteBatch(store, events);
  }
}

class _FakeUser extends Fake implements User {
  _FakeUser({
    required this.uid,
    this.displayName,
    this.email,
    this.photoURL,
    this.events,
  });

  @override
  final String uid;
  @override
  final String? displayName;
  @override
  final String? email;
  @override
  final String? photoURL;
  final List<String>? events;

  Future<UserCredential> Function(AuthCredential)? onReauthenticate;
  Future<void> Function()? onDelete;

  @override
  Future<UserCredential> reauthenticateWithCredential(
    AuthCredential credential,
  ) async {
    events?.add('user_reauthenticate');
    if (onReauthenticate != null) {
      return onReauthenticate!(credential);
    }
    return _FakeUserCredential(this);
  }

  @override
  Future<void> delete() async {
    events?.add('user_delete');
    if (onDelete != null) {
      await onDelete!();
    }
  }
}

class _FakeUserCredential extends Fake implements UserCredential {
  _FakeUserCredential(this.user);

  @override
  final User? user;
}

class _FakeFirebaseAuth extends Fake implements FirebaseAuth {
  _FakeUser? user;
  int signOutCallCount = 0;
  Future<UserCredential> Function(AuthCredential)? onSignInWithCredential;
  Future<void> Function()? onSignOut;

  @override
  User? get currentUser => user;

  @override
  Future<UserCredential> signInWithCredential(AuthCredential credential) async {
    if (onSignInWithCredential != null) {
      return onSignInWithCredential!(credential);
    }
    return _FakeUserCredential(user);
  }

  @override
  Future<void> signOut() async {
    signOutCallCount++;
    if (onSignOut != null) {
      await onSignOut!();
    }
  }
}

class _FakeGoogleSignInAuthentication extends Fake
    implements GoogleSignInAuthentication {
  _FakeGoogleSignInAuthentication(this.idToken);

  @override
  final String? idToken;
}

class _FakeGoogleSignInAccount extends Fake implements GoogleSignInAccount {
  _FakeGoogleSignInAccount(this._idToken);

  final String? _idToken;

  @override
  GoogleSignInAuthentication get authentication =>
      _FakeGoogleSignInAuthentication(_idToken);
}

class _FakeGoogleSignIn extends Fake implements GoogleSignIn {
  _FakeGoogleSignIn({this.events});

  final List<String>? events;
  int initializeCallCount = 0;
  int signOutCallCount = 0;
  int disconnectCallCount = 0;
  Future<GoogleSignInAccount> Function()? onAuthenticate;
  Future<void> Function()? onSignOut;
  Future<void> Function()? onDisconnect;

  @override
  Future<void> initialize({
    String? clientId,
    String? serverClientId,
    String? nonce,
    String? hostedDomain,
  }) async {
    initializeCallCount++;
  }

  @override
  Future<GoogleSignInAccount> authenticate({
    List<String> scopeHint = const <String>[],
  }) async {
    if (onAuthenticate != null) {
      return onAuthenticate!();
    }
    return _FakeGoogleSignInAccount('valid-id-token');
  }

  @override
  Future<void> signOut() async {
    signOutCallCount++;
    if (onSignOut != null) {
      await onSignOut!();
    }
  }

  @override
  Future<void> disconnect() async {
    events?.add('google_disconnect');
    disconnectCallCount++;
    if (onDisconnect != null) {
      await onDisconnect!();
    }
  }
}

void main() {
  late _FakeFirebaseAuth fakeAuth;
  late _FakeFirebaseFirestore fakeFirestore;
  late _FakeGoogleSignIn fakeGoogleSignIn;
  late AuthService service;

  setUp(() {
    fakeFirestore = _FakeFirebaseFirestore();
    fakeAuth = _FakeFirebaseAuth();
    fakeGoogleSignIn = _FakeGoogleSignIn(events: fakeFirestore.events);
    service = AuthService(
      firebaseAuth: fakeAuth,
      firestore: fakeFirestore,
      googleSignIn: fakeGoogleSignIn,
    );
  });

  group('AuthService.mapFirebaseAuthError', () {
    test('user-mismatch をわかりやすい日本語メッセージへ変換する', () {
      final message = service.mapFirebaseAuthError(
        FirebaseAuthException(code: 'user-mismatch'),
      );
      expect(message, '現在ログイン中のGoogleアカウントを選択してください。');
    });

    test('主要エラーコードが適切なメッセージへ変換される', () {
      expect(
        service.mapFirebaseAuthError(
          FirebaseAuthException(code: 'network-request-failed'),
        ),
        'ネットワークに接続できませんでした。通信環境をご確認ください。',
      );
      expect(
        service.mapFirebaseAuthError(
          FirebaseAuthException(code: 'user-disabled'),
        ),
        'このアカウントは無効化されています。',
      );
      expect(
        service.mapFirebaseAuthError(
          FirebaseAuthException(code: 'requires-recent-login'),
        ),
        '安全のため、もう一度ログインし直してから操作してください。',
      );
      expect(
        service.mapFirebaseAuthError(
          FirebaseAuthException(code: 'unknown-code'),
        ),
        '認証エラーが発生しました。時間をおいて再度お試しください。',
      );
    });
  });

  group('AuthService.mapGoogleSignInError', () {
    test('各 GoogleSignInExceptionCode が適切なメッセージへ変換される', () {
      expect(
        service.mapGoogleSignInError(
          const GoogleSignInException(code: GoogleSignInExceptionCode.interrupted),
        ),
        'Googleログインが中断されました。再度お試しください。',
      );
      expect(
        service.mapGoogleSignInError(
          const GoogleSignInException(
            code: GoogleSignInExceptionCode.clientConfigurationError,
          ),
        ),
        'Googleログインの設定エラーが発生しました。管理者にご確認ください。',
      );
      expect(
        service.mapGoogleSignInError(
          const GoogleSignInException(
            code: GoogleSignInExceptionCode.uiUnavailable,
          ),
        ),
        'ログイン画面を表示できませんでした。',
      );
    });
  });

  group('AuthService.signInWithGoogle', () {
    test('初回ログイン時に users/{uid} が作成される', () async {
      final user = _FakeUser(
        uid: 'u1',
        displayName: 'Yona',
        email: 'yona@example.com',
        photoURL: 'https://example.com/p.png',
      );
      fakeAuth.user = user;

      final result = await service.signInWithGoogle();

      expect(result?.user?.uid, 'u1');
      final saved = fakeFirestore.store['users/u1'];
      expect(saved, isNotNull);
      expect(saved!['displayName'], 'Yona');
      expect(saved['email'], 'yona@example.com');
      expect(saved['photoUrl'], 'https://example.com/p.png');
      expect(saved['monthlyAiUsage'], isA<Map<String, dynamic>>());
      expect(saved['createdAt'], isNotNull);
      expect(saved['updatedAt'], isNotNull);
      expect(fakeFirestore.transactionSetCount, 1);
    });

    test('既存ユーザーでプロフィール変更なしなら書き込みがスキップされる', () async {
      final existingCreatedAt = Timestamp.fromDate(DateTime(2026, 1, 1));
      fakeFirestore.store['users/u1'] = {
        'displayName': 'Yona',
        'email': 'yona@example.com',
        'photoUrl': 'https://example.com/p.png',
        'createdAt': existingCreatedAt,
        'updatedAt': existingCreatedAt,
      };
      fakeAuth.user = _FakeUser(
        uid: 'u1',
        displayName: 'Yona',
        email: 'yona@example.com',
        photoURL: 'https://example.com/p.png',
      );

      await service.signInWithGoogle();

      expect(fakeFirestore.transactionSetCount, 0);
    });

    test('既存ユーザーでプロフィール変更ありなら createdAt を保持して更新される', () async {
      final existingCreatedAt = Timestamp.fromDate(DateTime(2026, 1, 1));
      fakeFirestore.store['users/u1'] = {
        'displayName': 'Old Name',
        'email': 'yona@example.com',
        'photoUrl': 'https://example.com/old.png',
        'createdAt': existingCreatedAt,
        'updatedAt': existingCreatedAt,
      };
      fakeAuth.user = _FakeUser(
        uid: 'u1',
        displayName: 'New Name',
        email: 'yona@example.com',
        photoURL: 'https://example.com/new.png',
      );

      await service.signInWithGoogle();

      expect(fakeFirestore.transactionSetCount, 1);
      final updated = fakeFirestore.store['users/u1']!;
      expect(updated['displayName'], 'New Name');
      expect(updated['photoUrl'], 'https://example.com/new.png');
      expect(updated['createdAt'], existingCreatedAt);
    });

    test('ユーザーキャンセル時は null を返しエラーにならない', () async {
      fakeGoogleSignIn.onAuthenticate = () async {
        throw const GoogleSignInException(
          code: GoogleSignInExceptionCode.canceled,
        );
      };

      final result = await service.signInWithGoogle();

      expect(result, isNull);
    });

    test('idToken が null または空のとき AuthFailure を投げる', () async {
      fakeGoogleSignIn.onAuthenticate = () async =>
          _FakeGoogleSignInAccount('');

      expect(
        () => service.signInWithGoogle(),
        throwsA(isA<AuthFailure>()),
      );
    });

    test('GoogleSignInException / FirebaseAuthException / 予期しない例外を AuthFailure に変換する', () async {
      fakeGoogleSignIn.onAuthenticate = () async {
        throw const GoogleSignInException(
          code: GoogleSignInExceptionCode.interrupted,
        );
      };
      await expectLater(
        service.signInWithGoogle(),
        throwsA(isA<AuthFailure>()),
      );

      fakeGoogleSignIn.onAuthenticate = () async =>
          _FakeGoogleSignInAccount('valid-id-token');
      fakeAuth.onSignInWithCredential = (_) async {
        throw FirebaseAuthException(code: 'network-request-failed');
      };
      await expectLater(
        service.signInWithGoogle(),
        throwsA(isA<AuthFailure>()),
      );

      fakeAuth.onSignInWithCredential = (_) async {
        throw StateError('boom');
      };
      await expectLater(
        service.signInWithGoogle(),
        throwsA(isA<AuthFailure>()),
      );
    });
  });

  group('AuthService.signOut', () {
    test('Google 側 signOut が失敗しても Firebase Auth の signOut が呼ばれる', () async {
      fakeGoogleSignIn.onSignOut = () async => throw Exception('google error');

      await service.signOut();

      expect(fakeGoogleSignIn.signOutCallCount, 1);
      expect(fakeAuth.signOutCallCount, 1);
    });

    test('Firebase Auth の signOut 失敗時は AuthFailure を投げる', () async {
      fakeAuth.onSignOut = () async => throw Exception('firebase error');

      await expectLater(service.signOut(), throwsA(isA<AuthFailure>()));
    });
  });

  group('AuthService.deleteAccount', () {
    test('currentUser が null の場合は何もしない', () async {
      fakeAuth.user = null;

      await service.deleteAccount();

      expect(fakeFirestore.events, isEmpty);
      expect(fakeGoogleSignIn.disconnectCallCount, 0);
    });

    test('再認証キャンセル時は Firestore 削除・user.delete() が実行されない', () async {
      fakeAuth.user = _FakeUser(uid: 'u1', events: fakeFirestore.events);
      fakeFirestore.store['users/u1'] = {'displayName': 'Yona'};
      fakeGoogleSignIn.onAuthenticate = () async {
        throw const GoogleSignInException(
          code: GoogleSignInExceptionCode.canceled,
        );
      };

      await expectLater(
        service.deleteAccount(),
        throwsA(
          isA<AuthFailure>().having(
            (e) => e.message,
            'message',
            contains('キャンセル'),
          ),
        ),
      );
      expect(fakeFirestore.store.containsKey('users/u1'), isTrue);
      expect(fakeFirestore.events, isNot(contains('user_delete')));
    });

    test('再認証成功時に Firestore 削除 → user.delete() → disconnect() の順で実行される', () async {
      fakeAuth.user = _FakeUser(uid: 'u1', events: fakeFirestore.events);
      fakeFirestore.store['users/u1'] = {'displayName': 'Yona'};
      fakeFirestore.store['users/u1/recipes/r1'] = {'title': 'カレー'};
      fakeFirestore.store['users/u1/folders/f1'] = {'name': '定番'};

      await service.deleteAccount();

      expect(fakeFirestore.store, isEmpty);
      expect(
        fakeFirestore.events,
        orderedEquals([
          'user_reauthenticate',
          'batch_commit:1',
          'batch_commit:1',
          'delete:users/u1',
          'user_delete',
          'google_disconnect',
        ]),
      );
    });

    test('deleteBatchSize(400件) を超えるドキュメントが複数バッチで全件削除される', () async {
      fakeAuth.user = _FakeUser(uid: 'u1', events: fakeFirestore.events);
      fakeFirestore.store['users/u1'] = {'displayName': 'Yona'};
      for (var i = 0; i < 405; i++) {
        fakeFirestore.store['users/u1/recipes/r$i'] = {'title': 'recipe $i'};
      }

      await service.deleteAccount();

      expect(fakeFirestore.store, isEmpty);
      expect(fakeFirestore.batchCommitCount, 2);
    });

    test('disconnect() 失敗時でも例外で落ちない', () async {
      fakeAuth.user = _FakeUser(uid: 'u1', events: fakeFirestore.events);
      fakeFirestore.store['users/u1'] = {'displayName': 'Yona'};
      fakeGoogleSignIn.onDisconnect = () async => throw Exception('disconnect');

      await service.deleteAccount();

      expect(fakeGoogleSignIn.disconnectCallCount, 1);
      expect(fakeFirestore.events, contains('user_delete'));
    });
  });

  group('AuthService.watchAppUser', () {
    test('ドキュメントが存在するときは AppUser を返し、存在しないときは null を返す', () async {
      final nonExistent = await service.watchAppUser('missing').first;
      expect(nonExistent, isNull);

      fakeFirestore.store['users/u1'] = {
        'displayName': 'Yona',
        'email': 'yona@example.com',
        'monthlyAiUsage': {
          'yearMonth': '2026-12',
          'extractCount': 2,
          'imageGenCount': 1,
          'nutritionCount': 3,
        },
        'createdAt': Timestamp.fromDate(DateTime(2026, 12, 1)),
        'updatedAt': Timestamp.fromDate(DateTime(2026, 12, 2)),
      };

      final user = await service.watchAppUser('u1').first;
      expect(user, isNotNull);
      expect(user!.uid, 'u1');
      expect(user.displayName, 'Yona');
      expect(user.monthlyAiUsage.extractCount, 2);
    });
  });
}
