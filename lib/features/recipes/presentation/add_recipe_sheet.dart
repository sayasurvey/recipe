import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/router/app_router.dart';

/// レシピ登録方法（手動 / URL / 写真・レシピ本）を選択するボトムシート。
Future<void> showAddRecipeSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (sheetContext) => const _AddRecipeSheetBody(),
  );
}

class _AddRecipeSheetBody extends StatelessWidget {
  const _AddRecipeSheetBody();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'レシピを追加',
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '登録方法を選んでください。',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          _AddMethodTile(
            icon: Icons.edit_note_rounded,
            title: '手動で入力',
            subtitle: 'レシピ名・材料・手順をフォームから登録',
            enabled: true,
            onTap: () {
              final router = GoRouter.of(context);
              Navigator.of(context).pop();
              router.push(AppRoutes.recipeCreate);
            },
          ),
          const SizedBox(height: 10),
          _AddMethodTile(
            icon: Icons.link_rounded,
            title: 'URLから取り込み',
            subtitle: 'レシピサイトのURLからAIで自動抽出（Phase 3 予定）',
            enabled: false,
            badgeLabel: '準備中',
          ),
          const SizedBox(height: 10),
          _AddMethodTile(
            icon: Icons.camera_alt_outlined,
            title: '写真・レシピ本から取り込み',
            subtitle: 'カメラや写真からAIで材料・手順・サムネを作成',
            enabled: true,
            onTap: () {
              final router = GoRouter.of(context);
              Navigator.of(context).pop();
              router.push(AppRoutes.recipeBookImport);
            },
          ),
        ],
      ),
    );
  }
}

class _AddMethodTile extends StatelessWidget {
  const _AddMethodTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.enabled,
    this.badgeLabel,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool enabled;
  final String? badgeLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        enabled: enabled,
        onTap: onTap,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        leading: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: enabled
                ? colorScheme.primaryContainer
                : colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(
            icon,
            color: enabled ? colorScheme.primary : colorScheme.outline,
          ),
        ),
        title: Row(
          children: [
            Flexible(
              child: Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (badgeLabel != null) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  badgeLabel!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ],
        ),
        subtitle: Text(subtitle),
        trailing: enabled
            ? Icon(
                Icons.chevron_right_rounded,
                color: colorScheme.onSurfaceVariant,
              )
            : null,
      ),
    );
  }
}
