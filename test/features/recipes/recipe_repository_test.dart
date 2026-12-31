// ignore_for_file: subtype_of_sealed_class
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';

class _FakeDocumentReference extends Fake
    implements DocumentReference<Map<String, dynamic>> {
  _FakeDocumentReference(this.path, this._store);

  @override
  final String path;
  final Map<String, Map<String, dynamic>> _store;

  @override
  String get id => path.split('/').last;

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    return _FakeCollectionReference('$path/$collectionPath', _store);
  }

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) async {
    _store[path] = Map<String, dynamic>.from(data);
  }

  @override
  Future<void> update(Map<Object, Object?> data) async {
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
    _store.remove(path);
  }
}

class _FakeCollectionReference extends Fake
    implements CollectionReference<Map<String, dynamic>> {
  _FakeCollectionReference(this.path, this._store, [int? counter])
    : _idGenerator = _IdCounter(counter ?? 0);

  @override
  final String path;
  final Map<String, Map<String, dynamic>> _store;
  final _IdCounter _idGenerator;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? docPath]) {
    final resolvedId = docPath ?? 'generated_${_idGenerator.next()}';
    return _FakeDocumentReference('$path/$resolvedId', _store);
  }
}

class _IdCounter {
  _IdCounter(this.value);
  int value;
  int next() => ++value;
}

class _FakeFirestore extends Fake implements FirebaseFirestore {
  final Map<String, Map<String, dynamic>> store = {};

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    return _FakeCollectionReference(collectionPath, store);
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

  test('updateRecipe は createdAt を変更せず更新フィールドと updatedAt を反映する', () async {
    final createdAt = Timestamp.fromDate(DateTime(2026, 12, 30));
    fakeFirestore.store['users/user_1/recipes/r1'] = {
      'id': 'r1',
      'title': '旧タイトル',
      'createdAt': createdAt,
      'updatedAt': createdAt,
    };

    const updated = Recipe(
      id: 'r1',
      title: '新タイトル',
      servings: 2,
    );

    await repository.updateRecipe('user_1', updated);

    final saved = fakeFirestore.store['users/user_1/recipes/r1']!;
    expect(saved['title'], '新タイトル');
    expect(saved['createdAt'], createdAt);
    expect(saved['updatedAt'], isA<FieldValue>());
  });

  test('createRecipe はタイトルが空の場合に RecipeFailure を投げる', () async {
    const invalid = Recipe(id: '', title: '   ');

    expect(
      () => repository.createRecipe('user_1', invalid),
      throwsA(isA<RecipeFailure>()),
    );
  });

  test('createRecipe は不正な Web URL の場合に RecipeFailure を投げる', () async {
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

  test('deleteRecipe でドキュメントが削除される', () async {
    fakeFirestore.store['users/user_1/recipes/r1'] = {
      'id': 'r1',
      'title': '削除対象',
    };

    await repository.deleteRecipe('user_1', 'r1');

    expect(fakeFirestore.store.containsKey('users/user_1/recipes/r1'), isFalse);
  });
}
