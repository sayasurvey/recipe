import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe_validator.dart';

void main() {
  group('validateTitle', () {
    test('空文字・空白のみはエラーを返す', () {
      expect(RecipeValidator.validateTitle(null), isNotNull);
      expect(RecipeValidator.validateTitle(''), isNotNull);
      expect(RecipeValidator.validateTitle('   '), isNotNull);
    });

    test('上限ちょうどは許可し、上限+1はエラーを返す', () {
      expect(
        RecipeValidator.validateTitle('あ' * Recipe.maxTitleLength),
        isNull,
      );
      expect(
        RecipeValidator.validateTitle('あ' * (Recipe.maxTitleLength + 1)),
        isNotNull,
      );
    });
  });

  group('validateServingsText / validateServings', () {
    test('有効な整数・小数は許可する', () {
      expect(RecipeValidator.validateServingsText('1'), isNull);
      expect(RecipeValidator.validateServingsText('2.5'), isNull);
      expect(
        RecipeValidator.validateServingsText('${Recipe.maxServings.toInt()}'),
        isNull,
      );
    });

    test('空文字・非数値・0以下・上限超過・NaN・Infinityはエラーを返す', () {
      for (final bad in ['', 'abc', '0', '-1', '1001', 'NaN', 'Infinity']) {
        expect(RecipeValidator.validateServingsText(bad), isNotNull);
      }
      for (final bad in [0.0, -0.5, 1000.1, double.nan, double.infinity]) {
        expect(RecipeValidator.validateServings(bad), isNotNull);
      }
    });
  });

  group('validateCookingTimeText / validateCookingTime', () {
    test('空欄・0・上限ちょうどは許可する', () {
      expect(RecipeValidator.validateCookingTimeText(null), isNull);
      expect(RecipeValidator.validateCookingTimeText(''), isNull);
      expect(RecipeValidator.validateCookingTimeText('   '), isNull);
      expect(RecipeValidator.validateCookingTimeText('0'), isNull);
      expect(
        RecipeValidator.validateCookingTimeText(
          '${Recipe.maxCookingTimeMinutes}',
        ),
        isNull,
      );
    });

    test('負値・小数・非数値・上限+1はエラーを返す', () {
      for (final bad in [
        '-1',
        '1.5',
        'abc',
        '${Recipe.maxCookingTimeMinutes + 1}',
      ]) {
        expect(RecipeValidator.validateCookingTimeText(bad), isNotNull);
      }
      expect(RecipeValidator.validateCookingTime(-1), isNotNull);
      expect(
        RecipeValidator.validateCookingTime(Recipe.maxCookingTimeMinutes + 1),
        isNotNull,
      );
    });
  });

  group('validateWebUrl', () {
    test('空欄および http / https URL は許可する', () {
      expect(RecipeValidator.validateWebUrl(null), isNull);
      expect(RecipeValidator.validateWebUrl(''), isNull);
      expect(
        RecipeValidator.validateWebUrl('https://example.com/recipe/1'),
        isNull,
      );
      expect(
        RecipeValidator.validateWebUrl('http://example.com/recipe/1'),
        isNull,
      );
    });

    test('非Webスキーム・ホスト空・上限超過はエラーを返す', () {
      for (final bad in [
        'ftp://example.com/recipe',
        'javascript:alert(1)',
        'https://',
        'not-a-url',
        'https://example.com/${'a' * Recipe.maxUrlLength}',
      ]) {
        expect(RecipeValidator.validateWebUrl(bad), isNotNull);
      }
    });
  });

  group('validateForSave', () {
    test('正常なレシピは null を返す', () {
      const recipe = Recipe(
        id: 'r1',
        title: '親子丼',
        servings: 2,
        cookingTimeMinutes: 20,
        sourceType: RecipeSourceType.web,
        sourceUrl: 'https://example.com/oyakodon',
        rating: 4.5,
        ingredients: [Ingredient(id: 'ing_1', name: '鶏もも肉', amount: '200g')],
        steps: [RecipeStep(order: 1, instruction: '煮る', note: '弱火')],
      );
      expect(RecipeValidator.validateForSave(recipe), isNull);
    });

    test('材料名・分量・手順・コツメモの上限超過はエラーを返す', () {
      final invalidCases = [
        Recipe(
          id: 'r1',
          title: 'テスト',
          ingredients: [
            Ingredient(
              id: 'ing_1',
              name: 'あ' * (Recipe.maxIngredientNameLength + 1),
            ),
          ],
        ),
        Recipe(
          id: 'r1',
          title: 'テスト',
          ingredients: [
            Ingredient(
              id: 'ing_1',
              name: '塩',
              amount: '1' * (Recipe.maxIngredientAmountLength + 1),
            ),
          ],
        ),
        Recipe(
          id: 'r1',
          title: 'テスト',
          steps: [
            RecipeStep(
              order: 1,
              instruction: 'あ' * (Recipe.maxStepInstructionLength + 1),
            ),
          ],
        ),
        Recipe(
          id: 'r1',
          title: 'テスト',
          steps: [
            RecipeStep(
              order: 1,
              instruction: '切る',
              note: 'あ' * (Recipe.maxStepNoteLength + 1),
            ),
          ],
        ),
        const Recipe(
          id: 'r1',
          title: 'テスト',
          cookingTimeMinutes: Recipe.maxCookingTimeMinutes + 1,
        ),
      ];

      for (final recipe in invalidCases) {
        expect(RecipeValidator.validateForSave(recipe), isNotNull);
      }
    });

    test('書籍情報・メモ・folderIds・rating・件数上限超過はエラーを返す', () {
      final invalidCases = [
        Recipe(
          id: 'r1',
          title: 'テスト',
          sourceBookTitle: 'あ' * (Recipe.maxBookTitleLength + 1),
        ),
        Recipe(
          id: 'r1',
          title: 'テスト',
          sourceBookPage: '1' * (Recipe.maxBookPageLength + 1),
        ),
        Recipe(
          id: 'r1',
          title: 'テスト',
          notes: 'あ' * (Recipe.maxNotesLength + 1),
        ),
        Recipe(
          id: 'r1',
          title: 'テスト',
          tasteMemo: 'あ' * (Recipe.maxTasteMemoLength + 1),
        ),
        Recipe(
          id: 'r1',
          title: 'テスト',
          folderIds: List.generate(Recipe.maxFolderIds + 1, (i) => 'f_$i'),
        ),
        const Recipe(id: 'r1', title: 'テスト', rating: -0.1),
        const Recipe(id: 'r1', title: 'テスト', rating: 5.1),
        const Recipe(id: 'r1', title: 'テスト', rating: double.nan),
        const Recipe(id: 'r1', title: 'テスト', rating: double.infinity),
        Recipe(
          id: 'r1',
          title: 'テスト',
          ingredients: List.generate(
            Recipe.maxIngredients + 1,
            (i) => Ingredient(id: 'ing_$i', name: '材料$i'),
          ),
        ),
        Recipe(
          id: 'r1',
          title: 'テスト',
          steps: List.generate(
            Recipe.maxSteps + 1,
            (i) => RecipeStep(order: i + 1, instruction: '手順$i'),
          ),
        ),
      ];

      for (final recipe in invalidCases) {
        expect(RecipeValidator.validateForSave(recipe), isNotNull);
      }
    });

    test('sourceType が web 以外の場合は不正な sourceUrl を無視する', () {
      const manual = Recipe(
        id: 'r1',
        title: '手動レシピ',
        sourceType: RecipeSourceType.manual,
        sourceUrl: 'javascript:alert(1)',
      );
      const book = Recipe(
        id: 'r2',
        title: '書籍レシピ',
        sourceType: RecipeSourceType.book,
        sourceUrl: 'not-a-url',
      );
      expect(RecipeValidator.validateForSave(manual), isNull);
      expect(RecipeValidator.validateForSave(book), isNull);
    });
  });

  group('validateIngredientRowCompleteness / validateStepRowCompleteness', () {
    test('材料行の整合性エラー判定が正しく動作する', () {
      expect(
        RecipeValidator.validateIngredientRowCompleteness(
          hasUnnamedIngredient: false,
        ),
        isNull,
      );
      expect(
        RecipeValidator.validateIngredientRowCompleteness(
          hasUnnamedIngredient: true,
        ),
        '分量を入力した材料には材料名も入力してください。',
      );
    });

    test('手順行の整合性エラー判定が正しく動作する', () {
      expect(
        RecipeValidator.validateStepRowCompleteness(
          hasEmptyStepInstruction: false,
        ),
        isNull,
      );
      expect(
        RecipeValidator.validateStepRowCompleteness(
          hasEmptyStepInstruction: true,
        ),
        'コツメモを入力した手順には手順テキストも入力してください。',
      );
    });
  });
}
