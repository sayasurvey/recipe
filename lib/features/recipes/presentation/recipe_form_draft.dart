import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe_validator.dart';
import 'package:recipe_pocket/features/recipes/presentation/widgets/recipe_form_widgets.dart';

/// フォーム検証失敗時に返すエラー情報。
class RecipeFormValidationError {
  const RecipeFormValidationError({
    required this.message,
    this.errorIngredientKeyId,
    this.errorIngredientIndex,
    this.errorStepKeyId,
    this.errorStepIndex,
  });

  final String message;
  final String? errorIngredientKeyId;
  final int? errorIngredientIndex;
  final String? errorStepKeyId;
  final int? errorStepIndex;
}

/// レシピ登録・編集フォームの入力状態、材料・手順リスト操作、
/// ダーティ検知、モデル変換を一元管理するクラス。
///
/// UI 側の `setState` を減らし、セクション単位の再ビルドを可能にする。
class RecipeFormDraft {
  RecipeFormDraft({
    this.initialRecipe,
    this.isPrefill = false,
    RecipeSourceType initialSourceType = RecipeSourceType.manual,
  }) {
    final initial = initialRecipe;

    titleController = TextEditingController(text: initial?.title ?? '');
    servingsController = TextEditingController(
      text: initial == null
          ? '2'
          : (initial.servings == initial.servings.roundToDouble()
                ? initial.servings.toInt().toString()
                : initial.servings.toString()),
    );
    cookingTimeController = TextEditingController(
      text: initial?.cookingTimeMinutes?.toString() ?? '',
    );
    sourceUrlController = TextEditingController(
      text: initial?.sourceUrl ?? '',
    );
    sourceBookTitleController = TextEditingController(
      text: initial?.sourceBookTitle ?? '',
    );
    sourceBookPageController = TextEditingController(
      text: initial?.sourceBookPage ?? '',
    );
    notesController = TextEditingController(text: initial?.notes ?? '');
    tasteMemoController = TextEditingController(
      text: initial?.tasteMemo ?? '',
    );

    sourceTypeNotifier = ValueNotifier<RecipeSourceType>(
      initial?.sourceType ?? initialSourceType,
    );
    isFavoriteNotifier = ValueNotifier<bool>(initial?.isFavorite ?? false);
    ratingNotifier = ValueNotifier<double?>(initial?.rating);
    folderIdsNotifier = ValueNotifier<List<String>>(
      List<String>.unmodifiable(initial?.folderIds ?? const []),
    );

    final initialIngredients = <IngredientFormItem>[];
    if (initial != null && initial.ingredients.isNotEmpty) {
      // 既存の `ing_<N>` の最大番号を把握し、新規追加時のID衝突を防ぐ
      for (final ingredient in initial.ingredients) {
        final match = RegExp(r'^ing_(\d+)$').firstMatch(ingredient.id);
        if (match != null) {
          final parsed = int.tryParse(match.group(1)!);
          if (parsed != null && parsed > _ingredientIdSequence) {
            _ingredientIdSequence = parsed;
          }
        }
        _existingIngredientIds.add(ingredient.id);
        _localKeySequence++;
        final item = IngredientFormItem.fromIngredient(
          ingredient,
          keyId: 'ing_key_$_localKeySequence',
        );
        _attachIngredientListeners(item);
        initialIngredients.add(item);
      }
    } else {
      _localKeySequence++;
      final item = IngredientFormItem(
        keyId: 'ing_key_$_localKeySequence',
        id: _nextIngredientId(),
      );
      _attachIngredientListeners(item);
      initialIngredients.add(item);
    }
    ingredientsNotifier = ValueNotifier<List<IngredientFormItem>>(
      initialIngredients,
    );

    final initialSteps = <StepFormItem>[];
    if (initial != null && initial.steps.isNotEmpty) {
      for (final step in initial.steps) {
        _localKeySequence++;
        final item = StepFormItem.fromStep(
          step,
          keyId: 'step_key_$_localKeySequence',
        );
        _attachStepListeners(item);
        initialSteps.add(item);
      }
    } else {
      _localKeySequence++;
      final item = StepFormItem(keyId: 'step_key_$_localKeySequence');
      _attachStepListeners(item);
      initialSteps.add(item);
    }
    stepsNotifier = ValueNotifier<List<StepFormItem>>(initialSteps);

    // 初期値設定後に変更監視リスナーを登録し、初期状態は未変更のままにする
    for (final controller in _staticControllers) {
      _registerDirtyListener(controller);
    }
  }

