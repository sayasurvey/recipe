// ignore_for_file: subtype_of_sealed_class
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_pocket/features/folders/data/folder_repository.dart';
import 'package:recipe_pocket/features/folders/domain/folder.dart';

class _FakeDocRef extends Fake implements DocumentReference<Map<String, dynamic>> {
  _FakeDocRef(
    this.path,
    this._store, {
    this.docId = 'generated_id',
    this.errorToThrow,
  });

  @override
  final String path;
  final Map<String, Map<String, dynamic>> _store;
  final String docId;
  final Object? errorToThrow;

  @override
  String get id => docId;

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    return _FakeCollectionRef(
      '$path/$collectionPath',
      _store,
      errorToThrow: errorToThrow,
    );
  }

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) async {
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    _store[path] = Map<String, dynamic>.from(data);
  }

  @override
  Future<void> update(Map<Object, Object?> data) async {
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    final current = _store[path];
    if (current == null) {
      throw FirebaseException(plugin: 'cloud_firestore', code: 'not-found');
    }
    final updated = Map<String, dynamic>.from(current);
    for (final entry in data.entries) {
      updated[entry.key.toString()] = entry.value;
    }
    _store[path] = updated;
  }

  @override
  Future<void> delete() async {
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    _store.remove(path);
  }
}

class _FakeQueryDocSnapshot extends Fake
    implements QueryDocumentSnapshot<Map<String, dynamic>> {
  _FakeQueryDocSnapshot(this._ref, this._data);

  final DocumentReference<Map<String, dynamic>> _ref;
  final Map<String, dynamic> _data;

  @override
  String get id => _ref.id;

  @override
  DocumentReference<Map<String, dynamic>> get reference => _ref;

  @override
  Map<String, dynamic> data() => Map<String, dynamic>.from(_data);
}

class _FakeQuerySnapshot extends Fake
    implements QuerySnapshot<Map<String, dynamic>> {
  _FakeQuerySnapshot(this._docs);

  final List<QueryDocumentSnapshot<Map<String, dynamic>>> _docs;

  @override
  List<QueryDocumentSnapshot<Map<String, dynamic>>> get docs => _docs;
}

class _FakeQuery extends Fake implements Query<Map<String, dynamic>> {
  _FakeQuery(this.path, this._store, this._arrayContainsField, this._value);

  final String path;
  final Map<String, Map<String, dynamic>> _store;
  final String _arrayContainsField;
  final Object? _value;

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    final docs = <QueryDocumentSnapshot<Map<String, dynamic>>>[];
    for (final entry in _store.entries) {
      if (!entry.key.startsWith('$path/')) {
        continue;
      }
      final list = entry.value[_arrayContainsField];
      if (list is List && list.contains(_value)) {
        final docId = entry.key.split('/').last;
        docs.add(
          _FakeQueryDocSnapshot(
            _FakeDocRef(entry.key, _store, docId: docId),
            entry.value,
          ),
        );
      }
    }
    return _FakeQuerySnapshot(docs);
  }
}

class _IdCounter {
  int _value = 0;
  int next() => ++_value;
}

class _FakeCollectionRef extends Fake
    implements CollectionReference<Map<String, dynamic>> {
  _FakeCollectionRef(this.path, this._store, {this.errorToThrow})
    : _counter = _IdCounter();

  @override
  final String path;
  final Map<String, Map<String, dynamic>> _store;
  final Object? errorToThrow;
  final _IdCounter _counter;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? docPath]) {
    final id = docPath ?? 'folder_${_counter.next()}';
    return _FakeDocRef(
      '$path/$id',
      _store,
      docId: id,
      errorToThrow: errorToThrow,
    );
  }

  @override
  Query<Map<String, dynamic>> where(
    Object field, {
    Object? isEqualTo,
    Object? isNotEqualTo,
    Object? isLessThan,
    Object? isLessThanOrEqualTo,
    Object? isGreaterThan,
    Object? isGreaterThanOrEqualTo,
    Object? arrayContains,
    Iterable<Object?>? arrayContainsAny,
    Iterable<Object?>? whereIn,
    Iterable<Object?>? whereNotIn,
    bool? isNull,
  }) {
    return _FakeQuery(path, _store, field.toString(), arrayContains);
  }
}

class _FakeWriteBatch extends Fake implements WriteBatch {
  _FakeWriteBatch(this._onCommit);

  final List<void Function()> _ops = [];
  final void Function(int opCount) _onCommit;

