import 'package:recipe_pocket/features/recipes/domain/recipe.dart';

/// レシピ入力・保存時のバリデーションを一元管理するクラス。
///
/// UI フォームとリポジトリ双方でこのクラスを参照し、検証ルールとエラー文言の重複を防ぐ。
class RecipeValidator {
  RecipeValidator._();

  /// レシピ名のバリデーション。問題なければ `null` を返す。
  static String? validateTitle(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      return 'レシピ名を入力してください。';
    }
    if (trimmed.length > Recipe.maxTitleLength) {
      return 'レシピ名は${Recipe.maxTitleLength}文字以内で入力してください。';
    }
    return null;
  }

  /// 基準人数（文字列入力）のバリデーション。問題なければ `null` を返す。
  static String? validateServingsText(String? value) {
    final parsed = double.tryParse(value?.trim() ?? '');
    if (parsed == null) {
      return '0より大きく${Recipe.maxServings.toInt()}以下で入力';
    }
    return validateServings(parsed, compact: true);
  }

  /// 基準人数（数値）のバリデーション。問題なければ `null` を返す。
  static String? validateServings(double servings, {bool compact = false}) {
    if (!servings.isFinite || servings <= 0 || servings > Recipe.maxServings) {
      return compact
          ? '0より大きく${Recipe.maxServings.toInt()}以下で入力'
          : '基準人数は0より大きく${Recipe.maxServings.toInt()}以下の範囲で入力してください。';
    }
    return null;
  }

  /// 調理時間（文字列入力）のバリデーション。空欄は許容する。
  static String? validateCookingTimeText(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      return null;
    }
    final parsed = int.tryParse(trimmed);
    if (parsed == null || parsed < 0 || parsed > Recipe.maxCookingTimeMinutes) {
      return '0〜${Recipe.maxCookingTimeMinutes}分で入力';
    }
    return null;
  }

  /// 調理時間（数値）のバリデーション。
  static String? validateCookingTime(int? minutes) {
    if (minutes != null &&
        (minutes < 0 || minutes > Recipe.maxCookingTimeMinutes)) {
      return '調理時間は0〜${Recipe.maxCookingTimeMinutes}分の範囲で入力してください。';
    }
    return null;
  }

  /// 材料行の入力整合性を検証する（分量のみ入力で材料名が空の行を検出）。
  static String? validateIngredientRowCompleteness({
    required bool hasUnnamedIngredient,
  }) {
    if (hasUnnamedIngredient) {
      return '分量を入力した材料には材料名も入力してください。';
    }
    return null;
  }

  /// 調理手順行の入力整合性を検証する（コツメモのみ入力で手順本文が空の行を検出）。
  static String? validateStepRowCompleteness({
    required bool hasEmptyStepInstruction,
  }) {
    if (hasEmptyStepInstruction) {
      return 'コツメモを入力した手順には手順テキストも入力してください。';
    }
    return null;
  }

  /// Web 引用元 URL のバリデーション。空欄は許容する。
  static String? validateWebUrl(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      return null;
    }
    final uri = Uri.tryParse(trimmed);
    final isWebUrl =
        uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
    if (!isWebUrl || trimmed.length > Recipe.maxUrlLength) {
      return '有効なURL（http:// または https://）を入力してください。';
    }
    return null;
  }

  /// Firestore 保存前のレシピ全体を検証し、エラーメッセージ（正常時は `null`）を返す。
  static String? validateForSave(Recipe recipe) {
    final titleError = validateTitle(recipe.title);
    if (titleError != null) {
      return titleError;
    }

    final servingsError = validateServings(recipe.servings);
    if (servingsError != null) {
      return servingsError;
    }

    final cookingTimeError = validateCookingTime(recipe.cookingTimeMinutes);
    if (cookingTimeError != null) {
      return cookingTimeError;
    }

    if (recipe.sourceType == RecipeSourceType.web) {
      final urlError = validateWebUrl(recipe.sourceUrl);
      if (urlError != null) {
        return urlError;
      }
    }

    final bookTitle = recipe.sourceBookTitle?.trim();
    if (bookTitle != null && bookTitle.length > Recipe.maxBookTitleLength) {
      return '書籍名は${Recipe.maxBookTitleLength}文字以内で入力してください。';
    }

    final bookPage = recipe.sourceBookPage?.trim();
    if (bookPage != null && bookPage.length > Recipe.maxBookPageLength) {
      return 'ページ番号は${Recipe.maxBookPageLength}文字以内で入力してください。';
    }

    final notes = recipe.notes?.trim();
    if (notes != null && notes.length > Recipe.maxNotesLength) {
      return '備考は${Recipe.maxNotesLength}文字以内で入力してください。';
    }

    final tasteMemo = recipe.tasteMemo?.trim();
    if (tasteMemo != null && tasteMemo.length > Recipe.maxTasteMemoLength) {
      return '味のメモ・感想は${Recipe.maxTasteMemoLength}文字以内で入力してください。';
    }

    if (recipe.folderIds.length > Recipe.maxFolderIds) {
      return 'フォルダは${Recipe.maxFolderIds}件以内で指定してください。';
    }

    final rating = recipe.rating;
    if (rating != null && (!rating.isFinite || rating < 0 || rating > 5)) {
      return '評価は0〜5の範囲で入力してください。';
    }

    if (recipe.ingredients.length > Recipe.maxIngredients) {
      return '材料は${Recipe.maxIngredients}件以内で登録してください。';
    }
    for (final ingredient in recipe.ingredients) {
      if (ingredient.name.trim().length > Recipe.maxIngredientNameLength) {
        return '材料名は${Recipe.maxIngredientNameLength}文字以内で入力してください。';
      }
      if (ingredient.amount.trim().length > Recipe.maxIngredientAmountLength) {
        return '分量は${Recipe.maxIngredientAmountLength}文字以内で入力してください。';
      }
    }

    if (recipe.steps.length > Recipe.maxSteps) {
      return '調理手順は${Recipe.maxSteps}件以内で登録してください。';
    }
    for (final step in recipe.steps) {
      if (step.instruction.trim().length > Recipe.maxStepInstructionLength) {
        return '手順は${Recipe.maxStepInstructionLength}文字以内で入力してください。';
      }
      final stepNote = step.note?.trim();
      if (stepNote != null && stepNote.length > Recipe.maxStepNoteLength) {
        return '手順のコツ・補足メモは${Recipe.maxStepNoteLength}文字以内で入力してください。';
      }
    }

    return null;
  }
}
