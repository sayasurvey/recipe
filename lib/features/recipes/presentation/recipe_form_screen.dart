import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/features/folders/domain/folder_style.dart';
import 'package:recipe_pocket/features/folders/presentation/folder_providers.dart';
import 'package:recipe_pocket/features/folders/presentation/widgets/folder_form_sheet.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_form_draft.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';
import 'package:recipe_pocket/features/recipes/presentation/widgets/recipe_form_sections.dart';
import 'package:recipe_pocket/features/recipes/presentation/widgets/recipe_form_widgets.dart';

/// レシピの新規登録・編集画面。
///
/// [initialRecipe] が `null` の場合は新規作成モードとして動作する。
/// [prefillRecipe] が指定された場合は、その内容を初期値として新規作成モードで開く
/// （レシピ本AI抽出結果の確認・微調整など）。
class RecipeFormScreen extends ConsumerStatefulWidget {
  const RecipeFormScreen({
    super.key,
    this.initialRecipe,
    this.prefillRecipe,
    this.initialSourceType = RecipeSourceType.manual,
  });

  final Recipe? initialRecipe;
  final Recipe? prefillRecipe;
  final RecipeSourceType initialSourceType;

  bool get isEditing => initialRecipe != null;

  @override
  ConsumerState<RecipeFormScreen> createState() => _RecipeFormScreenState();
}

class _RecipeFormScreenState extends ConsumerState<RecipeFormScreen> {
  static const double _estimatedBasicAndSourceHeight = 420;
  static const double _estimatedIngredientRowHeight = 84;
  static const double _estimatedSectionHeaderHeight = 64;
  static const double _estimatedStepRowHeight = 196;

  final _formKey = GlobalKey<FormState>();
  final _scrollController = ScrollController();
  late final RecipeFormDraft _draft;
  final Set<String> _justCreatedFolderIds = <String>{};
  bool _allowPopWithoutConfirm = false;

  @override
  void initState() {
    super.initState();
    _draft = RecipeFormDraft(
      initialRecipe: widget.initialRecipe ?? widget.prefillRecipe,
      initialSourceType: widget.initialSourceType,
      isPrefill: widget.initialRecipe == null && widget.prefillRecipe != null,
    );
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _draft.dispose();
    super.dispose();
  }

