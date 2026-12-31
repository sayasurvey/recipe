// ignore_for_file: subtype_of_sealed_class
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';

class _FakeDocumentSnapshot extends Fake
    implements DocumentSnapshot<Map<String, dynamic>> {
  _FakeDocumentSnapshot(this._id, this._data);

  final String _id;
  final Map<String, dynamic>? _data;

  @override
  String get id => _id;

  @override
  bool get exists => _data != null;

  @override
  Map<String, dynamic>? data() =>
      _data == null ? null : Map<String, dynamic>.from(_data);
}

class _FakeQueryDocumentSnapshot extends Fake
    implements QueryDocumentSnapshot<Map<String, dynamic>> {
  _FakeQueryDocumentSnapshot(this._id, this._data);

  final String _id;
  final Map<String, dynamic> _data;

  @override
  String get id => _id;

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
  _FakeQuery(this.path, this._store, {this.limitValue});

  final String path;
  final Map<String, Map<String, dynamic>> _store;
  final int? limitValue;

  @override
  Query<Map<String, dynamic>> orderBy(Object field, {bool descending = false}) {
    return this;
  }

  @override
  Query<Map<String, dynamic>> limit(int limit) {
    return _FakeQuery(path, _store, limitValue: limit);
  }

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) {
    final matching = _store.entries
        .where((e) => e.key.startsWith('$path/'))
        .toList();
    final limited = limitValue != null
        ? matching.take(limitValue!).toList()
        : matching;
    final docs = limited
        .map(
          (e) => _FakeQueryDocumentSnapshot(e.key.split('/').last, e.value),
        )
        .toList(growable: false);
    return Stream.value(_FakeQuerySnapshot(docs));
  }
}

class _FakeDocumentReference extends Fake
    implements DocumentReference<Map<String, dynamic>> {
  _FakeDocumentReference(this.path, this._store, {this.errorToThrow});

  @override
  final String path;
  final Map<String, Map<String, dynamic>> _store;
  final Object? errorToThrow;

  @override
  String get id => path.split('/').last;

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    return _FakeCollectionReference(
      '$path/$collectionPath',
      _store,
      errorToThrow: errorToThrow,
    );
  }

  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) {
    return Stream.value(_FakeDocumentSnapshot(id, _store[path]));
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
    final existing = _store[path];
    if (existing == null) {
      throw FirebaseException(plugin: 'cloud_firestore', code: 'not-found');
    }
    final next = Map<String, dynamic>.from(existing);
    data.forEach((key, value) {
      next[key.toString()] = value;
    });
    _store[path] = next;
  }

  @override
  Future<void> delete() async {
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    _store.remove(path);
  }
}

class _FakeCollectionReference extends Fake
    implements CollectionReference<Map<String, dynamic>> {
  _FakeCollectionReference(
    this.path,
    this._store, {
    int? counter,
    this.errorToThrow,
  }) : _idGenerator = _IdCounter(counter ?? 0);

  @override
  final String path;
  final Map<String, Map<String, dynamic>> _store;
  final _IdCounter _idGenerator;
  final Object? errorToThrow;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? docPath]) {
    final resolvedId = docPath ?? 'generated_${_idGenerator.next()}';
    return _FakeDocumentReference(
      '$path/$resolvedId',
      _store,
      errorToThrow: errorToThrow,
    );
  }

  @override
  Query<Map<String, dynamic>> orderBy(Object field, {bool descending = false}) {
    return _FakeQuery(path, _store);
  }
}

class _IdCounter {
  _IdCounter(this.value);
  int value;
  int next() => ++value;
}

class _FakeFirestore extends Fake implements FirebaseFirestore {
  _FakeFirestore({this.errorToThrow});

  final Map<String, Map<String, dynamic>> store = {};
  final Object? errorToThrow;

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    return _FakeCollectionReference(
      collectionPath,
      store,
      errorToThrow: errorToThrow,
    );
  }
}

