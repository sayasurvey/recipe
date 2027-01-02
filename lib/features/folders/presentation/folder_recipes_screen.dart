import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/features/folders/domain/folder.dart';
import 'package:recipe_pocket/features/folders/domain/folder_style.dart';
import 'package:recipe_pocket/features/folders/presentation/folder_providers.dart';
import 'package:recipe_pocket/features/folders/presentation/widgets/folder_action_menu.dart';
import 'package:recipe_pocket/features/folders/presentation/widgets/folder_delete_dialog.dart';
import 'package:recipe_pocket/features/folders/presentation/widgets/folder_form_sheet.dart';
import 'package:recipe_pocket/features/home/presentation/widgets/home_empty_views.dart';
import 'package:recipe_pocket/features/home/presentation/widgets/recipe_grid_card.dart';
import 'package:recipe_pocket/features/home/presentation/widgets/recipe_search_bar.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';

/// 指定されたフォルダに所属するレシピ一覧画面。
class FolderRecipesScreen extends ConsumerStatefulWidget {
  const FolderRecipesScreen({super.key, required this.folderId});

  final String folderId;

  @override
  ConsumerState<FolderRecipesScreen> createState() =>
      _FolderRecipesScreenState();
}

class _FolderRecipesScreenState extends ConsumerState<FolderRecipesScreen> {
  final TextEditingController _searchController = TextEditingController();
  final ValueNotifier<String> _searchQueryNotifier = ValueNotifier<String>('');
  final ValueNotifier<bool> _hasSearchInputNotifier = ValueNotifier<bool>(false);
  Timer? _searchDebounceTimer;
  bool _isDeleting = false;

  @override
  void dispose() {
    _searchDebounceTimer?.cancel();
    _searchController.dispose();
    _searchQueryNotifier.dispose();
    _hasSearchInputNotifier.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    _hasSearchInputNotifier.value = value.isNotEmpty;
    _searchDebounceTimer?.cancel();
    if (value.isEmpty) {
      _searchQueryNotifier.value = '';
      return;
    }
    _searchDebounceTimer = Timer(const Duration(milliseconds: 180), () {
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

  Future<void> _editFolder(RecipeFolder folder) async {
    final updatedId = await showFolderFormSheet(context, initialFolder: folder);
    if (!mounted || updatedId == null) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('フォルダを更新しました。'),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Future<void> _deleteFolder(RecipeFolder folder, int recipeCount) async {
    if (_isDeleting) {
      return;
    }
    final confirmed = await showDeleteFolderDialog(
      context,
      folder: folder,
      recipeCount: recipeCount,
    );
    if (!confirmed || !mounted) {
      return;
    }

    setState(() => _isDeleting = true);
    try {
      final success = await ref
          .read(folderControllerProvider.notifier)
          .deleteFolder(folder.id);
      if (!mounted || !success) {
        return;
      }
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('「${folder.name}」を削除しました。'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      if (context.canPop()) {
        context.pop();
      } else {
        context.go(AppRoutes.folders);
      }
    } finally {
      if (mounted) {
        setState(() => _isDeleting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listenFolderError(context);
    final folderAsync = ref.watch(folderByIdProvider(widget.folderId));
    final recipesAsync = ref.watch(recipesProvider);

    return folderAsync.when(
      loading: () => Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      ),
      error: (_, _) => Scaffold(
        appBar: AppBar(title: const Text('フォルダ')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('フォルダの読み込みに失敗しました。'),
                const SizedBox(height: 12),
                FilledButton.tonal(
                  onPressed: () =>
                      ref.invalidate(folderByIdProvider(widget.folderId)),
                  child: const Text('再読み込み'),
                ),
              ],
            ),
          ),
        ),
      ),
      data: (folder) {
        if (folder == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('フォルダ')),
            body: const Center(child: Text('フォルダが見つかりませんでした。')),
          );
        }

        final color = FolderStyle.resolveColor(folder.colorHex);
        final folderRecipes = ref.watch(folderRecipesProvider(folder.id));

        return Scaffold(
          appBar: AppBar(
            title: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  FolderStyle.resolveIcon(folder.iconName),
                  size: 20,
                  color: color,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    folder.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            actions: [
              PopupMenuButton<FolderAction>(
                enabled: !_isDeleting,
                onSelected: (value) {
                  if (value == FolderAction.edit) {
                    _editFolder(folder);
                  } else if (value == FolderAction.delete) {
                    _deleteFolder(folder, folderRecipes.length);
                  }
                },
                itemBuilder: (context) => buildFolderActionMenuItems(
                  context,
                  editLabel: 'フォルダを編集',
                  deleteLabel: 'フォルダを削除',
                ),
              ),
            ],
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
            data: (_) {
              if (folderRecipes.isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Icon(
                            FolderStyle.resolveIcon(folder.iconName),
                            size: 32,
                            color: color,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'このフォルダにはまだレシピがありません',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'レシピ詳細画面または編集画面から\nこのフォルダに追加できます。',
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                );
              }

              final searchIndex = ref.watch(
                folderRecipesSearchIndexProvider(folder.id),
              );

              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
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
                  Expanded(
                    child: ValueListenableBuilder<String>(
                      valueListenable: _searchQueryNotifier,
                      builder: (context, searchQuery, _) {
                        final filteredRecipes = searchIndex.filter(searchQuery);
                        if (filteredRecipes.isEmpty) {
                          return EmptySearchView(
                            query: searchQuery.trim(),
                            onClear: _clearSearch,
                          );
                        }
                        return GridView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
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
                            return RecipeGridCard(
                              key: ValueKey(recipe.id),
                              recipe: recipe,
                              isSelectionMode: false,
                              isSelected: false,
                              onTap: () {
                                FocusScope.of(context).unfocus();
                                context.push(
                                  AppRoutes.recipeDetailPath(recipe.id),
                                );
                              },
                              onLongPress: () {},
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
        );
      },
    );
  }
}
