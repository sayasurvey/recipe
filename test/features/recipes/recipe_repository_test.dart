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
  _FakeQuery(
    this.path,
    this._store, {
    this.limitValue,
    this.orderByField,
    this.descending = false,
    this.errorToThrow,
  });

  final String path;
  final Map<String, Map<String, dynamic>> _store;
  final int? limitValue;
  final String? orderByField;
  final bool descending;
  final Object? errorToThrow;

  @override
  Query<Map<String, dynamic>> orderBy(Object field, {bool descending = false}) {
    return _FakeQuery(
      path,
      _store,
      limitValue: limitValue,
      orderByField: field.toString(),
      descending: descending,
      errorToThrow: errorToThrow,
    );
  }

  @override
  Query<Map<String, dynamic>> limit(int limit) {
    return _FakeQuery(
      path,
      _store,
      limitValue: limit,
      orderByField: orderByField,
      descending: descending,
      errorToThrow: errorToThrow,
    );
  }

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) {
    if (errorToThrow != null) {
      return Stream.error(errorToThrow!);
    }
    final matching = _store.entries
        .where((e) => e.key.startsWith('$path/'))
        .toList();
    if (orderByField != null) {
      matching.sort((a, b) {
        final av = a.value[orderByField!];
        final bv = b.value[orderByField!];
        int cmp;
        if (av is Timestamp && bv is Timestamp) {
          cmp = av.compareTo(bv);
        } else if (av is Comparable && bv is Comparable) {
          cmp = av.compareTo(bv);
        } else {
          cmp = 0;
        }
        return descending ? -cmp : cmp;
      });
    }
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
    if (errorToThrow != null) {
      return Stream.error(errorToThrow!);
    }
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
    return _FakeQuery(
      path,
      _store,
      orderByField: field.toString(),
      descending: descending,
      errorToThrow: errorToThrow,
    );
  }
}

class _IdCounter {
  _IdCounter(this.value);
  int value;
  int next() => ++value;
}

class _FakeWriteBatch extends Fake implements WriteBatch {
  _FakeWriteBatch(this._store, this._onCommit, {this.errorToThrow});

  final Map<String, Map<String, dynamic>> _store;
  final void Function() _onCommit;
  final Object? errorToThrow;
  final List<String> _deletePaths = [];

  @override
  void delete(DocumentReference<Object?> document) {
    _deletePaths.add(document.path);
  }

  @override
  Future<void> commit() async {
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    for (final path in _deletePaths) {
      _store.remove(path);
    }
    _onCommit();
  }
}

class _FakeFirestore extends Fake implements FirebaseFirestore {
  _FakeFirestore({this.errorToThrow});

