import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';

void main() {
  group('Recipe モデル', () {
    test('toFirestoreMap は手順の order を連番に正規化し不要な引用元を null にする', () {
      const recipe = Recipe(
        id: 'recipe_001',
        title: '  鶏むね肉のネギ塩だれ  ',
        sourceType: RecipeSourceType.web,
        sourceUrl: '  https://example.com/recipe/1  ',
        sourceBookTitle: '無視されるべき書籍名',
        sourceBookPage: 'p.10',
        servings: 2,
        cookingTimeMinutes: 15,
        ingredients: [
          Ingredient(
            id: 'ing_1',
            name: ' 鶏むね肉 ',
            amount: ' 300g ',
          ),
        ],
        steps: [
          RecipeStep(order: 9, instruction: ' 切る ', note: '  '),
          RecipeStep(order: 3, instruction: ' 焼く ', note: ' 弱火で '),
        ],
        notes: ' お弁当にもOK ',
        rating: 4.5,
        tasteMemo: ' さっぱり ',
        isFavorite: true,
      );

      final map = recipe.toFirestoreMap();

      expect(map['title'], '鶏むね肉のネギ塩だれ');
      expect(map['sourceType'], 'web');
      expect(map['sourceUrl'], 'https://example.com/recipe/1');
      expect(map['sourceBookTitle'], isNull);
      expect(map['sourceBookPage'], isNull);
      expect(map['servings'], 2);
      expect(map['cookingTimeMinutes'], 15);
      expect(map['isFavorite'], isTrue);
      expect(map['createdAt'], isNull);
      expect(map['updatedAt'], isNull);

      final ingredients = map['ingredients'] as List<Map<String, dynamic>>;
      expect(ingredients.single['name'], '鶏むね肉');
      expect(ingredients.single['amount'], '300g');
      expect(ingredients.single.containsKey('unit'), isFalse);
      expect(ingredients.single.containsKey('group'), isFalse);
      expect(ingredients.single.containsKey('note'), isFalse);

      final steps = map['steps'] as List<Map<String, dynamic>>;
      expect(steps[0]['order'], 1);
      expect(steps[0]['instruction'], '切る');
      expect(steps[0]['note'], isNull);
      expect(steps[1]['order'], 2);
      expect(steps[1]['instruction'], '焼く');
      expect(steps[1]['note'], '弱火で');
    });

    test('fromMap は手順を order 順にソートしデフォルト値を補完する', () {
      final createdAt = DateTime(2026, 12, 31, 12, 0);
      final recipe = Recipe.fromMap(
        {
          'title': '親子丼',
          'sourceType': 'book',
          'sourceBookTitle': '毎日のごはん',
          'sourceBookPage': 'p.42',
          'servings': 1.5,
          'steps': [
            {'order': 2, 'instruction': '卵でとじる'},
            {'order': 1, 'instruction': '鶏肉を煮る'},
          ],
          'ingredients': [
            {'name': '鶏もも肉', 'amount': '150g'},
          ],
          'createdAt': Timestamp.fromDate(createdAt),
        },
        id: 'recipe_002',
      );

      expect(recipe.id, 'recipe_002');
      expect(recipe.title, '親子丼');
      expect(recipe.sourceType, RecipeSourceType.book);
      expect(recipe.sourceBookTitle, '毎日のごはん');
      expect(recipe.sourceBookPage, 'p.42');
      expect(recipe.formattedServings, '1.5人前');
      expect(recipe.ingredients.single.id, 'ing_1');
      expect(recipe.steps.map((s) => s.instruction), ['鶏肉を煮る', '卵でとじる']);
      expect(recipe.createdAt, createdAt);
      expect(recipe.isFavorite, isFalse);
      expect(recipe.cookedCount, 0);
    });

    test('toEditableFirestoreMap は非編集フィールドを含めない', () {
      const recipe = Recipe(
        id: 'r1',
        title: '  唐揚げ  ',
        imageUrl: 'https://example.com/image.png',
        imageStoragePath: 'users/u1/recipes/r1.png',
        imageSource: RecipeImageSource.userPhoto,
        sourceType: RecipeSourceType.book,
        sourceBookTitle: '定番おかず',
        sourceBookPage: 'p.12',
        servings: 2.0,
        cookingTimeMinutes: 20,
        cookedCount: 5,
        folderIds: ['f1'],
        isFavorite: true,
      );

      final map = recipe.toEditableFirestoreMap();

      expect(map['title'], '唐揚げ');
      expect(map['servings'], 2);
      expect(map['sourceBookTitle'], '定番おかず');
      expect(map['sourceBookPage'], 'p.12');
      expect(map['sourceUrl'], isNull);
      expect(map.containsKey('cookedCount'), isFalse);
      expect(map.containsKey('lastCookedAt'), isFalse);
      expect(map.containsKey('folderIds'), isFalse);
      expect(map.containsKey('imageUrl'), isFalse);
      expect(map.containsKey('imageStoragePath'), isFalse);
      expect(map.containsKey('imageSource'), isFalse);
      expect(map.containsKey('createdAt'), isFalse);
    });

    test('未知の enum 値や不正型要素を安全にフォールバック・スキップする', () {
      final recipe = Recipe.fromMap(
        {
          'title': 'フォールバックテスト',
          'sourceType': 'unknown_type',
          'imageSource': 'unknown_image',
          'ingredients': [
            'invalid_string',
            {'name': '塩', 'amount': 1},
          ],
          'steps': [
            123,
            {'instruction': '混ぜる'},
          ],
          'folderIds': ['f1', 42, 'f2'],
        },
        id: 'r_fallback',
      );

      expect(recipe.sourceType, RecipeSourceType.manual);
      expect(recipe.imageSource, RecipeImageSource.none);
      expect(recipe.ingredients.length, 1);
      expect(recipe.ingredients.single.name, '塩');
      expect(recipe.ingredients.single.amount, '1');
      expect(recipe.steps.length, 1);
      expect(recipe.steps.single.order, 2);
      expect(recipe.folderIds, ['f1', 'f2']);
    });

    test('Recipe / Ingredient / RecipeStep の等価性と hashCode が一致する', () {
      const a = Recipe(
        id: 'r1',
        title: '味噌汁',
        servings: 2,
        ingredients: [Ingredient(id: 'ing_1', name: '味噌', amount: '大さじ2')],
        steps: [RecipeStep(order: 1, instruction: '溶かす')],
      );
      const b = Recipe(
        id: 'r1',
        title: '味噌汁',
        servings: 2,
        ingredients: [Ingredient(id: 'ing_1', name: '味噌', amount: '大さじ2')],
        steps: [RecipeStep(order: 1, instruction: '溶かす')],
      );
      const c = Recipe(id: 'r1', title: '豚汁', servings: 2);

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
      expect(a.ingredients.single, equals(b.ingredients.single));
      expect(
        a.ingredients.single.hashCode,
        equals(b.ingredients.single.hashCode),
      );
      expect(a.steps.single, equals(b.steps.single));
      expect(a.steps.single.hashCode, equals(b.steps.single.hashCode));
    });

    test('copyWith で明示的に null を渡すと nullable フィールドをクリアできる', () {
      final original = Recipe(
        id: 'r1',
        title: 'テスト',
        sourceUrl: 'https://example.com',
        cookingTimeMinutes: 15,
        rating: 4.0,
        notes: '備考',
        tasteMemo: 'メモ',
        lastCookedAt: DateTime(2026, 12, 31),
        ingredients: const [
          Ingredient(
            id: 'ing_1',
            name: '塩',
          ),
        ],
        steps: const [
          RecipeStep(order: 1, instruction: '振る', note: '均一に'),
        ],
      );

      final cleared = original.copyWith(
        sourceUrl: null,
        cookingTimeMinutes: null,
        rating: null,
        notes: null,
        tasteMemo: null,
        lastCookedAt: null,
        steps: [original.steps.single.copyWith(note: null)],
      );

      expect(cleared.title, 'テスト');
      expect(cleared.sourceUrl, isNull);
      expect(cleared.cookingTimeMinutes, isNull);
      expect(cleared.rating, isNull);
      expect(cleared.notes, isNull);
      expect(cleared.tasteMemo, isNull);
      expect(cleared.lastCookedAt, isNull);
      expect(cleared.steps.single.note, isNull);

      final kept = original.copyWith(title: '変更後');
      expect(kept.notes, '備考');
      expect(kept.rating, 4.0);
    });

    test('fromMap で createdAt / updatedAt が不正型の場合は null になり、昇順 steps は維持される', () {
      final recipe = Recipe.fromMap(
        {
          'title': '日時フォールバック',
          'createdAt': 'not-a-timestamp',
          'updatedAt': 12345,
          'steps': [
            {'order': 1, 'instruction': '手順1'},
            {'order': 2, 'instruction': '手順2'},
            {'order': 3, 'instruction': '手順3'},
          ],
        },
        id: 'r_date',
      );

      expect(recipe.createdAt, isNull);
      expect(recipe.updatedAt, isNull);
      expect(recipe.steps.map((s) => s.order).toList(), [1, 2, 3]);
    });
  });
}
