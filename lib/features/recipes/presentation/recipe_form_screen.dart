import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe_validator.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';
import 'package:recipe_pocket/features/recipes/presentation/widgets/recipe_form_widgets.dart';

/// レシピの新規登録・編集画面。
///
/// [initialRecipe] が `null` の場合は新規作成モードとして動作する。
class RecipeFormScreen extends ConsumerStatefulWidget {
  const RecipeFormScreen({
    super.key,
    this.initialRecipe,
    this.initialSourceType = RecipeSourceType.manual,
  });

  final Recipe? initialRecipe;
  final RecipeSourceType initialSourceType;

  bool get isEditing => initialRecipe != null;

  @override
  ConsumerState<RecipeFormScreen> createState() => _RecipeFormScreenState();
}

class _RecipeFormScreenState extends ConsumerState<RecipeFormScreen> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _titleController;
  late final TextEditingController _servingsController;
  late final TextEditingController _cookingTimeController;
  late final TextEditingController _sourceUrlController;
  late final TextEditingController _sourceBookTitleController;
  late final TextEditingController _sourceBookPageController;
  late final TextEditingController _notesController;
  late final TextEditingController _tasteMemoController;

  late RecipeSourceType _sourceType;
  late bool _isFavorite;
  double? _rating;

  final List<IngredientFormItem> _ingredients = [];
  final List<StepFormItem> _steps = [];

  /// `ReorderableListView` の `ValueKey` 用に単調増加するローカルシーケンス。
  int _localKeySequence = 0;

  /// 新規追加する材料の Firestore 用 `id` が既存IDと衝突しないように管理するシーケンス。
  int _ingredientIdSequence = 0;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialRecipe;

    _titleController = TextEditingController(text: initial?.title ?? '');
    _servingsController = TextEditingController(
      text: initial == null
          ? '2'
          : (initial.servings == initial.servings.roundToDouble()
                ? initial.servings.toInt().toString()
                : initial.servings.toString()),
    );
    _cookingTimeController = TextEditingController(
      text: initial?.cookingTimeMinutes?.toString() ?? '',
    );
    _sourceUrlController = TextEditingController(
      text: initial?.sourceUrl ?? '',
    );
    _sourceBookTitleController = TextEditingController(
      text: initial?.sourceBookTitle ?? '',
    );
    _sourceBookPageController = TextEditingController(
      text: initial?.sourceBookPage ?? '',
    );
    _notesController = TextEditingController(text: initial?.notes ?? '');
    _tasteMemoController = TextEditingController(
      text: initial?.tasteMemo ?? '',
    );

    _sourceType = initial?.sourceType ?? widget.initialSourceType;
    _isFavorite = initial?.isFavorite ?? false;
    _rating = initial?.rating;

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
        _localKeySequence++;
        _ingredients.add(
          IngredientFormItem.fromIngredient(
            ingredient,
            keyId: 'ing_key_$_localKeySequence',
          ),
        );
      }
    } else {
      _addIngredient();
    }

    if (initial != null && initial.steps.isNotEmpty) {
      for (final step in initial.steps) {
        _localKeySequence++;
        _steps.add(
          StepFormItem.fromStep(step, keyId: 'step_key_$_localKeySequence'),
        );
      }
    } else {
      _addStep();
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _servingsController.dispose();
    _cookingTimeController.dispose();
    _sourceUrlController.dispose();
    _sourceBookTitleController.dispose();
    _sourceBookPageController.dispose();
    _notesController.dispose();
    _tasteMemoController.dispose();
    for (final item in _ingredients) {
      item.dispose();
    }
    for (final item in _steps) {
      item.dispose();
    }
    super.dispose();
  }

  String _nextIngredientId() {
    final existingIds = _ingredients.map((item) => item.id).toSet();
    do {
      _ingredientIdSequence++;
    } while (existingIds.contains('ing_$_ingredientIdSequence'));
    return 'ing_$_ingredientIdSequence';
  }

  void _addIngredient() {
    _localKeySequence++;
    final keyId = 'ing_key_$_localKeySequence';
    final ingredientId = _nextIngredientId();
    setState(() {
      _ingredients.add(IngredientFormItem(keyId: keyId, id: ingredientId));
    });
  }

  void _removeIngredient(int index) {
    setState(() {
      final removed = _ingredients.removeAt(index);
      removed.dispose();
    });
  }

  void _reorderIngredient(int oldIndex, int newIndex) {
    setState(() {
      final item = _ingredients.removeAt(oldIndex);
      _ingredients.insert(newIndex, item);
    });
  }

  void _addStep() {
    _localKeySequence++;
    setState(() {
      _steps.add(StepFormItem(keyId: 'step_key_$_localKeySequence'));
    });
  }

  void _removeStep(int index) {
    setState(() {
      final removed = _steps.removeAt(index);
      removed.dispose();
    });
  }

  void _reorderStep(int oldIndex, int newIndex) {
    setState(() {
      final item = _steps.removeAt(oldIndex);
      _steps.insert(newIndex, item);
    });
  }

  Future<void> _submit() async {
    final isSubmitting = ref.read(recipeControllerProvider).isLoading;
    if (isSubmitting) {
      return;
    }

    FocusScope.of(context).unfocus();

    if (!_formKey.currentState!.validate()) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('入力内容を確認してください。'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      return;
    }

    // 完全に空の行は自動除外し、途中まで入力されていて名前が空の材料がないか確認する
    final nonEmptyIngredients = _ingredients
        .where((item) => !item.isCompletelyEmpty)
        .toList(growable: false);
    final hasUnnamedIngredient = nonEmptyIngredients.any(
      (item) => item.nameController.text.trim().isEmpty,
    );
    if (hasUnnamedIngredient) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('分量を入力した材料には材料名も入力してください。'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      return;
    }

    final nonEmptySteps = _steps
        .where((item) => !item.isCompletelyEmpty)
        .toList(growable: false);
    final hasEmptyStepInstruction = nonEmptySteps.any(
      (item) => item.instructionController.text.trim().isEmpty,
    );
    if (hasEmptyStepInstruction) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('コツメモを入力した手順には手順テキストも入力してください。'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      return;
    }

    final servings = double.parse(_servingsController.text.trim());
    final cookingTimeText = _cookingTimeController.text.trim();
    final cookingTimeMinutes = cookingTimeText.isEmpty
        ? null
        : int.parse(cookingTimeText);

    final ingredients = nonEmptyIngredients
        .map((item) => item.toIngredient())
        .toList(growable: false);
    final steps = [
      for (var i = 0; i < nonEmptySteps.length; i++)
        nonEmptySteps[i].toStep(i + 1),
    ];

    final existing = widget.initialRecipe;
    final recipe = Recipe(
      id: existing?.id ?? '',
      title: _titleController.text.trim(),
      imageUrl: existing?.imageUrl,
      imageStoragePath: existing?.imageStoragePath,
      imageSource: existing?.imageSource ?? RecipeImageSource.none,
      imagePrompt: existing?.imagePrompt,
      sourceType: _sourceType,
      sourceUrl: _sourceType == RecipeSourceType.web
          ? _sourceUrlController.text.trim()
          : null,
      sourceBookTitle: _sourceType == RecipeSourceType.book
          ? _sourceBookTitleController.text.trim()
          : null,
      sourceBookPage: _sourceType == RecipeSourceType.book
          ? _sourceBookPageController.text.trim()
          : null,
      servings: servings,
      cookingTimeMinutes: cookingTimeMinutes,
      ingredients: ingredients,
      steps: steps,
      notes: _notesController.text.trim(),
      rating: _rating,
      tasteMemo: _tasteMemoController.text.trim(),
      cookedCount: existing?.cookedCount ?? 0,
      lastCookedAt: existing?.lastCookedAt,
      isFavorite: _isFavorite,
      folderIds: existing?.folderIds ?? const [],
      createdAt: existing?.createdAt,
      updatedAt: existing?.updatedAt,
    );

    final controller = ref.read(recipeControllerProvider.notifier);

    if (widget.isEditing) {
      final success = await controller.updateRecipe(recipe);
      if (!mounted || !success) {
        return;
      }
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('レシピを更新しました。'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      context.pop();
    } else {
      final createdId = await controller.createRecipe(recipe);
      if (!mounted || createdId == null) {
        return;
      }
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('レシピを登録しました。'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      context.pushReplacement(AppRoutes.recipeDetailPath(createdId));
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listenRecipeError(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isEditing ? 'レシピを編集' : 'レシピを登録'),
        actions: [
          // 送信状態の変化でフォーム全体が再ビルドされないよう Consumer を分離する
          Consumer(
            builder: (context, ref, _) {
              final isSubmitting = ref.watch(
                recipeControllerProvider.select((state) => state.isLoading),
              );
              return IconButton(
                tooltip: _isFavorite ? 'お気に入り解除' : 'お気に入りに追加',
                onPressed: isSubmitting
                    ? null
                    : () => setState(() => _isFavorite = !_isFavorite),
                icon: Icon(
                  _isFavorite
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  color: _isFavorite
                      ? Theme.of(context).colorScheme.primary
                      : null,
                ),
              );
            },
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Consumer(
              builder: (context, ref, _) {
                final isSubmitting = ref.watch(
                  recipeControllerProvider.select((state) => state.isLoading),
                );
                return TextButton(
                  onPressed: isSubmitting ? null : _submit,
                  child: isSubmitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('保存'),
                );
              },
            ),
          ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              sliver: SliverList.list(
                children: [
                  _buildBasicInfoSection(context),
                  const SizedBox(height: 16),
                  _buildSourceSection(context),
                ],
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverToBoxAdapter(
                child: RecipeFormSectionHeader(
                  title: '材料',
                  icon: Icons.shopping_basket_outlined,
                  trailing: TextButton.icon(
                    onPressed: _ingredients.length >= Recipe.maxIngredients
                        ? null
                        : _addIngredient,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('行を追加'),
                  ),
                ),
              ),
            ),
            if (_ingredients.isEmpty)
              const SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                sliver: SliverToBoxAdapter(
                  child: Text('材料が未登録です。「行を追加」から入力できます。'),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverReorderableList(
                  itemCount: _ingredients.length,
                  onReorderItem: _reorderIngredient,
                  itemBuilder: (context, index) {
                    final item = _ingredients[index];
                    return Padding(
                      key: ValueKey(item.keyId),
                      padding: const EdgeInsets.only(bottom: 12),
                      child: IngredientRowEditor(
                        index: index,
                        item: item,
                        onRemove: () => _removeIngredient(index),
                      ),
                    );
                  },
                ),
              ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverToBoxAdapter(
                child: RecipeFormSectionHeader(
                  title: '調理手順',
                  icon: Icons.format_list_numbered_rounded,
                  trailing: TextButton.icon(
                    onPressed: _steps.length >= Recipe.maxSteps
                        ? null
                        : _addStep,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('手順を追加'),
                  ),
                ),
              ),
            ),
            if (_steps.isEmpty)
              const SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                sliver: SliverToBoxAdapter(
                  child: Text('手順が未登録です。「手順を追加」から入力できます。'),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverReorderableList(
                  itemCount: _steps.length,
                  onReorderItem: _reorderStep,
                  itemBuilder: (context, index) {
                    final item = _steps[index];
                    return Padding(
                      key: ValueKey(item.keyId),
                      padding: const EdgeInsets.only(bottom: 12),
                      child: StepRowEditor(
                        index: index,
                        item: item,
                        onRemove: () => _removeStep(index),
                      ),
                    );
                  },
                ),
              ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
              sliver: SliverList.list(
                children: [
                  _buildMemoAndRatingSection(context),
                  const SizedBox(height: 24),
                  Consumer(
                    builder: (context, ref, _) {
                      final isSubmitting = ref.watch(
                        recipeControllerProvider.select(
                          (state) => state.isLoading,
                        ),
                      );
                      return FilledButton.icon(
                        onPressed: isSubmitting ? null : _submit,
                        icon: isSubmitting
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.check_rounded),
                        label: Text(widget.isEditing ? '変更を保存' : 'レシピを登録'),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBasicInfoSection(BuildContext context) {
    return RecipeFormSectionCard(
      title: '基本情報',
      icon: Icons.restaurant_menu_rounded,
      child: Column(
        children: [
          TextFormField(
            controller: _titleController,
            textInputAction: TextInputAction.next,
            maxLength: Recipe.maxTitleLength,
            decoration: const InputDecoration(
              labelText: 'レシピ名 *',
              hintText: '例: 鶏むね肉のしっとりネギ塩だれ',
              border: OutlineInputBorder(),
            ),
            validator: RecipeValidator.validateTitle,
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextFormField(
                  controller: _servingsController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(
                      RegExp(r'^\d*\.?\d{0,2}'),
                    ),
                  ],
                  decoration: const InputDecoration(
                    labelText: '基準人数 *',
                    suffixText: '人前',
                    border: OutlineInputBorder(),
                  ),
                  validator: RecipeValidator.validateServingsText,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  controller: _cookingTimeController,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                    labelText: '調理時間',
                    hintText: '例: 15',
                    suffixText: '分',
                    border: OutlineInputBorder(),
                  ),
                  validator: RecipeValidator.validateCookingTimeText,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSourceSection(BuildContext context) {
    return RecipeFormSectionCard(
      title: '引用元情報',
      icon: Icons.menu_book_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SegmentedButton<RecipeSourceType>(
            segments: [
              for (final type in RecipeSourceType.values)
                ButtonSegment<RecipeSourceType>(
                  value: type,
                  label: Text(type.label),
                ),
            ],
            selected: {_sourceType},
            onSelectionChanged: (selection) {
              setState(() => _sourceType = selection.first);
            },
          ),
          if (_sourceType == RecipeSourceType.web) ...[
            const SizedBox(height: 12),
            TextFormField(
              controller: _sourceUrlController,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'レシピURL',
                hintText: 'https://example.com/recipe/...',
                border: OutlineInputBorder(),
              ),
              validator: RecipeValidator.validateWebUrl,
            ),
          ] else if (_sourceType == RecipeSourceType.book) ...[
            const SizedBox(height: 12),
            TextFormField(
              controller: _sourceBookTitleController,
              maxLength: Recipe.maxBookTitleLength,
              decoration: const InputDecoration(
                labelText: '書籍名',
                hintText: '例: 毎日の定番ごはん',
                border: OutlineInputBorder(),
                counterText: '',
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _sourceBookPageController,
              maxLength: Recipe.maxBookPageLength,
              decoration: const InputDecoration(
                labelText: 'ページ番号',
                hintText: '例: p.42',
                border: OutlineInputBorder(),
                counterText: '',
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMemoAndRatingSection(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return RecipeFormSectionCard(
      title: '評価・メモ',
      icon: Icons.star_outline_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('評価（任意）', style: theme.textTheme.labelLarge),
          const SizedBox(height: 4),
          Row(
            children: [
              for (var star = 1; star <= 5; star++)
                IconButton(
                  tooltip: '星$star',
                  onPressed: () {
                    setState(() {
                      _rating = _rating == star.toDouble()
                          ? null
                          : star.toDouble();
                    });
                  },
                  icon: Icon(
                    (_rating ?? 0) >= star
                        ? Icons.star_rounded
                        : Icons.star_border_rounded,
                    color: (_rating ?? 0) >= star
                        ? Colors.amber.shade700
                        : colorScheme.outline,
                  ),
                ),
              const SizedBox(width: 4),
              Text(
                _rating == null
                    ? '未評価'
                    : '${_rating!.toStringAsFixed(1)} / 5.0',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _tasteMemoController,
            maxLines: 3,
            maxLength: Recipe.maxTasteMemoLength,
            decoration: const InputDecoration(
              labelText: '味のメモ・感想',
              hintText: '例: 少し甘めだったので次は砂糖を控えめにする',
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
              counterText: '',
            ),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _notesController,
            maxLines: 3,
            maxLength: Recipe.maxNotesLength,
            decoration: const InputDecoration(
              labelText: '備考（アレンジ・日持ちなど）',
              hintText: '例: お弁当用ならニンニク抜きにする',
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
              counterText: '',
            ),
          ),
        ],
      ),
    );
  }
}
