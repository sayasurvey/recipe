import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_form_draft.dart';

void main() {
  group('RecipeFormDraft', () {
    test('既存 ing_5 存在時に新規追加した材料IDが衝突せず、削除後も採番が進む', () {
      final draft = RecipeFormDraft(
        initialRecipe: const Recipe(
          id: 'r1',
          title: 'IDテスト',
          ingredients: [
            Ingredient(id: 'ing_5', name: '玉ねぎ', amount: '1個'),
          ],
        ),
      );
      addTearDown(draft.dispose);

      expect(draft.ingredientsNotifier.value.single.id, 'ing_5');

      draft.addIngredient();
      expect(draft.ingredientsNotifier.value.length, 2);
      expect(draft.ingredientsNotifier.value[1].id, 'ing_6');

      // 削除して再追加しても既存IDと衝突しない
      draft.removeIngredient(1);
      draft.addIngredient();
      expect(draft.ingredientsNotifier.value.length, 2);
      expect(draft.ingredientsNotifier.value[1].id, 'ing_7');
    });

    test('markDirty() は初回のみ通知し、不要になったリスナーを解除する', () {
      final draft = RecipeFormDraft();
      addTearDown(draft.dispose);

      var notifyCount = 0;
      draft.isDirtyNotifier.addListener(() {
        notifyCount++;
      });

      expect(draft.isDirtyNotifier.value, isFalse);

      // 最初のテキスト入力で dirty になる
      draft.titleController.text = 'カレー';
      expect(draft.isDirtyNotifier.value, isTrue);
      expect(notifyCount, 1);

      // 以降の入力や markDirty 呼び出しでは再通知しない
      draft.titleController.text = 'カレーライス';
      draft.notesController.text = 'メモ';
      draft.markDirty();
      expect(notifyCount, 1);

      // clearDirty() でフラグをリセットできる
      draft.clearDirty();
      expect(draft.isDirtyNotifier.value, isFalse);
      expect(notifyCount, 2);

      // リスナーは解除済みのため、clearDirty() 後の通常入力で再発火しない
      draft.titleController.text = '更新後';
      expect(draft.isDirtyNotifier.value, isFalse);
      expect(notifyCount, 2);
    });

    test('buildRecipe() は不完全な材料行・手順行の行番号とインデックスを返し、削除時にエラーキーをクリアする', () {
      final draft = RecipeFormDraft(
        initialRecipe: const Recipe(
          id: 'r1',
          title: '行エラーテスト',
          ingredients: [
            Ingredient(id: 'ing_1', name: '玉ねぎ', amount: '1個'),
            Ingredient(id: 'ing_2', name: '', amount: '100g'),
          ],
          steps: [
            RecipeStep(order: 1, instruction: '切る'),
            RecipeStep(order: 2, instruction: '', note: '弱火で'),
          ],
        ),
      );
      addTearDown(draft.dispose);

      // 材料2行目のエラー
      final ingResult = draft.buildRecipe();
      expect(ingResult.recipe, isNull);
      expect(ingResult.error?.errorIngredientIndex, 1);
      final badIngKey = draft.ingredientsNotifier.value[1].keyId;
      expect(ingResult.error?.errorIngredientKeyId, badIngKey);
      expect(draft.errorIngredientKeyNotifier.value, badIngKey);
      expect(ingResult.error?.message, '2番目の材料：分量を入力した材料には材料名も入力してください。');

      // 該当材料行を削除するとエラーキーがクリアされる
      draft.removeIngredient(1);
      expect(draft.errorIngredientKeyNotifier.value, isNull);

      // 続いて手順2行目のエラーが検出される
      final stepResult = draft.buildRecipe();
      expect(stepResult.recipe, isNull);
      expect(stepResult.error?.errorStepIndex, 1);
      final badStepKey = draft.stepsNotifier.value[1].keyId;
      expect(stepResult.error?.errorStepKeyId, badStepKey);
      expect(draft.errorStepKeyNotifier.value, badStepKey);
      expect(stepResult.error?.message, '2番目の手順：コツメモを入力した手順には手順テキストも入力してください。');

      // 該当手順行を削除するとエラーキーがクリアされ、buildRecipe() が成功する
      draft.removeStep(1);
      expect(draft.errorStepKeyNotifier.value, isNull);

      final okResult = draft.buildRecipe();
      expect(okResult.error, isNull);
      expect(okResult.recipe, isNotNull);
      expect(okResult.recipe!.ingredients.length, 1);
      expect(okResult.recipe!.steps.length, 1);
    });

    test('reorderIngredient / reorderStep で並び順が更新され、buildRecipe() に反映される', () {
      final draft = RecipeFormDraft(
        initialRecipe: const Recipe(
          id: 'r1',
          title: '並び替えテスト',
          ingredients: [
            Ingredient(id: 'ing_1', name: 'A'),
            Ingredient(id: 'ing_2', name: 'B'),
          ],
          steps: [
            RecipeStep(order: 1, instruction: '手順1'),
            RecipeStep(order: 2, instruction: '手順2'),
          ],
        ),
      );
      addTearDown(draft.dispose);

      draft.reorderIngredient(0, 1);
      draft.reorderStep(0, 1);

      final result = draft.buildRecipe();
      expect(result.error, isNull);
      expect(
        result.recipe!.ingredients.map((e) => e.name).toList(),
        ['B', 'A'],
      );
      expect(
        result.recipe!.steps.map((e) => e.instruction).toList(),
        ['手順2', '手順1'],
      );
      expect(
        result.recipe!.steps.map((e) => e.order).toList(),
        [1, 2],
      );
    });

    test('buildRecipe() は基準人数・調理時間の不正値でエラーを返す', () {
      final draft = RecipeFormDraft(
        initialRecipe: const Recipe(id: 'r1', title: '数値テスト'),
      );
      addTearDown(draft.dispose);

      draft.servingsController.text = '0';
      expect(draft.buildRecipe().error, isNotNull);

      draft.servingsController.text = '2';
      draft.cookingTimeController.text = '-5';
      expect(draft.buildRecipe().error, isNotNull);

      draft.cookingTimeController.text = '';
      final ok = draft.buildRecipe();
      expect(ok.error, isNull);
      expect(ok.recipe?.cookingTimeMinutes, isNull);
    });

    test('dispose() が全コントローラ・Notifier を問題なく解放する', () {
      final draft = RecipeFormDraft();
      draft.addIngredient();
      draft.addStep();
      expect(() => draft.dispose(), returnsNormally);
    });
  });
}
