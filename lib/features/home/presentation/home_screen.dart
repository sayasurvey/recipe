import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/folders/domain/folder.dart';
import 'package:recipe_pocket/features/folders/presentation/folder_providers.dart';
import 'package:recipe_pocket/features/home/presentation/widgets/home_empty_views.dart';
import 'package:recipe_pocket/features/home/presentation/widgets/recipe_grid_card.dart';
import 'package:recipe_pocket/features/home/presentation/widgets/recipe_search_bar.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe_search.dart';
import 'package:recipe_pocket/features/recipes/presentation/add_recipe_sheet.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_providers.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';

/// ホーム画面で選択可能なスマートビュー（自動グループ）種別。
enum HomeSmartFilter {
  all('すべて'),
  favorite('お気に入り'),
  uncategorized('未分類'),
  highRated('★4以上');

  const HomeSmartFilter(this.label);

  final String label;

  bool matches(Recipe recipe, Set<String> existingFolderIds) {
    switch (this) {
      case HomeSmartFilter.all:
        return true;
      case HomeSmartFilter.favorite:
        return recipe.isFavorite;
      case HomeSmartFilter.uncategorized:
        return recipe.folderIds.every(
          (folderId) => !existingFolderIds.contains(folderId),
        );
      case HomeSmartFilter.highRated:
        return (recipe.rating ?? 0) >= 4.0;
    }
  }
}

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
  static const Duration _searchDebounceDuration = Duration(milliseconds: 120);

  final TextEditingController _searchController = TextEditingController();
  final ValueNotifier<String> _searchQueryNotifier = ValueNotifier<String>('');
  final ValueNotifier<bool> _hasSearchInputNotifier = ValueNotifier<bool>(false);
  Timer? _searchDebounceTimer;
  HomeSmartFilter _selectedFilter = HomeSmartFilter.all;
  bool _isSelectionMode = false;
  final Set<String> _selectedIds = <String>{};
  bool _isDeleting = false;

  // build ごとの全レシピ再正規化を防ぐための検索インデックスキャッシュ
  List<Recipe>? _cachedRecipes;
  RecipeSearchIndex? _searchIndex;

  @override
  void dispose() {
    _searchDebounceTimer?.cancel();
    _searchQueryNotifier.dispose();
    _hasSearchInputNotifier.dispose();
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
    _hasSearchInputNotifier.value = value.isNotEmpty;
    _searchDebounceTimer?.cancel();
    if (value.isEmpty) {
      _searchQueryNotifier.value = '';
      return;
    }
    _searchDebounceTimer = Timer(_searchDebounceDuration, () {
      if (!mounted) {
        return;
      }
      _searchQueryNotifier.value = value;
    });
  }

  void _clearSearch() {
    _searchDebounceTimer?.cancel();
    _searchController.clear();
    _hasSearchInputNotifier.value = false;
    _searchQueryNotifier.value = '';
  }

  /// レシピ一覧更新時に選択IDの整合性を保ち、全件空になったら選択モードを解除する。
  void _syncSelectionWithRecipes(List<Recipe> recipes) {
    if (!_isSelectionMode && _selectedIds.isEmpty) {
      return;
    }
    if (recipes.isEmpty) {
      if (mounted && (_isSelectionMode || _selectedIds.isNotEmpty)) {
        setState(() {
          _isSelectionMode = false;
          _selectedIds.clear();
        });
      }
      return;
    }
    final existingIds = recipes.map((r) => r.id).toSet();
    final beforeLength = _selectedIds.length;
    final nextSelected = _selectedIds.where(existingIds.contains).toSet();
    if (mounted && nextSelected.length != beforeLength) {
      setState(() {
        _selectedIds
          ..clear()
          ..addAll(nextSelected);
      });
    }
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
      final imageUpdater = ref.read(recipeImageUpdaterProvider);
      final success = await ref
          .read(recipeControllerProvider.notifier)
          .deleteRecipes(targetIds);
      if (!mounted || !success) {
        return;
      }

      // Firestore 削除成功時点で UI ブロックを解除し、Storage 画像削除はバックグラウンドで実行する
      unawaited(imageUpdater.deleteRecipeImagesWithLimit(targets));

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
    ref.listen<AsyncValue<List<Recipe>>>(recipesProvider, (_, next) {
      final recipes = next.value;
      if (recipes != null) {
        _syncSelectionWithRecipes(recipes);
      }
    });
    final user = ref.watch(authStateChangesProvider).value;
    final displayName = resolveUserDisplayName(user);
    final recipesAsync = ref.watch(recipesProvider);
    final folders = ref.watch(foldersProvider).value ?? const <RecipeFolder>[];
    final existingFolderIds = folders.map((f) => f.id).toSet();
    final allRecipes = recipesAsync.value ?? const <Recipe>[];
    final searchIndex = _resolveSearchIndex(allRecipes);
    final effectiveSelectedCount = _selectedIds.length;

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
                searchIndex: searchIndex,
                allRecipes: allRecipes,
                existingFolderIds: existingFolderIds,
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
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                  child: ValueListenableBuilder<bool>(
                    valueListenable: _hasSearchInputNotifier,
                    builder: (context, hasQuery, _) {
                      return RecipeSearchBar(
                        controller: _searchController,
                        hasQuery: hasQuery,
                        onChanged: _onSearchChanged,
                        onClear: _clearSearch,
                      );
                    },
                  ),
                ),
                SizedBox(
                  height: 44,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: HomeSmartFilter.values.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final filter = HomeSmartFilter.values[index];
                      final isSelected = _selectedFilter == filter;
                      return ChoiceChip(
                        label: Text(filter.label),
                        selected: isSelected,
                        onSelected: (_) {
                          if (_selectedFilter != filter) {
                            setState(() => _selectedFilter = filter);
                          }
                        },
                      );
                    },
                  ),
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: ValueListenableBuilder<String>(
                    valueListenable: _searchQueryNotifier,
                    builder: (context, searchQuery, _) {
                      final searchedRecipes = searchIndex.filter(searchQuery);
                      final filteredRecipes =
                          _selectedFilter == HomeSmartFilter.all
                          ? searchedRecipes
                          : searchedRecipes
                                .where(
                                  (recipe) => _selectedFilter.matches(
                                    recipe,
                                    existingFolderIds,
                                  ),
                                )
                                .toList(growable: false);
                      if (filteredRecipes.isEmpty) {
                        if (searchQuery.trim().isNotEmpty) {
                          return EmptySearchView(
                            query: searchQuery.trim(),
                            onClear: _clearSearch,
                          );
                        }
                        return Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '「${_selectedFilter.label}」に該当するレシピはありません。',
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 12),
                                FilledButton.tonal(
                                  onPressed: () => setState(
                                    () => _selectedFilter = HomeSmartFilter.all,
                                  ),
                                  child: const Text('すべて表示'),
                                ),
                              ],
                            ),
                          ),
                        );
                      }
                      return GridView.builder(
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
                            key: ValueKey(recipe.id),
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
    required RecipeSearchIndex searchIndex,
    required List<Recipe> allRecipes,
    required Set<String> existingFolderIds,
  }) {
    final colorScheme = Theme.of(context).colorScheme;

    List<Recipe> resolveVisibleRecipes(String searchQuery) {
      final searched = searchIndex.filter(searchQuery);
      if (_selectedFilter == HomeSmartFilter.all) {
        return searched;
      }
      return searched
          .where(
            (recipe) => _selectedFilter.matches(recipe, existingFolderIds),
          )
          .toList(growable: false);
    }

    return AppBar(
      leading: IconButton(
        onPressed: _isDeleting ? null : _exitSelectionMode,
        icon: const Icon(Icons.close_rounded),
        tooltip: '選択を解除',
      ),
      title: Text('$selectedCount件選択中'),
      actions: [
        ValueListenableBuilder<String>(
          valueListenable: _searchQueryNotifier,
          builder: (context, searchQuery, _) {
            final visibleRecipes = resolveVisibleRecipes(searchQuery);
            final allVisibleSelected =
                visibleRecipes.isNotEmpty &&
                visibleRecipes.every(
                  (recipe) => _selectedIds.contains(recipe.id),
                );
            return IconButton(
              onPressed: _isDeleting || visibleRecipes.isEmpty
                  ? null
                  : () => _toggleSelectAll(visibleRecipes),
              icon: Icon(
                allVisibleSelected
                    ? Icons.deselect_rounded
                    : Icons.select_all_rounded,
              ),
              tooltip: allVisibleSelected ? '全解除' : 'すべて選択',
            );
          },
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
                : () {
                    final visibleRecipes = resolveVisibleRecipes(
                      _searchQueryNotifier.value,
                    );
                    _confirmAndDeleteSelected(allRecipes, visibleRecipes);
                  },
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
