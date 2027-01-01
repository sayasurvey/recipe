import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_utils.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe_search.dart';
import 'package:recipe_pocket/features/recipes/presentation/add_recipe_sheet.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_providers.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';
import 'package:recipe_pocket/features/recipes/presentation/widgets/recipe_rating_stars.dart';

/// 登録済みレシピ一覧とレシピ追加エントリーポイントを提供するホーム画面。
///
/// レシピ名・材料名などの検索（表記ブレ吸収・AND検索）と、
/// 複数選択による一括削除に対応する。
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  bool _isSelectionMode = false;
  final Set<String> _selectedIds = <String>{};
  bool _isDeleting = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    setState(() {
      _searchQuery = value;
    });
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() {
      _searchQuery = '';
    });
  }

  void _enterSelectionMode([String? initialRecipeId]) {
    FocusScope.of(context).unfocus();
    setState(() {
      _isSelectionMode = true;
      if (initialRecipeId != null) {
        _selectedIds.add(initialRecipeId);
      }
    });
  }

  void _exitSelectionMode() {
    setState(() {
      _isSelectionMode = false;
      _selectedIds.clear();
    });
  }

  void _toggleSelection(String recipeId) {
    setState(() {
      if (!_selectedIds.add(recipeId)) {
        _selectedIds.remove(recipeId);
      }
    });
  }

  void _toggleSelectAll(List<Recipe> visibleRecipes) {
    if (visibleRecipes.isEmpty) {
      return;
    }
    final visibleIds = visibleRecipes.map((r) => r.id).toSet();
    final allSelected = visibleIds.every(_selectedIds.contains);
    setState(() {
      if (allSelected) {
        _selectedIds.removeAll(visibleIds);
      } else {
        _selectedIds.addAll(visibleIds);
      }
    });
  }

  Future<void> _confirmAndDeleteSelected(List<Recipe> allRecipes) async {
    if (_isDeleting) {
      return;
    }
    final targets = allRecipes
        .where((recipe) => _selectedIds.contains(recipe.id))
        .toList(growable: false);
    if (targets.isEmpty) {
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('${targets.length}件のレシピを削除しますか？'),
        content: const Text('選択したレシピを削除します。この操作は元に戻せません。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('削除'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) {
      return;
    }

    setState(() => _isDeleting = true);
    try {
      final targetIds = targets.map((r) => r.id).toList(growable: false);
      final success = await ref
          .read(recipeControllerProvider.notifier)
          .deleteRecipes(targetIds);
      if (!mounted || !success) {
        return;
      }

      final imageUpdater = ref.read(recipeImageUpdaterProvider);
      await Future.wait(
        targets.map((recipe) async {
          try {
            await imageUpdater.deleteRecipeImageIfPresent(recipe);
          } catch (_) {
            // 画像削除失敗は本体削除の完了通知を妨げない
          }
        }),
      );
      if (!mounted) {
        return;
      }

      final deletedCount = targets.length;
      _exitSelectionMode();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('$deletedCount件のレシピを削除しました。'),
            behavior: SnackBarBehavior.floating,
          ),
        );
    } finally {
      if (mounted) {
        setState(() => _isDeleting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listenRecipeError(context);
    final user = ref.watch(authStateChangesProvider).value;
    final displayName = resolveUserDisplayName(user);
    final recipesAsync = ref.watch(recipesProvider);
    final allRecipes = recipesAsync.value ?? const <Recipe>[];
    final filteredRecipes = RecipeSearch.filter(allRecipes, _searchQuery);

    // すでに別操作で削除されたレシピIDを選択カウントから除外する
    final existingIds = allRecipes.map((r) => r.id).toSet();
    final effectiveSelectedCount = _selectedIds
        .where(existingIds.contains)
        .length;
    final allVisibleSelected =
        filteredRecipes.isNotEmpty &&
        filteredRecipes.every((recipe) => _selectedIds.contains(recipe.id));

    return PopScope(
      canPop: !_isSelectionMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isSelectionMode && !_isDeleting) {
          _exitSelectionMode();
        }
      },
      child: Scaffold(
        appBar: _isSelectionMode
            ? _buildSelectionAppBar(
                context,
                selectedCount: effectiveSelectedCount,
                allVisibleSelected: allVisibleSelected,
                visibleRecipes: filteredRecipes,
                allRecipes: allRecipes,
              )
            : AppBar(
                title: const Text('Recipe Pocket'),
                actions: [
                  if (allRecipes.isNotEmpty)
                    IconButton(
                      onPressed: () => _enterSelectionMode(),
                      icon: const Icon(Icons.checklist_rounded),
                      tooltip: '複数選択',
                    ),
                ],
              ),
        floatingActionButton: _isSelectionMode
            ? null
            : FloatingActionButton.extended(
                onPressed: () => showAddRecipeSheet(context),
                icon: const Icon(Icons.add_rounded),
                label: const Text('レシピ追加'),
              ),
        body: recipesAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('レシピ一覧の読み込みに失敗しました。'),
                  const SizedBox(height: 12),
                  FilledButton.tonal(
                    onPressed: () => ref.invalidate(recipesProvider),
                    child: const Text('再読み込み'),
                  ),
                ],
              ),
            ),
          ),
          data: (recipes) {
            if (recipes.isEmpty) {
              return _EmptyRecipesView(displayName: displayName);
            }
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: _RecipeSearchBar(
                    controller: _searchController,
                    hasQuery: _searchQuery.isNotEmpty,
                    onChanged: _onSearchChanged,
                    onClear: _clearSearch,
                  ),
                ),
                Expanded(
                  child: filteredRecipes.isEmpty
                      ? _EmptySearchView(
                          query: _searchQuery.trim(),
                          onClear: _clearSearch,
                        )
                      : GridView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 2,
                                crossAxisSpacing: 12,
                                mainAxisSpacing: 12,
                                childAspectRatio: 0.82,
                              ),
                          itemCount: filteredRecipes.length,
                          itemBuilder: (context, index) {
                            final recipe = filteredRecipes[index];
                            final isSelected = _selectedIds.contains(recipe.id);
                            return _RecipeCard(
                              recipe: recipe,
                              isSelectionMode: _isSelectionMode,
                              isSelected: isSelected,
                              onTap: () {
                                if (_isSelectionMode) {
                                  if (!_isDeleting) {
                                    _toggleSelection(recipe.id);
                                  }
                                } else {
                                  FocusScope.of(context).unfocus();
                                  context.push(
                                    AppRoutes.recipeDetailPath(recipe.id),
                                  );
                                }
                              },
                              onLongPress: () {
                                if (_isDeleting) {
                                  return;
                                }
                                if (_isSelectionMode) {
                                  _toggleSelection(recipe.id);
                                } else {
                                  _enterSelectionMode(recipe.id);
                                }
                              },
                            );
                          },
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  PreferredSizeWidget _buildSelectionAppBar(
    BuildContext context, {
    required int selectedCount,
    required bool allVisibleSelected,
    required List<Recipe> visibleRecipes,
    required List<Recipe> allRecipes,
  }) {
    final colorScheme = Theme.of(context).colorScheme;

    return AppBar(
      leading: IconButton(
        onPressed: _isDeleting ? null : _exitSelectionMode,
        icon: const Icon(Icons.close_rounded),
        tooltip: '選択を解除',
      ),
      title: Text('$selectedCount件選択中'),
      actions: [
        IconButton(
          onPressed: _isDeleting || visibleRecipes.isEmpty
              ? null
              : () => _toggleSelectAll(visibleRecipes),
          icon: Icon(
            allVisibleSelected
                ? Icons.deselect_rounded
                : Icons.select_all_rounded,
          ),
          tooltip: allVisibleSelected ? '全解除' : 'すべて選択',
        ),
        if (_isDeleting)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 14),
            child: Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          )
        else
          IconButton(
            onPressed: selectedCount == 0
                ? null
                : () => _confirmAndDeleteSelected(allRecipes),
            icon: Icon(
              Icons.delete_outline_rounded,
              color: selectedCount == 0 ? null : colorScheme.error,
            ),
            tooltip: '選択したレシピを削除',
          ),
      ],
    );
  }
}

