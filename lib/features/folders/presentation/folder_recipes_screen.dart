import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/features/folders/domain/folder.dart';
import 'package:recipe_pocket/features/folders/domain/folder_style.dart';
import 'package:recipe_pocket/features/folders/presentation/folder_providers.dart';
import 'package:recipe_pocket/features/folders/presentation/widgets/folder_delete_dialog.dart';
import 'package:recipe_pocket/features/folders/presentation/widgets/folder_form_sheet.dart';
import 'package:recipe_pocket/features/home/presentation/widgets/home_empty_views.dart';
import 'package:recipe_pocket/features/home/presentation/widgets/recipe_grid_card.dart';
import 'package:recipe_pocket/features/home/presentation/widgets/recipe_search_bar.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe_search.dart';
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
  String _searchQuery = '';
  bool _isDeleting = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() => _searchQuery = '');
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
        body: const Center(child: Text('フォルダの読み込みに失敗しました。')),
      ),
      data: (folder) {
        if (folder == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('フォルダ')),
            body: const Center(child: Text('フォルダが見つかりませんでした。')),
          );
        }

        final color = FolderStyle.resolveColor(folder.colorHex);
        final allRecipes = recipesAsync.value ?? const <Recipe>[];
        final folderRecipes = allRecipes
            .where((recipe) => recipe.folderIds.contains(folder.id))
            .toList(growable: false);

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
              PopupMenuButton<String>(
                enabled: !_isDeleting,
                onSelected: (value) {
                  if (value == 'edit') {
                    _editFolder(folder);
                  } else if (value == 'delete') {
                    _deleteFolder(folder, folderRecipes.length);
                  }
                },
                itemBuilder: (context) => [
                  const PopupMenuItem(
                    value: 'edit',
                    child: Row(
                      children: [
                        Icon(Icons.edit_outlined, size: 18),
                        SizedBox(width: 8),
                        Text('フォルダを編集'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: Row(
                      children: [
                        Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                          color: Theme.of(context).colorScheme.error,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'フォルダを削除',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
          body: recipesAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (_, _) => const Center(child: Text('レシピ一覧の読み込みに失敗しました。')),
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

              final filteredRecipes = _searchQuery.trim().isEmpty
                  ? folderRecipes
                  : RecipeSearch.filter(folderRecipes, _searchQuery);

              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: RecipeSearchBar(
                      controller: _searchController,
                      hasQuery: _searchQuery.isNotEmpty,
                      onChanged: (value) =>
                          setState(() => _searchQuery = value),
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
