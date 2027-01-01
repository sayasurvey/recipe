import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/auth/domain/app_user.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';

/// 仕様書 4.2 準拠の設定画面。
///
/// ログイン中の Google アカウント情報、今月の AI 利用回数サマリー、
/// ログアウト、アカウント削除（退会）、利用規約・免責事項を表示する。
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final firebaseUser = ref.watch(authStateChangesProvider).value;
    final appUserAsync = ref.watch(currentAppUserProvider);
    final isProcessing = ref.watch(authControllerProvider).isLoading;

    ref.listenAuthError(context);

    final usage =
        appUserAsync.value?.monthlyAiUsage.forCurrentMonth() ??
        MonthlyAiUsage.currentEmpty();
    final displayName = resolveUserDisplayName(firebaseUser);
    final email = firebaseUser?.email ?? '';
    final photoUrl = firebaseUser?.photoURL;

    return Scaffold(
      appBar: AppBar(
        title: const Text('設定'),
      ),
      body: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _AccountInfoCard(
                displayName: displayName,
                email: email,
                photoUrl: photoUrl,
              ),
              const SizedBox(height: 16),
              _AiUsageCard(usage: usage),
              const SizedBox(height: 16),
              _AccountActionsCard(
                isProcessing: isProcessing,
                onSignOut: () => _confirmSignOut(context, ref),
                onDeleteAccount: () => _confirmDeleteAccount(context, ref),
              ),
              const SizedBox(height: 16),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.info_outline_rounded),
                  title: const Text('利用規約・免責事項'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _showDisclaimerDialog(context),
                ),
              ),
            ],
          ),
          if (isProcessing)
            ColoredBox(
              color: colorScheme.scrim.withValues(alpha: 0.2),
              child: const Center(
                child: CircularProgressIndicator(),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _confirmSignOut(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('ログアウトしますか？'),
        content: const Text('再ログインすれば、保存されたレシピは引き続き利用できます。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: Size.zero,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('ログアウト'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await ref.read(authControllerProvider.notifier).signOut();
    }
  }

  Future<void> _confirmDeleteAccount(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('アカウントを削除しますか？'),
        content: const Text(
          'この操作は取り消せません。\n'
          '保存されたすべてのレシピ・フォルダ・アカウント情報が完全に削除されます。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              minimumSize: Size.zero,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('削除する'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await ref.read(authControllerProvider.notifier).deleteAccount();
    }
  }

  void _showDisclaimerDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('利用規約・免責事項'),
        content: const Text(
          '・本アプリに取り込んだレシピは個人の私的利用を目的としています。\n'
          '・AIにより算出される栄養素は材料からの推定値であり、実際の栄養成分とは異なる場合があります。\n'
          '・生成された料理画像はイメージです。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('閉じる'),
          ),
        ],
      ),
    );
  }
}

/// ログイン中の Google アカウント情報カード。
class _AccountInfoCard extends StatelessWidget {
  const _AccountInfoCard({
    required this.displayName,
    required this.email,
    required this.photoUrl,
  });

  final String displayName;
  final String email;
  final String? photoUrl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasPhoto = photoUrl != null && photoUrl!.isNotEmpty;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            CircleAvatar(
              radius: 28,
              backgroundColor: colorScheme.primaryContainer,
              foregroundImage: hasPhoto ? NetworkImage(photoUrl!) : null,
              onForegroundImageError: hasPhoto
                  ? (exception, stackTrace) {
                      if (kDebugMode) {
                        debugPrint('Profile image load failed: $exception');
                      }
                    }
                  : null,
              child: Icon(
                Icons.person_rounded,
                size: 30,
                color: colorScheme.primary,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    displayName,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (email.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      email,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    'Google アカウントで同期中',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colorScheme.primary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 今月の AI 利用回数サマリーカード。
class _AiUsageCard extends StatelessWidget {
  const _AiUsageCard({required this.usage});

  final MonthlyAiUsage usage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.auto_awesome_rounded,
                  size: 20,
                  color: colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  '今月の AI 利用回数（${usage.yearMonth}）',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _UsageMetric(label: 'レシピ抽出', count: usage.extractCount),
                _UsageMetric(label: '画像生成', count: usage.imageGenCount),
                _UsageMetric(label: '栄養計算', count: usage.nutritionCount),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// ログアウト・アカウント削除操作カード。
class _AccountActionsCard extends StatelessWidget {
  const _AccountActionsCard({
    required this.isProcessing,
    required this.onSignOut,
    required this.onDeleteAccount,
  });

  final bool isProcessing;
  final VoidCallback onSignOut;
  final VoidCallback onDeleteAccount;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      child: Column(
        children: [
          ListTile(
            leading: const Icon(Icons.logout_rounded),
            title: const Text('ログアウト'),
            onTap: isProcessing ? null : onSignOut,
          ),
          const Divider(height: 1),
          ListTile(
            leading: Icon(
              Icons.delete_forever_rounded,
              color: colorScheme.error,
            ),
            title: Text(
              'アカウント削除（退会）',
              style: TextStyle(color: colorScheme.error),
            ),
            subtitle: const Text('保存されたレシピ・フォルダもすべて削除されます'),
            onTap: isProcessing ? null : onDeleteAccount,
          ),
        ],
      ),
    );
  }
}

class _UsageMetric extends StatelessWidget {
  const _UsageMetric({
    required this.label,
    required this.count,
  });

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Text(
          '$count',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.bold,
            color: theme.colorScheme.primary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