  final Recipe? initialRecipe;
  final bool isPrefill;

  late final TextEditingController titleController;
  late final TextEditingController servingsController;
  late final TextEditingController cookingTimeController;
  late final TextEditingController sourceUrlController;
  late final TextEditingController sourceBookTitleController;
  late final TextEditingController sourceBookPageController;
  late final TextEditingController notesController;
  late final TextEditingController tasteMemoController;

  late final ValueNotifier<RecipeSourceType> sourceTypeNotifier;
  late final ValueNotifier<bool> isFavoriteNotifier;
  late final ValueNotifier<double?> ratingNotifier;
  late final ValueNotifier<List<String>> folderIdsNotifier;
  late final ValueNotifier<List<IngredientFormItem>> ingredientsNotifier;
  late final ValueNotifier<List<StepFormItem>> stepsNotifier;

  final ValueNotifier<bool> isDirtyNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<String?> errorIngredientKeyNotifier =
      ValueNotifier<String?>(null);
  final ValueNotifier<String?> errorStepKeyNotifier =
      ValueNotifier<String?>(null);

  final Set<String> _existingIngredientIds = {};
  final Set<TextEditingController> _dirtyObservedControllers = {};
  int _localKeySequence = 0;
  int _ingredientIdSequence = 0;

  List<TextEditingController> get _staticControllers => [
    titleController,
    servingsController,
    cookingTimeController,
    sourceUrlController,
    sourceBookTitleController,
    sourceBookPageController,
    notesController,
    tasteMemoController,
  ];

  void _registerDirtyListener(TextEditingController controller) {
    if (isDirtyNotifier.value) {
      return;
    }
    if (_dirtyObservedControllers.add(controller)) {
      controller.addListener(markDirty);
    }
  }

  void _unregisterDirtyListener(TextEditingController controller) {
    if (_dirtyObservedControllers.remove(controller)) {
      controller.removeListener(markDirty);
    }
  }

  void _detachAllDirtyListeners() {
    for (final controller in _dirtyObservedControllers) {
      controller.removeListener(markDirty);
    }
    _dirtyObservedControllers.clear();
  }

  /// 未保存変更フラグを立て、以後の不要な入力リスナーを解除する。
  void markDirty() {
    if (!isDirtyNotifier.value) {
      isDirtyNotifier.value = true;
      _detachAllDirtyListeners();
    }
  }

  void clearDirty() {
    isDirtyNotifier.value = false;
  }

  /// フォルダの選択状態をトグルする。
  void toggleFolder(String folderId) {
    final next = List<String>.from(folderIdsNotifier.value);
    if (!next.remove(folderId)) {
      if (next.length >= Recipe.maxFolderIds) {
        return;
      }
      next.add(folderId);
    }
    folderIdsNotifier.value = List<String>.unmodifiable(next);
    markDirty();
  }

  /// フォルダIDを選択状態に追加する（フォーム内で新規フォルダを作成した直後など）。
  void addFolderId(String folderId) {
    final current = folderIdsNotifier.value;
    if (current.contains(folderId) || current.length >= Recipe.maxFolderIds) {
      return;
    }
    folderIdsNotifier.value = List<String>.unmodifiable([...current, folderId]);
    markDirty();
  }

  /// 初期状態から所属フォルダ一覧が変更されているか判定する。
  bool get hasFolderIdsChanged {
    final initialSet = (initialRecipe?.folderIds ?? const <String>[]).toSet();
    final currentSet = folderIdsNotifier.value.toSet();
    return initialSet.length != currentSet.length ||
        !initialSet.containsAll(currentSet);
  }

  void _attachIngredientListeners(IngredientFormItem item) {
    _registerDirtyListener(item.nameController);
    _registerDirtyListener(item.amountController);
  }

  void _attachStepListeners(StepFormItem item) {
    _registerDirtyListener(item.instructionController);
    _registerDirtyListener(item.noteController);
  }

  String _nextIngredientId() {
    do {
      _ingredientIdSequence++;
    } while (_existingIngredientIds.contains('ing_$_ingredientIdSequence'));
    final id = 'ing_$_ingredientIdSequence';
    _existingIngredientIds.add(id);
    return id;
  }