  @override
  void update<T>(DocumentReference<T> document, T data) {
    _ops.add(() {
      final ref = document as _FakeDocRef;
      final current = ref._store[ref.path];
      if (current == null || data is! Map<Object, Object?>) {
        return;
      }
      final next = Map<String, dynamic>.from(current);
      for (final entry in data.entries) {
        next[entry.key.toString()] = entry.value;
      }
      ref._store[ref.path] = next;
    });
  }

  @override
  void delete(DocumentReference document) {
    _ops.add(() {
      final ref = document as _FakeDocRef;
      ref._store.remove(ref.path);
    });
  }

  @override
  Future<void> commit() async {
    for (final op in _ops) {
      op();
    }
    _onCommit(_ops.length);
  }
}

class _FakeFirestore extends Fake implements FirebaseFirestore {
  _FakeFirestore({this.store, this.errorToThrow})
    : _store = store ?? <String, Map<String, dynamic>>{};

  final Map<String, Map<String, dynamic>>? store;
  final Map<String, Map<String, dynamic>> _store;
  final Object? errorToThrow;
  final List<int> committedBatchSizes = [];

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    return _FakeCollectionRef(
      collectionPath,
      _store,
      errorToThrow: errorToThrow,
    );
  }

  @override
  WriteBatch batch() {
    return _FakeWriteBatch(committedBatchSizes.add);
  }
}

