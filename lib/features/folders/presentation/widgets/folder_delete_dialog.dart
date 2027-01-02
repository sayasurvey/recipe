import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/folders/domain/folder.dart';

/// フォルダ安全削除の確認ダイアログを表示する。
///
/// 削除を実行する場合は `true` を返す。
Future<bool> showDeleteFolderDialog(
  BuildContext context, {
  required RecipeFolder folder,
  required int recipeCount,
}) async {
  final detailText = recipeCount > 0
      ? '「${folder.name}」を削除します。\n中の$recipeCount件のレシピは削除されず、「すべて」に残ります。'
      : '「${folder.name}」を削除します。この操作は元に戻せません。';

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('フォルダを削除しますか？'),
      content: Text(detailText),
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
  return confirmed == true;
}