  final Map<String, Map<String, dynamic>> store = {};
  final Object? errorToThrow;
  int batchCommitCount = 0;

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    return _FakeCollectionReference(
      collectionPath,
      store,
      errorToThrow: errorToThrow,
    );
  }

  @override
  WriteBatch batch() {
    return _FakeWriteBatch(
      store,
      () => batchCommitCount++,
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
      ingredients: [Ingredient(id: 'ing_1', name: '玉ねぎ', amount: '2個')],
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

  test('updateRecipe は ID が空または不正セグメントの場合に RecipeFailure を投げる', () async {
    for (final badId in ['', 'a/b', '.', '..']) {
      final invalid = Recipe(id: badId, title: 'テスト');
      expect(
        () => repository.updateRecipe('user_1', invalid),
        throwsA(isA<RecipeFailure>()),
      );
    }
  });

  test('deleteRecipe / watchRecipe は ID が空または不正セグメントの場合に RecipeFailure を返す', () async {
    for (final badId in ['', 'a/b', '.', '..']) {
      await expectLater(
        repository.deleteRecipe('user_1', badId),
        throwsA(isA<RecipeFailure>()),
      );
      await expectLater(
        repository.watchRecipe('user_1', badId),
        emitsError(isA<RecipeFailure>()),
      );
    }
  });

  test('各メソッドは uid が空または不正セグメントの場合に RecipeFailure を返す', () async {
    for (final badUid in ['', 'u/1', '.', '..']) {
      await expectLater(
        repository.watchRecipes(badUid),
        emitsError(isA<RecipeFailure>()),
      );
      await expectLater(
        repository.watchRecipe(badUid, 'r1'),
        emitsError(isA<RecipeFailure>()),
      );
      await expectLater(
        repository.createRecipe(badUid, const Recipe(id: '', title: 'テスト')),
        throwsA(isA<RecipeFailure>()),
      );
      await expectLater(
        repository.updateRecipe(badUid, const Recipe(id: 'r1', title: 'テスト')),
        throwsA(isA<RecipeFailure>()),
      );
      await expectLater(
        repository.deleteRecipe(badUid, 'r1'),
        throwsA(isA<RecipeFailure>()),
      );
    }
  });

  test('updateRecipe は存在しないドキュメント更新時に not-found の RecipeFailure を投げる', () async {
    await expectLater(
      repository.updateRecipe('user_1', const Recipe(id: 'missing', title: 'テスト')),
      throwsA(
        isA<RecipeFailure>().having((e) => e.code, 'code', 'not-found'),
      ),
    );
  });

  test('watchRecipes と watchRecipe でドキュメントを更新日時降順で購読できる', () async {
    fakeFirestore.store['users/user_1/recipes/r1'] = {
      'id': 'r1',
      'title': '肉じゃが',
      'updatedAt': Timestamp.fromDate(DateTime(2026, 12, 1)),
    };
    fakeFirestore.store['users/user_1/recipes/r2'] = {
      'id': 'r2',
      'title': '筑前煮',
      'updatedAt': Timestamp.fromDate(DateTime(2026, 12, 20)),
    };
    fakeFirestore.store['users/user_1/recipes/r3'] = {
      'id': 'r3',
      'title': '豚汁',
      'updatedAt': Timestamp.fromDate(DateTime(2026, 12, 10)),
    };

    final list = await repository.watchRecipes('user_1').first;
    expect(list.map((r) => r.id).toList(), ['r2', 'r3', 'r1']);

    final unlimited = await repository.watchRecipes('user_1', limit: null).first;
    expect(unlimited.length, 3);

    final limited = await repository.watchRecipes('user_1', limit: 1).first;
    expect(limited.map((r) => r.id).toList(), ['r2']);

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

  group('deleteRecipes', () {
    test('複数レシピを一括削除し、重複IDは無視する', () async {
      fakeFirestore.store['users/user_1/recipes/r1'] = {'id': 'r1', 'title': 'A'};
      fakeFirestore.store['users/user_1/recipes/r2'] = {'id': 'r2', 'title': 'B'};
      fakeFirestore.store['users/user_1/recipes/r3'] = {'id': 'r3', 'title': 'C'};

      await repository.deleteRecipes('user_1', ['r1', 'r3', 'r1']);

      expect(fakeFirestore.store.containsKey('users/user_1/recipes/r1'), isFalse);
      expect(fakeFirestore.store.containsKey('users/user_1/recipes/r2'), isTrue);
      expect(fakeFirestore.store.containsKey('users/user_1/recipes/r3'), isFalse);
      expect(fakeFirestore.batchCommitCount, 1);
    });

    test('空リストの場合はバッチを実行しない', () async {
      await repository.deleteRecipes('user_1', const []);
      expect(fakeFirestore.batchCommitCount, 0);
    });

    test('上限件数を超える場合はバッチを分割して削除する', () async {
      final total = RecipeRepository.maxBatchDeleteSize + 2;
      final ids = <String>[];
      for (var i = 0; i < total; i++) {
        final id = 'r$i';
        ids.add(id);
        fakeFirestore.store['users/user_1/recipes/$id'] = {
          'id': id,
          'title': 'レシピ$i',
        };
      }

      await repository.deleteRecipes('user_1', ids);

      expect(fakeFirestore.store, isEmpty);
      expect(fakeFirestore.batchCommitCount, 2);
    });

    test('不正な uid または recipeId を含む場合は RecipeFailure を投げる', () async {
      await expectLater(
        repository.deleteRecipes('bad/uid', ['r1']),
        throwsA(isA<RecipeFailure>()),
      );
      await expectLater(
        repository.deleteRecipes('user_1', ['r1', 'a/b']),
        throwsA(isA<RecipeFailure>()),
      );
      expect(fakeFirestore.batchCommitCount, 0);
    });

    test('FirebaseException および予期しない例外を RecipeFailure に変換する', () async {
      final permissionRepo = RecipeRepository(
        firestore: _FakeFirestore(
          errorToThrow: FirebaseException(
            plugin: 'cloud_firestore',
            code: 'permission-denied',
          ),
        ),
      );
      await expectLater(
        permissionRepo.deleteRecipes('user_1', ['r1']),
        throwsA(
          isA<RecipeFailure>().having(
            (e) => e.code,
            'code',
            'permission-denied',
          ),
        ),
      );

      final unavailableRepo = RecipeRepository(
        firestore: _FakeFirestore(
          errorToThrow: FirebaseException(
            plugin: 'cloud_firestore',
            code: 'unavailable',
          ),
        ),
      );
      await expectLater(
        unavailableRepo.deleteRecipes('user_1', ['r1']),
        throwsA(
          isA<RecipeFailure>().having((e) => e.code, 'code', 'unavailable'),
        ),
      );

      final unexpectedRepo = RecipeRepository(
        firestore: _FakeFirestore(errorToThrow: StateError('boom')),
      );
      await expectLater(
        unexpectedRepo.deleteRecipes('user_1', ['r1']),
        throwsA(
          isA<RecipeFailure>().having(
            (e) => e.message,
            'message',
            'レシピの削除に失敗しました。時間をおいて再試行してください。',
          ),
        ),
      );
    });
  });

  group('updateRecipeImage', () {
    test('正常更新でメタデータと serverTimestamp が保存される', () async {
      fakeFirestore.store['users/user_1/recipes/r1'] = {
        'id': 'r1',
        'title': 'ココアマフィン',
      };

      await repository.updateRecipeImage(
        'user_1',
        recipeId: 'r1',
        imageUrl: '  https://example.com/r1.jpg  ',
        imageStoragePath: '  users/user_1/recipes/r1_123.jpg  ',
        imageSource: RecipeImageSource.aiGenerated,
        imagePrompt: '自然光のマフィン写真',
      );

      final saved = fakeFirestore.store['users/user_1/recipes/r1']!;
      expect(saved['imageUrl'], 'https://example.com/r1.jpg');
      expect(saved['imageStoragePath'], 'users/user_1/recipes/r1_123.jpg');
      expect(saved['imageSource'], RecipeImageSource.aiGenerated.value);
      expect(saved['imagePrompt'], '自然光のマフィン写真');
      expect(saved['updatedAt'], isA<FieldValue>());
    });

    test('imagePrompt は最大文字数で切り詰められ、空白のみは null になる', () async {
      fakeFirestore.store['users/user_1/recipes/r1'] = {
        'id': 'r1',
        'title': 'カレー',
      };

      await repository.updateRecipeImage(
        'user_1',
        recipeId: 'r1',
        imageUrl: 'https://example.com/r1.jpg',
        imageStoragePath: 'users/user_1/recipes/r1.jpg',
        imageSource: RecipeImageSource.aiGenerated,
        imagePrompt: 'a' * (Recipe.maxImagePromptLength + 50),
      );
      expect(
        (fakeFirestore.store['users/user_1/recipes/r1']!['imagePrompt']
                as String)
            .length,
        Recipe.maxImagePromptLength,
      );

      await repository.updateRecipeImage(
        'user_1',
        recipeId: 'r1',
        imageUrl: 'https://example.com/r1.jpg',
        imageStoragePath: 'users/user_1/recipes/r1.jpg',
        imageSource: RecipeImageSource.aiGenerated,
        imagePrompt: '   ',
      );
      expect(
        fakeFirestore.store['users/user_1/recipes/r1']!['imagePrompt'],
        isNull,
      );
    });

    test('不正な uid / recipeId / imageUrl / imageStoragePath は RecipeFailure を投げる', () async {
      await expectLater(
        repository.updateRecipeImage(
          'bad/uid',
          recipeId: 'r1',
          imageUrl: 'https://example.com/r1.jpg',
          imageStoragePath: 'users/bad/uid/recipes/r1.jpg',
          imageSource: RecipeImageSource.aiGenerated,
        ),
        throwsA(isA<RecipeFailure>()),
      );
      await expectLater(
        repository.updateRecipeImage(
          'user_1',
          recipeId: '..',
          imageUrl: 'https://example.com/r1.jpg',
          imageStoragePath: 'users/user_1/recipes/r1.jpg',
          imageSource: RecipeImageSource.aiGenerated,
        ),
        throwsA(isA<RecipeFailure>()),
      );
      await expectLater(
        repository.updateRecipeImage(
          'user_1',
          recipeId: 'r1',
          imageUrl: 'http://example.com/insecure.jpg',
          imageStoragePath: 'users/user_1/recipes/r1.jpg',
          imageSource: RecipeImageSource.aiGenerated,
        ),
        throwsA(isA<RecipeFailure>()),
      );
      await expectLater(
        repository.updateRecipeImage(
          'user_1',
          recipeId: 'r1',
          imageUrl: 'https://example.com/r1.jpg',
          imageStoragePath: 'users/other/recipes/r1.jpg',
          imageSource: RecipeImageSource.aiGenerated,
        ),
        throwsA(isA<RecipeFailure>()),
      );
      await expectLater(
        repository.updateRecipeImage(
          'user_1',
          recipeId: 'r1',
          imageUrl: 'https://example.com/r1.jpg',
          imageStoragePath: 'users/user_1/recipes/../secret.jpg',
          imageSource: RecipeImageSource.aiGenerated,
        ),
        throwsA(isA<RecipeFailure>()),
      );
    });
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

    test('updateRecipe もバリデーション異常系で RecipeFailure を投げる', () async {
      final invalidCases = [
        const Recipe(id: 'r1', title: '   '),
        const Recipe(
          id: 'r1',
          title: 'URL異常',
          sourceType: RecipeSourceType.web,
          sourceUrl: 'javascript:alert(1)',
        ),
        const Recipe(id: 'r1', title: '人数異常', servings: 0),
        const Recipe(id: 'r1', title: '調理時間異常', cookingTimeMinutes: -1),
        const Recipe(id: 'r1', title: '評価異常', rating: 6),
        Recipe(
          id: 'r1',
          title: 'メモ超過',
          notes: 'a' * (Recipe.maxNotesLength + 1),
        ),
      ];

      for (final invalid in invalidCases) {
        await expectLater(
          repository.updateRecipe('user_1', invalid),
          throwsA(isA<RecipeFailure>()),
        );
      }
    });
  });

  group('ストリームエラー伝播', () {
    test('watchRecipes / watchRecipe は Firestore ストリームエラーをそのまま伝播する', () async {
      final error = FirebaseException(
        plugin: 'cloud_firestore',
        code: 'permission-denied',
      );
      final errorRepo = RecipeRepository(
        firestore: _FakeFirestore(errorToThrow: error),
      );

      await expectLater(
        errorRepo.watchRecipes('user_1'),
        emitsError(
          isA<FirebaseException>().having(
            (e) => e.code,
            'code',
            'permission-denied',
          ),
        ),
      );
      await expectLater(
        errorRepo.watchRecipe('user_1', 'r1'),
        emitsError(
          isA<FirebaseException>().having(
            (e) => e.code,
            'code',
            'permission-denied',
          ),
        ),
      );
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
    test('updateRecipe / deleteRecipe の FirebaseException と予期しない例外を変換する', () async {
      final permissionRepo = RecipeRepository(
        firestore: _FakeFirestore(
          errorToThrow: FirebaseException(
            plugin: 'cloud_firestore',
            code: 'permission-denied',
          ),
        ),
      );
      await expectLater(
        permissionRepo.updateRecipe(
          'user_1',
          const Recipe(id: 'r1', title: 'テスト'),
        ),
        throwsA(
          isA<RecipeFailure>().having(
            (e) => e.code,
            'code',
            'permission-denied',
          ),
        ),
      );
      await expectLater(
        permissionRepo.deleteRecipe('user_1', 'r1'),
        throwsA(
          isA<RecipeFailure>().having(
            (e) => e.code,
            'code',
            'permission-denied',
          ),
        ),
      );

      final unexpectedRepo = RecipeRepository(
        firestore: _FakeFirestore(errorToThrow: StateError('boom')),
      );
      await expectLater(
        unexpectedRepo.updateRecipe(
          'user_1',
          const Recipe(id: 'r1', title: 'テスト'),
        ),
        throwsA(
          isA<RecipeFailure>().having(
            (e) => e.message,
            'message',
            'レシピの更新に失敗しました。時間をおいて再試行してください。',
          ),
        ),
      );
      await expectLater(
        unexpectedRepo.deleteRecipe('user_1', 'r1'),
        throwsA(
          isA<RecipeFailure>().having(
            (e) => e.message,
            'message',
            'レシピの削除に失敗しました。時間をおいて再試行してください。',
          ),
        ),
      );
    });

    test('normalizeAndValidateFolderIds はトリム・重複排除・件数上限・不正IDを検証する', () {
      expect(
        RecipeRepository.normalizeAndValidateFolderIds([
          ' f1 ',
          '',
          'f1',
          'f2',
        ]),
        ['f1', 'f2'],
      );
      expect(
        () => RecipeRepository.normalizeAndValidateFolderIds(
          List.generate(Recipe.maxFolderIds + 1, (i) => 'f_$i'),
        ),
        throwsA(isA<RecipeFailure>()),
      );
      expect(
        () => RecipeRepository.normalizeAndValidateFolderIds(['a/b']),
        throwsA(isA<RecipeFailure>()),
      );
    });

    test('updateRecipeFolders と updateRecipeFavorite が対象項目のみ更新する', () async {
      final firestore = _FakeFirestore();
      firestore.store['users/user_1/recipes/r1'] = {
        'id': 'r1',
        'title': '親子丼',
        'isFavorite': false,
        'folderIds': ['f1'],
      };
      final repo = RecipeRepository(firestore: firestore);

      await repo.updateRecipeFavorite(
        'user_1',
        recipeId: 'r1',
        isFavorite: true,
      );
      expect(firestore.store['users/user_1/recipes/r1']!['isFavorite'], isTrue);
      expect(
        firestore.store['users/user_1/recipes/r1']!['updatedAt'],
        isA<FieldValue>(),
      );

      await repo.updateRecipeFolders(
        'user_1',
        recipeId: 'r1',
        folderIds: [' f2 ', 'f2', ''],
      );
      expect(firestore.store['users/user_1/recipes/r1']!['folderIds'], ['f2']);
      expect(firestore.store['users/user_1/recipes/r1']!['title'], '親子丼');
    });

    test('updateRecipe(includeFolderIds: true) は folderIds を同一リクエストで更新する', () async {
      final firestore = _FakeFirestore();
      firestore.store['users/user_1/recipes/r1'] = {
        'id': 'r1',
        'title': '旧タイトル',
        'folderIds': ['f1'],
      };
      final repo = RecipeRepository(firestore: firestore);

      await repo.updateRecipe(
        'user_1',
        const Recipe(id: 'r1', title: '新タイトル', folderIds: [' f2 ', 'f2']),
        includeFolderIds: true,
      );

      expect(firestore.store['users/user_1/recipes/r1']!['title'], '新タイトル');
      expect(firestore.store['users/user_1/recipes/r1']!['folderIds'], ['f2']);
    });
  });
}