void main() {
  group('FolderRepository', () {
    test('createFolder はIDを採番しタイムスタンプ付きで保存する', () async {
      final store = <String, Map<String, dynamic>>{};
      final repo = FolderRepository(firestore: _FakeFirestore(store: store));

      final id = await repo.createFolder(
        'u1',
        const RecipeFolder(
          id: '',
          name: ' 平日15分 ',
          iconName: 'timer',
          colorHex: '#FF7043',
          sortOrder: 2,
        ),
      );

      final saved = store['users/u1/folders/$id'];
      expect(saved, isNotNull);
      expect(saved!['id'], id);
      expect(saved['name'], '平日15分');
      expect(saved['iconName'], 'timer');
      expect(saved['colorHex'], '#FF7043');
      expect(saved['sortOrder'], 2);
      expect(saved['createdAt'], isA<FieldValue>());
      expect(saved['updatedAt'], isA<FieldValue>());
    });

    test('createFolder は不正なアイコン名や空の名前を拒否する', () async {
      final repo = FolderRepository(firestore: _FakeFirestore());

      await expectLater(
        repo.createFolder(
          'u1',
          const RecipeFolder(id: '', name: '   '),
        ),
        throwsA(isA<FolderFailure>()),
      );
      await expectLater(
        repo.createFolder(
          'u1',
          const RecipeFolder(id: '', name: 'テスト', iconName: 'invalid_icon'),
        ),
        throwsA(isA<FolderFailure>()),
      );
    });

    test('updateFolder は編集可能項目と updatedAt のみを更新する', () async {
      final store = <String, Map<String, dynamic>>{
        'users/u1/folders/f1': {
          'id': 'f1',
          'name': '旧名前',
          'iconName': 'folder',
          'colorHex': '#D8603C',
          'sortOrder': 3,
          'createdAt': 'initial_ts',
        },
      };
      final repo = FolderRepository(firestore: _FakeFirestore(store: store));

      await repo.updateFolder(
        'u1',
        const RecipeFolder(
          id: 'f1',
          name: '新名前',
          iconName: 'cake',
          colorHex: '#EC407A',
          sortOrder: 99,
        ),
      );

      final updated = store['users/u1/folders/f1']!;
      expect(updated['name'], '新名前');
      expect(updated['iconName'], 'cake');
      expect(updated['colorHex'], '#EC407A');
      expect(updated['sortOrder'], 3);
      expect(updated['createdAt'], 'initial_ts');
      expect(updated['updatedAt'], isA<FieldValue>());
    });

    test('reorderFolders は 500 件上限でバッチ分割して sortOrder を更新する', () async {
      final store = <String, Map<String, dynamic>>{};
      final ids = List.generate(502, (i) => 'f_$i');
      for (final id in ids) {
        store['users/u1/folders/$id'] = {'id': id, 'sortOrder': 0};
      }
      final firestore = _FakeFirestore(store: store);
      final repo = FolderRepository(firestore: firestore);

      await repo.reorderFolders('u1', ids);

      expect(firestore.committedBatchSizes, [500, 2]);
      expect(store['users/u1/folders/f_0']!['sortOrder'], 0);
      expect(store['users/u1/folders/f_501']!['sortOrder'], 501);
    });

    test('deleteFolder は関連レシピ499件以下なら1バッチでアトミックに参照解除とフォルダ削除を行う', () async {
      final store = <String, Map<String, dynamic>>{
        'users/u1/folders/f1': {'id': 'f1', 'name': '削除対象'},
        'users/u1/recipes/r1': {'id': 'r1', 'folderIds': ['f1', 'f2']},
        'users/u1/recipes/r2': {'id': 'r2', 'folderIds': ['f2']},
      };
      final firestore = _FakeFirestore(store: store);
      final repo = FolderRepository(firestore: firestore);

      await repo.deleteFolder('u1', 'f1');

      expect(store.containsKey('users/u1/folders/f1'), isFalse);
      // 関連レシピ1件更新 + フォルダ本体1件削除 = 同一バッチで2操作
      expect(firestore.committedBatchSizes, [2]);
      expect(store['users/u1/recipes/r1']!['folderIds'], isA<FieldValue>());
      expect(store['users/u1/recipes/r1']!['updatedAt'], isA<FieldValue>());
      expect(store['users/u1/recipes/r2']!['folderIds'], ['f2']);
    });

    test('FirebaseException をユーザー向け FolderFailure に変換する', () async {
      final repo = FolderRepository(
        firestore: _FakeFirestore(
          errorToThrow: FirebaseException(
            plugin: 'cloud_firestore',
            code: 'permission-denied',
          ),
        ),
      );

      await expectLater(
        repo.createFolder('u1', const RecipeFolder(id: '', name: 'テスト')),
        throwsA(
          isA<FolderFailure>()
              .having((e) => e.code, 'code', 'permission-denied')
              .having((e) => e.message, 'message', '保存権限がありません。再度ログインしてください。'),
        ),
      );
    });

    test('watchFolders / watchFolder は不正IDでエラーストリームを返す', () async {
      final repo = FolderRepository(firestore: _FakeFirestore());

      await expectLater(
        repo.watchFolders('bad/uid').first,
        throwsA(isA<FolderFailure>()),
      );
      await expectLater(
        repo.watchFolder('bad/uid', 'f1').first,
        throwsA(isA<FolderFailure>()),
      );
      await expectLater(
        repo.watchFolder('u1', 'bad/folder').first,
        throwsA(isA<FolderFailure>()),
      );
    });

    test('reorderFolders は空リストで何もしない・重複ID排除・不正ID拒否を行う', () async {
      final store = <String, Map<String, dynamic>>{
        'users/u1/folders/f1': {'id': 'f1', 'sortOrder': 10},
        'users/u1/folders/f2': {'id': 'f2', 'sortOrder': 20},
      };
      final firestore = _FakeFirestore(store: store);
      final repo = FolderRepository(firestore: firestore);

      await repo.reorderFolders('u1', const []);
      expect(firestore.committedBatchSizes, isEmpty);

      await repo.reorderFolders('u1', const ['f2', 'f1', 'f2']);
      expect(firestore.committedBatchSizes, [2]);
      expect(store['users/u1/folders/f2']!['sortOrder'], 0);
      expect(store['users/u1/folders/f1']!['sortOrder'], 1);

      await expectLater(
        repo.reorderFolders('u1', const ['f1', 'bad/id']),
        throwsA(isA<FolderFailure>()),
      );
    });

    test('deleteFolder は500件超の関連レシピを分割バッチで解除してから削除する・不正IDを拒否する', () async {
      final store = <String, Map<String, dynamic>>{
        'users/u1/folders/f1': {'id': 'f1', 'name': '削除対象'},
      };
      for (var i = 0; i < 502; i++) {
        store['users/u1/recipes/r_$i'] = {
          'id': 'r_$i',
          'folderIds': ['f1'],
        };
      }
      final firestore = _FakeFirestore(store: store);
      final repo = FolderRepository(firestore: firestore);

      await repo.deleteFolder('u1', 'f1');

      expect(firestore.committedBatchSizes, [500, 2]);
      expect(store.containsKey('users/u1/folders/f1'), isFalse);

      await expectLater(
        repo.deleteFolder('u1', 'bad/id'),
        throwsA(isA<FolderFailure>()),
      );
    });
  });
}