  void addIngredient() {
    _localKeySequence++;
    final item = IngredientFormItem(
      keyId: 'ing_key_$_localKeySequence',
      id: _nextIngredientId(),
    );
    _attachIngredientListeners(item);
    ingredientsNotifier.value = [...ingredientsNotifier.value, item];
    markDirty();
  }

  void removeIngredient(int index) {
    final next = [...ingredientsNotifier.value];
    final removed = next.removeAt(index);
    if (errorIngredientKeyNotifier.value == removed.keyId) {
      errorIngredientKeyNotifier.value = null;
    }
    _existingIngredientIds.remove(removed.id);
    _unregisterDirtyListener(removed.nameController);
    _unregisterDirtyListener(removed.amountController);
    removed.dispose();
    ingredientsNotifier.value = next;
    markDirty();
  }

  void reorderIngredient(int oldIndex, int newIndex) {
    final next = [...ingredientsNotifier.value];
    final item = next.removeAt(oldIndex);
    next.insert(newIndex, item);
    ingredientsNotifier.value = next;
    markDirty();
  }

  void addStep() {
    _localKeySequence++;
    final item = StepFormItem(keyId: 'step_key_$_localKeySequence');
    _attachStepListeners(item);
    stepsNotifier.value = [...stepsNotifier.value, item];
    markDirty();
  }

  void removeStep(int index) {
    final next = [...stepsNotifier.value];
    final removed = next.removeAt(index);
    if (errorStepKeyNotifier.value == removed.keyId) {
      errorStepKeyNotifier.value = null;
    }
    _unregisterDirtyListener(removed.instructionController);
    _unregisterDirtyListener(removed.noteController);
    removed.dispose();
    stepsNotifier.value = next;
    markDirty();
  }

  void reorderStep(int oldIndex, int newIndex) {
    final next = [...stepsNotifier.value];
    final item = next.removeAt(oldIndex);
    next.insert(newIndex, item);
    stepsNotifier.value = next;
    markDirty();
  }

  void clearRowErrors() {
    errorIngredientKeyNotifier.value = null;
    errorStepKeyNotifier.value = null;
  }

  /// 材料行の整合性を検証し、非空行を抽出する。
  ({List<IngredientFormItem>? items, RecipeFormValidationError? error})
  _validateAndCollectIngredients() {
    final allItems = ingredientsNotifier.value;
    for (var i = 0; i < allItems.length; i++) {
      final item = allItems[i];
      if (item.isCompletelyEmpty) {
        continue;
      }
      if (item.nameController.text.trim().isEmpty) {
        final baseMessage = RecipeValidator.validateIngredientRowCompleteness(
          hasUnnamedIngredient: true,
        )!;
        errorIngredientKeyNotifier.value = item.keyId;
        return (
          items: null,
          error: RecipeFormValidationError(
            message: '${i + 1}番目の材料：$baseMessage',
            errorIngredientKeyId: item.keyId,
            errorIngredientIndex: i,
          ),
        );
      }
    }
    return (
      items: allItems
          .where((item) => !item.isCompletelyEmpty)
          .toList(growable: false),
      error: null,
    );
  }

  /// 調理手順行の整合性を検証し、非空行を抽出する。
  ({List<StepFormItem>? items, RecipeFormValidationError? error})
  _validateAndCollectSteps() {
    final allItems = stepsNotifier.value;
    for (var i = 0; i < allItems.length; i++) {
      final item = allItems[i];
      if (item.isCompletelyEmpty) {
        continue;
      }
      if (item.instructionController.text.trim().isEmpty) {
        final baseMessage = RecipeValidator.validateStepRowCompleteness(
          hasEmptyStepInstruction: true,
        )!;
        errorStepKeyNotifier.value = item.keyId;
        return (
          items: null,
          error: RecipeFormValidationError(
            message: '${i + 1}番目の手順：$baseMessage',
            errorStepKeyId: item.keyId,
            errorStepIndex: i,
          ),
        );
      }
    }
    return (
      items: allItems
          .where((item) => !item.isCompletelyEmpty)
          .toList(growable: false),
      error: null,
    );
  }

  /// 基準人数テキストを検証して数値へ変換する。
  ({double? value, RecipeFormValidationError? error}) _parseServings() {
    final servingsError = RecipeValidator.validateServingsText(
      servingsController.text,
    );
    final servings = double.tryParse(servingsController.text.trim());
    if (servingsError != null || servings == null) {
      return (
        value: null,
        error: RecipeFormValidationError(
          message: servingsError ?? '基準人数を正しく入力してください。',
        ),
      );
    }
    return (value: servings, error: null);
  }

