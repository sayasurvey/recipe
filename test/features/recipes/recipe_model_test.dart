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
            amount: ' 300 ',
            unit: ' g ',
            group: '   ',
            note: ' そぎ切り ',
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
      expect(ingredients.single['amount'], '300');
      expect(ingredients.single['unit'], 'g');
      expect(ingredients.single['group'], isNull);
      expect(ingredients.single['note'], 'そぎ切り');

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
            {'name': '鶏もも肉', 'amount': '150', 'unit': 'g'},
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
  });
}
