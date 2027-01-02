import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/folders/domain/folder_style.dart';
import 'package:recipe_pocket/features/folders/presentation/folder_providers.dart';
import 'package:recipe_pocket/features/folders/presentation/widgets/folder_form_sheet.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';

/// レシピの所属フォルダを選択・保存するボトムシートを表示する。
///
/// 保存成功時は `true` を返す。
Future<bool?> showFolderAssignSheet(
  BuildContext context, {
  required Recipe recipe,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => _FolderAssignSheet(recipe: recipe),
  );
}

class _FolderAssignSheet extends ConsumerStatefulWidget {
  const _FolderAssignSheet({required this.recipe});

  final Recipe recipe;

  @override
  ConsumerState<_FolderAssignSheet> createState() => _FolderAssignSheetState();
}

class _FolderAssignSheetState extends ConsumerState<_FolderAssignSheet> {
  late final Set<String> _selectedFolderIds;
  final Set<String> _justCreatedFolderIds = <String>{};
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _selectedFolderIds = Set<String>.from(widget.recipe.folderIds);
  }

  Future<void> _createAndSelectFolder() async {
    final createdId = await showFolderFormSheet(context);
    if (!mounted || createdId == null) {
      return;
    }
    setState(() {
      _justCreatedFolderIds.add(createdId);
      _selectedFolderIds.add(createdId);
    });
  }

  Future<void> _save() async {
    if (_isSaving) {
      return;
    }
    final foldersAsync = ref.read(foldersProvider);
    final folders = foldersAsync.value;
    if (folders == null) {
      return;
    }
    setState(() => _isSaving = true);
    try {
      final nextIds = filterExistingFolderIds(
        _selectedFolderIds,
        folders,
        preserveIds: _justCreatedFolderIds,
      );

      final success = await ref
          .read(folderControllerProvider.notifier)
          .updateRecipeFolders(
            recipeId: widget.recipe.id,
            folderIds: nextIds,
          );
      if (!mounted || !success) {
        return;
      }
      Navigator.of(context).pop(true);
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final foldersAsync = ref.watch(foldersProvider);

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.72,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'フォルダ設定',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: _isSaving ? null : _createAndSelectFolder,
                  icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                  label: const Text('新規作成'),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '「${widget.recipe.title}」を複数のフォルダに追加できます。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 12),
            Flexible(
              child: foldersAsync.when(
                loading: () => const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: CircularProgressIndicator(),
                  ),
                ),
                error: (_, _) => const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('フォルダ一覧の読み込みに失敗しました。'),
                  ),
                ),
                data: (folders) {
                  if (folders.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.folder_open_rounded,
                            size: 44,
                            color: colorScheme.outline,
                          ),
                          const SizedBox(height: 10),
                          const Text('まだフォルダがありません。'),
                          const SizedBox(height: 6),
                          Text(
                            '右上の「新規作成」からフォルダを作成できます。',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    );
                  }
                  return ListView.builder(
                    shrinkWrap: true,
                    itemCount: folders.length,
                    itemBuilder: (context, index) {
                      final folder = folders[index];
                      final color = FolderStyle.resolveColor(folder.colorHex);
                      final isSelected = _selectedFolderIds.contains(folder.id);
                      return CheckboxListTile(
                        value: isSelected,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 4,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        secondary: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            FolderStyle.resolveIcon(folder.iconName),
                            color: color,
                            size: 20,
                          ),
                        ),
                        title: Text(
                          folder.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onChanged: _isSaving
                            ? null
                            : (checked) {
                                setState(() {
                                  if (checked == true) {
                                    _selectedFolderIds.add(folder.id);
                                  } else {
                                    _selectedFolderIds.remove(folder.id);
                                  }
                                });
                              },
                      );
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: (_isSaving || !foldersAsync.hasValue) ? null : _save,
              child: _isSaving
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colorScheme.onPrimary,
                      ),
                    )
                  : const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }
}