class _RecipeSearchBar extends StatelessWidget {
  const _RecipeSearchBar({
    required this.controller,
    required this.hasQuery,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final bool hasQuery;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return TextField(
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: 'レシピ名・材料で検索',
        prefixIcon: const Icon(Icons.search_rounded),
        suffixIcon: hasQuery
            ? IconButton(
                onPressed: onClear,
                icon: const Icon(Icons.close_rounded),
                tooltip: '検索をクリア',
              )
            : null,
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.7),
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.7),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colorScheme.primary, width: 1.5),
        ),
      ),
    );
  }
}

class _EmptySearchView extends StatelessWidget {
  const _EmptySearchView({
    required this.query,
    required this.onClear,
  });

  final String query;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.search_off_rounded,
              size: 48,
              color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
            ),
            const SizedBox(height: 12),
            Text(
              '「$query」に一致するレシピが\n見つかりませんでした',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              '別のキーワードや材料名でお試しください。',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.tonal(
              onPressed: onClear,
              child: const Text('検索をクリア'),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyRecipesView extends StatelessWidget {
  const _EmptyRecipesView({required this.displayName});

  final String displayName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Icon(
                Icons.restaurant_menu_rounded,
                size: 36,
                color: colorScheme.primary,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'ようこそ、$displayName さん',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'まだレシピが登録されていません。\n最初のレシピを追加しましょう。',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
                height: 1.5,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () => showAddRecipeSheet(context),
              icon: const Icon(Icons.add_rounded),
              label: const Text('レシピを登録する'),
            ),
          ],
        ),
      ),
    );
  }
}

