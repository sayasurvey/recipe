import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/features/folders/domain/folder.dart';
import 'package:recipe_pocket/features/folders/domain/folder_style.dart';
import 'package:recipe_pocket/features/folders/presentation/folder_providers.dart';
import 'package:recipe_pocket/features/folders/presentation/widgets/folder_delete_dialog.dart';
import 'package:recipe_pocket/features/folders/presentation/widgets/folder_form_sheet.dart';
import 'package:recipe_pocket/features/folders/presentation/widgets/folder_grid_card.dart';

/// クックブック風の2列グリッドでフォルダを管理する画面。
class FoldersScreen extends ConsumerStatefulWidget {
  const FoldersScreen({super.key});

  @override
  ConsumerState<FoldersScreen> createState() => _FoldersScreenState();
}

class _FoldersScreenState extends ConsumerState<FoldersScreen> {
  bool _isReordering = false;
  bool _isSavingOrder = false;
  List<RecipeFolder> _reorderingList = const [];

  void _enterReorderMode(List<RecipeFolder> folders) {
    setState(() {
      _isReordering = true;
      _reorderingList = List<RecipeFolder>.from(folders);
    });
  }

  void _cancelReorderMode() {
    setState(() {
      _isReordering = false;
      _reorderingList = const [];
    });
  }

  Future<void> _saveReorder() async {
    if (_isSavingOrder) {
      return;
    }
    setState(() => _isSavingOrder = true);
    try {
      final latestFolders = ref.read(foldersProvider).value;
      final orderedIds = latestFolders == null
          ? _reorderingList.map((f) => f.id).toList(growable: false)
          : filterExistingFolderIds(
              _reorderingList.map((f) => f.id),
              latestFolders,
            );
      final success = await ref
          .read(folderControllerProvider.notifier)
          .reorderFolders(orderedIds);
      if (!mounted || !success) {
        return;
      }
      setState(() {
        _isReordering = false;
        _reorderingList = const [];
      });
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('フォルダの並び順を保存しました。'),
            behavior: SnackBarBehavior.floating,
          ),
        );
    } finally {
      if (mounted) {
        setState(() => _isSavingOrder = false);
      }
    }
  }

  Future<void> _openCreateSheet() async {
    final createdId = await showFolderFormSheet(context);
    if (!mounted || createdId == null) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('フォルダを作成しました。'),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Future<void> _openEditSheet(RecipeFolder folder) async {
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

  Future<void> _confirmAndDelete(RecipeFolder folder, int recipeCount) async {
    final confirmed = await showDeleteFolderDialog(
      context,
      folder: folder,
      recipeCount: recipeCount,
    );
    if (!confirmed || !mounted) {
      return;
    }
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
  }

  @override
  Widget build(BuildContext context) {
    ref.listenFolderError(context);
    final foldersAsync = ref.watch(foldersProvider);
    final folders = foldersAsync.value ?? const <RecipeFolder>[];

    return PopScope(
      canPop: !_isReordering,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isReordering && !_isSavingOrder) {
          _cancelReorderMode();
        }
      },
      child: Scaffold(
        appBar: _isReordering
            ? AppBar(
                leading: IconButton(
                  onPressed: _isSavingOrder ? null : _cancelReorderMode,
                  icon: const Icon(Icons.close_rounded),
                  tooltip: 'キャンセル',
                ),
                title: const Text('並び替え'),
                actions: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: TextButton(
                      onPressed: _isSavingOrder ? null : _saveReorder,
                      child: _isSavingOrder
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('保存'),
                    ),
                  ),
                ],
              )
            : AppBar(
                title: const Text('フォルダ'),
                actions: [
                  if (folders.length >= 2)
                    IconButton(
                      onPressed: () => _enterReorderMode(folders),
                      icon: const Icon(Icons.swap_vert_rounded),
                      tooltip: '並び替え',
                    ),
                ],
              ),
        floatingActionButton: _isReordering
            ? null
            : FloatingActionButton.extended(
                onPressed: _openCreateSheet,
                icon: const Icon(Icons.create_new_folder_outlined),
                label: const Text('フォルダ作成'),
              ),
        body: foldersAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('フォルダ一覧の読み込みに失敗しました。'),
                  const SizedBox(height: 12),
                  FilledButton.tonal(
                    onPressed: () => ref.invalidate(foldersProvider),
                    child: const Text('再読み込み'),
                  ),
                ],
              ),
            ),
          ),
          data: (folderList) {
            if (folderList.isEmpty) {
              return _EmptyFoldersView(onCreate: _openCreateSheet);
            }

            if (_isReordering) {
              return ReorderableListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                itemCount: _reorderingList.length,
                onReorderItem: (oldIndex, newIndex) {
                  setState(() {
                    final next = List<RecipeFolder>.from(_reorderingList);
                    final item = next.removeAt(oldIndex);
                    next.insert(newIndex, item);
                    _reorderingList = next;
                  });
                },
                itemBuilder: (context, index) {
                  final folder = _reorderingList[index];
                  final color = FolderStyle.resolveColor(folder.colorHex);
                  return Consumer(
                    key: ValueKey(folder.id),
                    builder: (context, ref, _) {
                      final count = ref
                          .watch(folderStatsByIdProvider(folder.id))
                          .recipeCount;
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          leading: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              FolderStyle.resolveIcon(folder.iconName),
                              color: color,
                            ),
                          ),
                          title: Text(
                            folder.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text('$count件のレシピ'),
                          trailing: ReorderableDragStartListener(
                            index: index,
                            child: const Icon(Icons.drag_handle_rounded),
                          ),
                        ),
                      );
                    },
                  );
                },
              );
            }

            return GridView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: 0.9,
              ),
              itemCount: folderList.length,
              itemBuilder: (context, index) {
                final folder = folderList[index];
                return Consumer(
                  key: ValueKey(folder.id),
                  builder: (context, ref, _) {
                    final stats = ref.watch(folderStatsByIdProvider(folder.id));
                    return FolderGridCard(
                      folder: folder,
                      stats: stats,
                      onTap: () => context.push(
                        AppRoutes.folderRecipesPath(folder.id),
                      ),
                      onEdit: () => _openEditSheet(folder),
                      onDelete: () =>
                          _confirmAndDelete(folder, stats.recipeCount),
                    );
                  },
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _EmptyFoldersView extends StatelessWidget {
  const _EmptyFoldersView({required this.onCreate});

  final VoidCallback onCreate;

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
                Icons.folder_open_rounded,
                size: 36,
                color: colorScheme.primary,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'まだフォルダがありません',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              '「平日15分」「鶏肉料理」などのフォルダを作って\nお気に入りレシピを整理しましょう。',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
                height: 1.5,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onCreate,
              icon: const Icon(Icons.create_new_folder_outlined),
              label: const Text('最初のフォルダを作成'),
            ),
          ],
        ),
      ),
    );
  }
}