void main() {
  late _FakeFirestore fakeFirestore;
  late RecipeRepository repository;

  setUp(() {
    fakeFirestore = _FakeFirestore();
    repository = RecipeRepository(firestore: fakeFirestore);
  });

  test('createRecipe で採番IDと serverTimestamp が設定されて保存される', () async {
    const recipe = Recipe(
      id: '',
      title: 'カレーライス',
      servings: 4,
      cookingTimeMinutes: 30,
      ingredients: [Ingredient(id: 'ing_1', name: '玉ねぎ', amount: '2', unit: '個')],
      steps: [RecipeStep(order: 1, instruction: '玉ねぎを炒める')],
    );

    final id = await repository.createRecipe('user_1', recipe);

    expect(id, 'generated_1');
    final saved = fakeFirestore.store['users/user_1/recipes/$id'];
    expect(saved, isNotNull);
    expect(saved!['id'], id);
    expect(saved['title'], 'カレーライス');
    expect(saved['createdAt'], isA<FieldValue>());
    expect(saved['updatedAt'], isA<FieldValue>());
  });

  test('updateRecipe は createdAt と非編集フィールドを上書きしない', () async {
    final createdAt = Timestamp.fromDate(DateTime(2026, 12, 30));
    fakeFirestore.store['users/user_1/recipes/r1'] = {
      'id': 'r1',
      'title': '旧タイトル',
      'cookedCount': 7,
      'folderIds': ['folder_1'],
      'imageUrl': 'https://example.com/old.jpg',
      'createdAt': createdAt,
      'updatedAt': createdAt,
    };

    const updated = Recipe(
      id: 'r1',
      title: '新タイトル',
      servings: 2,
      cookedCount: 0,
      folderIds: [],
      imageUrl: null,
    );

    await repository.updateRecipe('user_1', updated);

    final saved = fakeFirestore.store['users/user_1/recipes/r1']!;
    expect(saved['title'], '新タイトル');
    expect(saved['cookedCount'], 7);
    expect(saved['folderIds'], ['folder_1']);
    expect(saved['imageUrl'], 'https://example.com/old.jpg');
    expect(saved['createdAt'], createdAt);
    expect(saved['updatedAt'], isA<FieldValue>());
  });

  test('updateRecipe は ID が空の場合に RecipeFailure を投げる', () async {
    const invalid = Recipe(id: '', title: 'テスト');
    expect(
      () => repository.updateRecipe('user_1', invalid),
      throwsA(isA<RecipeFailure>()),
    );
  });

  test('watchRecipes と watchRecipe でドキュメントを購読できる', () async {
    fakeFirestore.store['users/user_1/recipes/r1'] = {
      'id': 'r1',
      'title': '肉じゃが',
    };
    fakeFirestore.store['users/user_1/recipes/r2'] = {
      'id': 'r2',
      'title': '筑前煮',
    };

    final list = await repository.watchRecipes('user_1').first;
    expect(list.length, 2);

    final limited = await repository.watchRecipes('user_1', limit: 1).first;
    expect(limited.length, 1);

    final single = await repository.watchRecipe('user_1', 'r1').first;
    expect(single?.title, '肉じゃが');

    final missing = await repository.watchRecipe('user_1', 'none').first;
    expect(missing, isNull);
  });

  test('deleteRecipe でドキュメントが削除される', () async {
    fakeFirestore.store['users/user_1/recipes/r1'] = {
      'id': 'r1',
      'title': '削除対象',
    };

    await repository.deleteRecipe('user_1', 'r1');

    expect(fakeFirestore.store.containsKey('users/user_1/recipes/r1'), isFalse);
  });

  group('バリデーション', () {
    test('タイトルが空の場合に失敗する', () async {
      const invalid = Recipe(id: '', title: '   ');
      expect(
        () => repository.createRecipe('user_1', invalid),
        throwsA(isA<RecipeFailure>()),
      );
    });

    test('不正な Web URL の場合に失敗する', () async {
      const invalid = Recipe(
        id: '',
        title: 'テストレシピ',
        sourceType: RecipeSourceType.web,
        sourceUrl: 'ftp://example.com/recipe',
      );
      expect(
        () => repository.createRecipe('user_1', invalid),
        throwsA(isA<RecipeFailure>()),
      );
    });

    test('servings が NaN / Infinity / 範囲外の場合に失敗する', () async {
      for (final bad in [double.nan, double.infinity, 0.0, 1001.0]) {
        final invalid = Recipe(id: '', title: 'テスト', servings: bad);
        expect(
          () => repository.createRecipe('user_1', invalid),
          throwsA(isA<RecipeFailure>()),
        );
      }
    });

    test('調理時間が負・rating 範囲外・文字数上限超過・件数超過で失敗する', () async {
      final invalidCases = [
        const Recipe(id: '', title: 'テスト', cookingTimeMinutes: -1),
        const Recipe(id: '', title: 'テスト', rating: 5.5),
        Recipe(id: '', title: 'テスト', rating: double.nan),
        Recipe(id: '', title: 'テスト', notes: 'a' * (Recipe.maxNotesLength + 1)),
        Recipe(
          id: '',
          title: 'テスト',
          tasteMemo: 'a' * (Recipe.maxTasteMemoLength + 1),
        ),
        Recipe(
          id: '',
          title: 'テスト',
          sourceBookTitle: 'a' * (Recipe.maxBookTitleLength + 1),
        ),
        Recipe(
          id: '',
          title: 'テスト',
          sourceBookPage: 'a' * (Recipe.maxBookPageLength + 1),
        ),
        Recipe(
          id: '',
          title: 'テスト',
          folderIds: List.generate(Recipe.maxFolderIds + 1, (i) => 'f_$i'),
        ),
        Recipe(
          id: '',
          title: 'テスト',
          ingredients: List.generate(
            Recipe.maxIngredients + 1,
            (i) => Ingredient(id: 'ing_$i', name: '材料$i'),
          ),
        ),
        Recipe(
          id: '',
          title: 'テスト',
          steps: List.generate(
            Recipe.maxSteps + 1,
            (i) => RecipeStep(order: i + 1, instruction: '手順$i'),
          ),
        ),
      ];

      for (final invalid in invalidCases) {
        expect(
          () => repository.createRecipe('user_1', invalid),
          throwsA(isA<RecipeFailure>()),
        );
      }
    });
  });

  group('FirebaseException の変換', () {
    test('permission-denied / unavailable / not-found / default を変換する', () async {
      final cases = {
        'permission-denied': '保存権限がありません。再度ログインしてください。',
        'unavailable': 'ネットワークに接続できませんでした。接続を確認して再試行してください。',
        'not-found': '対象のレシピが見つかりませんでした。',
        'unknown': 'レシピの登録に失敗しました。',
      };

      for (final entry in cases.entries) {
        final repo = RecipeRepository(
          firestore: _FakeFirestore(
            errorToThrow: FirebaseException(
              plugin: 'cloud_firestore',
              code: entry.key,
            ),
          ),
        );
        await expectLater(
          repo.createRecipe('user_1', const Recipe(id: '', title: 'テスト')),
          throwsA(
            isA<RecipeFailure>()
                .having((e) => e.message, 'message', entry.value)
                .having((e) => e.code, 'code', entry.key),
          ),
        );
      }
    });
  });
}