class _RecipeCard extends StatelessWidget {
  const _RecipeCard({
    required this.recipe,
    required this.isSelectionMode,
    required this.isSelected,
    required this.onTap,
    required this.onLongPress,
  });

  final Recipe recipe;
  final bool isSelectionMode;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: isSelected
              ? colorScheme.primary
              : colorScheme.outlineVariant.withValues(alpha: 0.6),
          width: isSelected ? 2 : 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (isSafeImageUrl(recipe.imageUrl))
                    CachedNetworkImage(
                      imageUrl: recipe.imageUrl!,
                      fit: BoxFit.cover,
                      memCacheWidth: 400,
                      placeholder: (_, _) =>
                          _buildImagePlaceholder(colorScheme),
                      errorWidget: (_, _, _) =>
                          _buildImagePlaceholder(colorScheme),
                    )
                  else
                    _buildImagePlaceholder(colorScheme),
                  if (isSelected)
                    Positioned.fill(
                      child: ColoredBox(
                        color: colorScheme.primary.withValues(alpha: 0.14),
                      ),
                    ),
                  if (isSelectionMode)
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: isSelected
                              ? colorScheme.primary
                              : colorScheme.surface.withValues(alpha: 0.9),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isSelected
                                ? colorScheme.primary
                                : colorScheme.outline,
                            width: 1.5,
                          ),
                        ),
                        child: isSelected
                            ? Icon(
                                Icons.check_rounded,
                                size: 16,
                                color: colorScheme.onPrimary,
                              )
                            : null,
                      ),
                    ),
                  if (recipe.isFavorite)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: colorScheme.surface.withValues(alpha: 0.9),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.favorite_rounded,
                          size: 16,
                          color: colorScheme.primary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    recipe.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      if (recipe.rating != null) ...[
                        RecipeRatingStars(rating: recipe.rating!),
                        const SizedBox(width: 8),
                      ],
                      Flexible(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (recipe.cookingTimeMinutes != null) ...[
                              Icon(
                                Icons.timer_outlined,
                                size: 14,
                                color: colorScheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 2),
                              Flexible(
                                child: Text(
                                  '${recipe.cookingTimeMinutes}分',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ] else
                              Flexible(
                                child: Text(
                                  recipe.formattedServings,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildImagePlaceholder(ColorScheme colorScheme) {
    return Container(
      color: colorScheme.primaryContainer.withValues(alpha: 0.45),
      child: Icon(
        Icons.restaurant_menu_rounded,
        size: 40,
        color: colorScheme.primary.withValues(alpha: 0.7),
      ),
    );
  }
}
