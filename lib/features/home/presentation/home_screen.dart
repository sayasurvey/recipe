import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/home/presentation/widgets/home_empty_views.dart';
import 'package:recipe_pocket/features/home/presentation/widgets/recipe_grid_card.dart';
import 'package:recipe_pocket/features/home/presentation/widgets/recipe_search_bar.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe_search.dart';
import 'package:recipe_pocket/features/recipes/presentation/add_recipe_sheet.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_providers.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';

/// 登録済みレシピ一覧とレシピ追加エントリーポイントを提供するホーム画面。
///
/// レシピ名・材料名などの検索（表記ブレ吸収・AND検索）と、
/// 複数選択による一括削除に対応する。
/// 現在は [RecipeRepository.defaultRecipesLimit]（最新100件）を対象に
/// クライアント側で検索を行う。
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  static const int _imageDeleteConcurrency = 5;

  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  bool _isSelectionMode = false;
  final Set<String> _selectedIds = <String>{};
  bool _isDeleting = false;

  // build ごとの全レシピ再正規化を防ぐための検索インデックスキャッシュ
  List<Recipe>? _cachedRecipes;
  RecipeSearchIndex? _searchIndex;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  RecipeSearchIndex _resolveSearchIndex(List<Recipe> allRecipes) {
    if (!identical(_cachedRecipes, allRecipes) || _searchIndex == null) {
      _cachedRecipes = allRecipes;
      _searchIndex = RecipeSearchIndex.fromRecipes(allRecipes);
    }
    return _searchIndex!;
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

  Future<void> _confirmAndDeleteSelected(
    List<Recipe> allRecipes,
    List<Recipe> visibleRecipes,
  ) async {
    if (_isDeleting) {
      return;
    }
    final targets = allRecipes
        .where((recipe) => _selectedIds.contains(recipe.id))
        .toList(growable: false);
    if (targets.isEmpty) {
      return;
    }

    final visibleIds = visibleRecipes.map((r) => r.id).toSet();
    final hiddenSelectedCount = targets
        .where((recipe) => !visibleIds.contains(recipe.id))
        .length;
    final message = hiddenSelectedCount > 0
        ? '選択したレシピを削除します。この操作は元に戻せません。\n（現在の検索結果外の$hiddenSelectedCount件も含まれます）'
        : '選択したレシピを削除します。この操作は元に戻せません。';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('${targets.length}件のレシピを削除しますか？'),
        content: Text(message),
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

      await _deleteImagesWithConcurrencyLimit(targets);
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

  /// 帯域・レート制限を抑えるため、UID を1回だけ解決し並列数を制限して画像を削除する。
  Future<void> _deleteImagesWithConcurrencyLimit(List<Recipe> targets) async {
    final targetsWithImage = targets
        .where(
          (recipe) =>
              recipe.imageStoragePath != null &&
              recipe.imageStoragePath!.isNotEmpty,
        )
        .toList(growable: false);
    if (targetsWithImage.isEmpty) {
      return;
    }

    final imageUpdater = ref.read(recipeImageUpdaterProvider);
    final ownerUid = await imageUpdater.resolveUid();
    if (ownerUid == null || ownerUid.isEmpty) {
      return;
    }

    for (var i = 0; i < targetsWithImage.length; i += _imageDeleteConcurrency) {
      final end = (i + _imageDeleteConcurrency < targetsWithImage.length)
          ? i + _imageDeleteConcurrency
          : targetsWithImage.length;
      final chunk = targetsWithImage.sublist(i, end);
      await Future.wait(
        chunk.map((recipe) async {
          try {
            await imageUpdater.deleteRecipeImageIfPresent(
              recipe,
              ownerUid: ownerUid,
            );
          } catch (e, st) {
            // 画像削除失敗は本体削除の完了通知を妨げない
            if (kDebugMode) {
              debugPrint(
                'failed to delete recipe image (recipeId=${recipe.id}): $e\n$st',
              );
            }
          }
        }),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listenRecipeError(context);
    final user = ref.watch(authStateChangesProvider).value;
    final displayName = resolveUserDisplayName(user);
    final recipesAsync = ref.watch(recipesProvider);
    final allRecipes = recipesAsync.value ?? const <Recipe>[];
    final filteredRecipes = _resolveSearchIndex(allRecipes).filter(_searchQuery);

    // 非選択時は不要な Set 生成をスキップし、選択時のみ削除済みIDをカウントから除外する
    final int effectiveSelectedCount;
    if (_selectedIds.isEmpty) {
      effectiveSelectedCount = 0;
    } else {
      final existingIds = allRecipes.map((r) => r.id).toSet();
      effectiveSelectedCount = _selectedIds.where(existingIds.contains).length;
    }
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
              return EmptyRecipesView(displayName: displayName);
            }
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: RecipeSearchBar(
                    controller: _searchController,
                    hasQuery: _searchQuery.isNotEmpty,
                    onChanged: _onSearchChanged,
                    onClear: _clearSearch,
                  ),
                ),
                Expanded(
                  child: filteredRecipes.isEmpty
                      ? EmptySearchView(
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
                            return RecipeGridCard(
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
                : () => _confirmAndDeleteSelected(allRecipes, visibleRecipes),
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