  /// 調理時間テキストを検証して数値（空欄時は `null`）へ変換する。
  ({int? value, RecipeFormValidationError? error}) _parseCookingTimeMinutes() {
    final cookingTimeError = RecipeValidator.validateCookingTimeText(
      cookingTimeController.text,
    );
    final cookingTimeText = cookingTimeController.text.trim();
    final cookingTimeMinutes = cookingTimeText.isEmpty
        ? null
        : int.tryParse(cookingTimeText);
    if (cookingTimeError != null ||
        (cookingTimeText.isNotEmpty && cookingTimeMinutes == null)) {
      return (
        value: null,
        error: RecipeFormValidationError(
          message: cookingTimeError ?? '調理時間を正しく入力してください。',
        ),
      );
    }
    return (value: cookingTimeMinutes, error: null);
  }

  /// フォーム内容から [Recipe] を構築する。
  ///
  /// 整合性エラーがある場合は [RecipeFormValidationError] を返す。
  ({Recipe? recipe, RecipeFormValidationError? error}) buildRecipe() {
    clearRowErrors();

    final ingredientsResult = _validateAndCollectIngredients();
    if (ingredientsResult.error != null || ingredientsResult.items == null) {
      return (recipe: null, error: ingredientsResult.error);
    }

    final stepsResult = _validateAndCollectSteps();
    if (stepsResult.error != null || stepsResult.items == null) {
      return (recipe: null, error: stepsResult.error);
    }

    final servingsResult = _parseServings();
    if (servingsResult.error != null || servingsResult.value == null) {
      return (recipe: null, error: servingsResult.error);
    }

    final cookingTimeResult = _parseCookingTimeMinutes();
    if (cookingTimeResult.error != null) {
      return (recipe: null, error: cookingTimeResult.error);
    }

    final nonEmptyIngredients = ingredientsResult.items!;
    final nonEmptySteps = stepsResult.items!;
    final sourceType = sourceTypeNotifier.value;
    final existing = initialRecipe;

    return (
      recipe: Recipe(
        id: isPrefill ? '' : (existing?.id ?? ''),
        title: titleController.text.trim(),
        imageUrl: existing?.imageUrl,
        imageStoragePath: existing?.imageStoragePath,
        imageSource: existing?.imageSource ?? RecipeImageSource.none,
        imagePrompt: existing?.imagePrompt,
        sourceType: sourceType,
        sourceUrl: sourceType == RecipeSourceType.web
            ? sourceUrlController.text.trim()
            : null,
        sourceBookTitle: sourceType == RecipeSourceType.book
            ? sourceBookTitleController.text.trim()
            : null,
        sourceBookPage: sourceType == RecipeSourceType.book
            ? sourceBookPageController.text.trim()
            : null,
        servings: servingsResult.value!,
        cookingTimeMinutes: cookingTimeResult.value,
        ingredients: nonEmptyIngredients
            .map((item) => item.toIngredient())
            .toList(growable: false),
        steps: [
          for (var i = 0; i < nonEmptySteps.length; i++)
            nonEmptySteps[i].toStep(i + 1),
        ],
        notes: notesController.text.trim(),
        rating: ratingNotifier.value,
        tasteMemo: tasteMemoController.text.trim(),
        cookedCount: existing?.cookedCount ?? 0,
        lastCookedAt: existing?.lastCookedAt,
        isFavorite: isFavoriteNotifier.value,
        folderIds: folderIdsNotifier.value,
        createdAt: existing?.createdAt,
        updatedAt: existing?.updatedAt,
      ),
      error: null,
    );
  }

  void dispose() {
    _detachAllDirtyListeners();
    for (final controller in _staticControllers) {
      controller.dispose();
    }
    sourceTypeNotifier.dispose();
    isFavoriteNotifier.dispose();
    ratingNotifier.dispose();
    folderIdsNotifier.dispose();
    isDirtyNotifier.dispose();
    errorIngredientKeyNotifier.dispose();
    errorStepKeyNotifier.dispose();
    for (final item in ingredientsNotifier.value) {
      item.dispose();
    }
    for (final item in stepsNotifier.value) {
      item.dispose();
    }
    ingredientsNotifier.dispose();
    stepsNotifier.dispose();
  }
}
