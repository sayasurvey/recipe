import 'package:material_ui/material_ui.dart';

/// フォルダ操作メニュー（編集・削除）で選択された種別。
enum FolderAction {
  edit,
  delete,
}

/// フォルダカードやフォルダ詳細画面の [PopupMenuButton] で共有する項目リスト。
List<PopupMenuEntry<FolderAction>> buildFolderActionMenuItems(
  BuildContext context, {
  String editLabel = '編集',
  String deleteLabel = '削除',
}) {
  final errorColor = Theme.of(context).colorScheme.error;
  return [
    PopupMenuItem(
      value: FolderAction.edit,
      child: Row(
        children: [
          const Icon(Icons.edit_outlined, size: 18),
          const SizedBox(width: 8),
          Text(editLabel),
        ],
      ),
    ),
    PopupMenuItem(
      value: FolderAction.delete,
      child: Row(
        children: [
          Icon(
            Icons.delete_outline_rounded,
            size: 18,
            color: errorColor,
          ),
          const SizedBox(width: 8),
          Text(
            deleteLabel,
            style: TextStyle(color: errorColor),
          ),
        ],
      ),
    ),
  ];
}