  void _scrollToErrorRow(RecipeFormValidationError error) {
    if (!_scrollController.hasClients) {
      return;
    }
    double? targetOffset;
    if (error.errorIngredientIndex != null) {
      targetOffset =
          _estimatedBasicAndSourceHeight +
          _estimatedSectionHeaderHeight +
          error.errorIngredientIndex! * _estimatedIngredientRowHeight;
    } else if (error.errorStepIndex != null) {
      final ingredientCount = _draft.ingredientsNotifier.value.length;
      targetOffset =
          _estimatedBasicAndSourceHeight +
          _estimatedSectionHeaderHeight +
          ingredientCount * _estimatedIngredientRowHeight +
          _estimatedSectionHeaderHeight +
          error.errorStepIndex! * _estimatedStepRowHeight;
    }
    if (targetOffset == null) {
      return;
    }
    final clamped = targetOffset.clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );
    _scrollController.animateTo(
      clamped,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Future<bool> _confirmDiscardChanges() async {
    final shouldDiscard = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('入力内容を破棄しますか？'),
        content: const Text('保存されていない変更があります。このまま戻ると変更内容が失われます。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('編集を続ける'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('破棄して戻る'),
          ),
        ],
      ),
    );
    return shouldDiscard == true;
  }

  Future<void> _handlePopInvoked(bool didPop) async {
    if (didPop || _allowPopWithoutConfirm) {
      return;
    }
    final shouldDiscard = await _confirmDiscardChanges();
    if (!mounted || !shouldDiscard) {
      return;
    }
    _allowPopWithoutConfirm = true;
    _draft.clearDirty();
    Navigator.of(context).pop();
  }

  Future<void> _submit() async {
    final isSubmitting = ref.read(recipeControllerProvider).isLoading;
    if (isSubmitting) {
      return;
    }

    FocusScope.of(context).unfocus();

    if (!_formKey.currentState!.validate()) {
      _showMessage('入力内容を確認してください。');
      return;
    }

    final result = _draft.buildRecipe();
    if (result.error != null || result.recipe == null) {
      final error = result.error;
      if (error != null) {
        _scrollToErrorRow(error);
      }
      _showMessage(error?.message ?? '入力内容を確認してください。');
      return;
    }

    final recipe = result.recipe!;
    final controller = ref.read(recipeControllerProvider.notifier);
    final loadedFolders = ref.read(foldersProvider).value;

    if (widget.isEditing) {
      final shouldUpdateFolders =
          _draft.hasFolderIdsChanged && loadedFolders != null;
      final sanitizedRecipe = shouldUpdateFolders
          ? recipe.copyWith(
              folderIds: filterExistingFolderIds(
                _draft.folderIdsNotifier.value,
                loadedFolders,
                preserveIds: _justCreatedFolderIds,
              ),
            )
          : recipe;
      final success = await controller.updateRecipe(
        sanitizedRecipe,
        includeFolderIds: shouldUpdateFolders,
      );
      if (!mounted || !success) {
        return;
      }
      _allowPopWithoutConfirm = true;
      _draft.clearDirty();
      _showMessage('レシピを更新しました。');
      context.pop();
    } else {
      final sanitizedRecipe = loadedFolders == null
          ? recipe
          : recipe.copyWith(
              folderIds: filterExistingFolderIds(
                recipe.folderIds,
                loadedFolders,
                preserveIds: _justCreatedFolderIds,
              ),
            );
      final createdId = await controller.createRecipe(sanitizedRecipe);
      if (!mounted || createdId == null) {
        return;
      }
      _allowPopWithoutConfirm = true;
      _draft.clearDirty();
      _showMessage('レシピを登録しました。');
      if (widget.prefillRecipe != null) {
        context.pop(createdId);
      } else {
        context.pushReplacement(AppRoutes.recipeDetailPath(createdId));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listenRecipeError(context);
    ref.listenFolderError(context);
    final colorScheme = Theme.of(context).colorScheme;

    return ValueListenableBuilder<bool>(
      valueListenable: _draft.isDirtyNotifier,
      builder: (context, isDirty, child) {
        return PopScope(
          canPop: !isDirty || _allowPopWithoutConfirm,
          onPopInvokedWithResult: (didPop, _) => _handlePopInvoked(didPop),
          child: child!,
        );
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.isEditing ? 'レシピを編集' : 'レシピを登録'),
          actions: [
            // 送信状態・お気に入り状態の変化でフォーム全体が再ビルドされないよう分離する
            Consumer(
              builder: (context, ref, _) {
                final isSubmitting = ref.watch(
                  recipeControllerProvider.select((state) => state.isLoading),
                );
                return ValueListenableBuilder<bool>(
                  valueListenable: _draft.isFavoriteNotifier,
                  builder: (context, isFavorite, _) {
                    return IconButton(
                      tooltip: isFavorite ? 'お気に入り解除' : 'お気に入りに追加',
                      onPressed: isSubmitting
                          ? null
                          : () {
                              _draft.isFavoriteNotifier.value = !isFavorite;
                              _draft.markDirty();
                            },
                      icon: Icon(
                        isFavorite
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        color: isFavorite ? colorScheme.primary : null,
                      ),
                    );
                  },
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
            controller: _scrollController,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                sliver: SliverList.list(
                  children: [
                    RecipeBasicInfoSection(
                      titleController: _draft.titleController,
                      servingsController: _draft.servingsController,
                      cookingTimeController: _draft.cookingTimeController,
                    ),
                    const SizedBox(height: 16),
                    RecipeSourceSection(
                      sourceTypeListenable: _draft.sourceTypeNotifier,
                      onSourceTypeChanged: (nextType) {
                        if (_draft.sourceTypeNotifier.value != nextType) {
                          _draft.sourceTypeNotifier.value = nextType;
                          _draft.markDirty();
                        }
                      },
                      sourceUrlController: _draft.sourceUrlController,
                      sourceBookTitleController:
                          _draft.sourceBookTitleController,
                      sourceBookPageController: _draft.sourceBookPageController,
                    ),
                  ],
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverToBoxAdapter(
                  child: ValueListenableBuilder<List<IngredientFormItem>>(
                    valueListenable: _draft.ingredientsNotifier,
                    builder: (context, ingredients, _) {
                      return RecipeFormSectionHeader(
                        title: '材料',
                        icon: Icons.shopping_basket_outlined,
                        trailing: TextButton.icon(
                          onPressed: ingredients.length >= Recipe.maxIngredients
                              ? null
                              : _draft.addIngredient,
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text('行を追加'),
                        ),
                      );
                    },
                  ),
                ),
              ),
              ValueListenableBuilder<List<IngredientFormItem>>(
                valueListenable: _draft.ingredientsNotifier,
                builder: (context, ingredients, _) {
                  if (ingredients.isEmpty) {
                    return const SliverPadding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: Text('材料が未登録です。「行を追加」から入力できます。'),
                      ),
                    );
                  }
                  return SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverReorderableList(
                      itemCount: ingredients.length,
                      onReorderItem: _draft.reorderIngredient,
                      itemBuilder: (context, index) {
                        final item = ingredients[index];
                        return Padding(
                          key: ValueKey(item.keyId),
                          padding: const EdgeInsets.only(bottom: 12),
                          child: ValueListenableBuilder<String?>(
                            valueListenable: _draft.errorIngredientKeyNotifier,
                            builder: (context, errorKeyId, _) {
                              return IngredientRowEditor(
                                index: index,
                                item: item,
                                hasError: errorKeyId == item.keyId,
                                onRemove: () => _draft.removeIngredient(index),
                              );
                            },
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverToBoxAdapter(
                  child: ValueListenableBuilder<List<StepFormItem>>(
                    valueListenable: _draft.stepsNotifier,
                    builder: (context, steps, _) {
                      return RecipeFormSectionHeader(
                        title: '調理手順',
                        icon: Icons.format_list_numbered_rounded,
                        trailing: TextButton.icon(
                          onPressed: steps.length >= Recipe.maxSteps
                              ? null
                              : _draft.addStep,
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text('手順を追加'),
                        ),
                      );
                    },
                  ),
                ),
              ),
              ValueListenableBuilder<List<StepFormItem>>(
                valueListenable: _draft.stepsNotifier,
                builder: (context, steps, _) {
                  if (steps.isEmpty) {
                    return const SliverPadding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: Text('手順が未登録です。「手順を追加」から入力できます。'),
                      ),
                    );
                  }
                  return SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverReorderableList(
                      itemCount: steps.length,
                      onReorderItem: _draft.reorderStep,
                      itemBuilder: (context, index) {
                        final item = steps[index];
                        return Padding(
                          key: ValueKey(item.keyId),
                          padding: const EdgeInsets.only(bottom: 12),
                          child: ValueListenableBuilder<String?>(
                            valueListenable: _draft.errorStepKeyNotifier,
                            builder: (context, errorKeyId, _) {
                              return StepRowEditor(
                                index: index,
                                item: item,
                                hasError: errorKeyId == item.keyId,
                                onRemove: () => _draft.removeStep(index),
                              );
                            },
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
                sliver: SliverList.list(
                  children: [
                    RecipeMemoAndRatingSection(
                      ratingListenable: _draft.ratingNotifier,
                      onRatingChanged: (nextRating) {
                        _draft.ratingNotifier.value = nextRating;
                        _draft.markDirty();
                      },
                      tasteMemoController: _draft.tasteMemoController,
                      notesController: _draft.notesController,
                    ),
                    const SizedBox(height: 16),
                    _RecipeFoldersSection(
                      folderIdsListenable: _draft.folderIdsNotifier,
                      onToggleFolder: _draft.toggleFolder,
                      onFolderCreated: (createdId) {
                        _justCreatedFolderIds.add(createdId);
                        _draft.addFolderId(createdId);
                      },
                    ),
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
                              ? SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: colorScheme.onPrimary,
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
      ),
    );
  }
}

/// レシピ登録・編集フォーム内で所属フォルダを選択するセクション。
class _RecipeFoldersSection extends ConsumerWidget {
  const _RecipeFoldersSection({
    required this.folderIdsListenable,
    required this.onToggleFolder,
    required this.onFolderCreated,
  });

  final ValueListenable<List<String>> folderIdsListenable;
  final ValueChanged<String> onToggleFolder;
  final ValueChanged<String> onFolderCreated;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final foldersAsync = ref.watch(foldersProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.folder_outlined,
                  size: 18,
                  color: colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'フォルダ',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: () async {
                    final createdId = await showFolderFormSheet(context);
                    if (createdId != null && context.mounted) {
                      onFolderCreated(createdId);
                    }
                  },
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('新規作成'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            foldersAsync.when(
              loading: () => const SizedBox(
                height: 32,
                child: Center(child: LinearProgressIndicator()),
              ),
              error: (_, _) => Text(
                'フォルダ一覧を読み込めませんでした。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              data: (folders) {
                if (folders.isEmpty) {
                  return Text(
                    'まだフォルダがありません。「新規作成」から追加できます。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  );
                }
                return ValueListenableBuilder<List<String>>(
                  valueListenable: folderIdsListenable,
                  builder: (context, selectedIds, _) {
                    return Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: folders.map((folder) {
                        final isSelected = selectedIds.contains(folder.id);
                        final color = FolderStyle.resolveColor(folder.colorHex);
                        return FilterChip(
                          selected: isSelected,
                          avatar: Icon(
                            FolderStyle.resolveIcon(folder.iconName),
                            size: 16,
                            color: color,
                          ),
                          label: Text(folder.name),
                          onSelected: (_) => onToggleFolder(folder.id),
                        );
                      }).toList(growable: false),
                    );
                  },
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
