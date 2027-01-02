import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/features/folders/domain/folder.dart';
import 'package:recipe_pocket/features/folders/domain/folder_style.dart';
import 'package:recipe_pocket/features/folders/presentation/folder_providers.dart';
import 'package:recipe_pocket/features/folders/presentation/widgets/folder_assign_sheet.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_utils.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_providers.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_image_gen_sheet.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';
import 'package:recipe_pocket/features/recipes/presentation/widgets/recipe_rating_stars.dart';

/// 登録済みレシピの内容を確認し、編集・削除へ遷移できる詳細画面。
class RecipeDetailScreen extends ConsumerStatefulWidget {
  const RecipeDetailScreen({super.key, required this.recipeId});

  final String recipeId;

  @override
  ConsumerState<RecipeDetailScreen> createState() => _RecipeDetailScreenState();
}

class _RecipeDetailScreenState extends ConsumerState<RecipeDetailScreen> {
  bool _isDeleting = false;
  bool _isTogglingFavorite = false;

  Future<void> _toggleFavorite(Recipe recipe) async {
    if (_isDeleting || _isTogglingFavorite) {
      return;
    }
    setState(() => _isTogglingFavorite = true);
    try {
      await ref
          .read(recipeControllerProvider.notifier)
          .updateFavorite(
            recipeId: recipe.id,
            isFavorite: !recipe.isFavorite,
          );
    } finally {
      if (mounted) {
        setState(() => _isTogglingFavorite = false);
      }
    }
  }

  Future<void> _confirmAndDelete(Recipe recipe) async {
    if (_isDeleting) {
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('レシピを削除しますか？'),
        content: Text('「${recipe.title}」を削除します。この操作は元に戻せません。'),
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
      final success = await ref
          .read(recipeControllerProvider.notifier)
          .deleteRecipe(recipe.id);
      if (!mounted || !success) {
        return;
      }

      await ref
          .read(recipeImageUpdaterProvider)
          .deleteRecipeImageIfPresent(recipe);
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('レシピを削除しました。'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      context.go(AppRoutes.home);
    } finally {
      if (mounted) {
        setState(() => _isDeleting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listenRecipeError(context);
    ref.listenFolderError(context);
    final recipeAsync = ref.watch(recipeByIdProvider(widget.recipeId));
    final folders = ref.watch(foldersProvider).value ?? const <RecipeFolder>[];

    return recipeAsync.when(
      loading: () => Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      ),
      error: (_, _) => Scaffold(
        appBar: AppBar(title: const Text('レシピ詳細')),
        body: const Center(child: Text('レシピの読み込みに失敗しました。')),
      ),
      data: (recipe) {
        if (recipe == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('レシピ詳細')),
            body: const Center(child: Text('レシピが見つかりませんでした。')),
          );
        }

        final assignedFolders = folders
            .where((folder) => recipe.folderIds.contains(folder.id))
            .toList(growable: false);

        return _RecipeDetailBody(
          recipe: recipe,
          assignedFolders: assignedFolders,
          isDeleting: _isDeleting,
          isTogglingFavorite: _isTogglingFavorite,
          onToggleFavorite: () => _toggleFavorite(recipe),
          onEdit: () => context.push(AppRoutes.recipeEditPath(recipe.id)),
          onDelete: () => _confirmAndDelete(recipe),
          onFolderTap: (folder) =>
              context.push(AppRoutes.folderRecipesPath(folder.id)),
          onAssignFolders: () async {
            final messenger = ScaffoldMessenger.of(context);
            final updated = await showFolderAssignSheet(
              context,
              recipe: recipe,
            );
            if (updated == true && mounted) {
              messenger
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  const SnackBar(
                    content: Text('フォルダ設定を更新しました。'),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
            }
          },
          onGenerateImage: () async {
            final messenger = ScaffoldMessenger.of(context);
            final updated = await showRecipeImageGenSheet(
              context,
              recipe: recipe,
            );
            if (updated == true && mounted) {
              messenger
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  const SnackBar(
                    content: Text('サムネイル画像を更新しました。'),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
            }
          },
        );
      },
    );
  }
}

class _RecipeDetailBody extends StatelessWidget {
  const _RecipeDetailBody({
    required this.recipe,
    required this.assignedFolders,
    required this.isDeleting,
    required this.isTogglingFavorite,
    required this.onToggleFavorite,
    required this.onEdit,
    required this.onDelete,
    required this.onFolderTap,
    required this.onAssignFolders,
    required this.onGenerateImage,
  });

  final Recipe recipe;
  final List<RecipeFolder> assignedFolders;
  final bool isDeleting;
  final bool isTogglingFavorite;
  final VoidCallback onToggleFavorite;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final ValueChanged<RecipeFolder> onFolderTap;
  final VoidCallback onAssignFolders;
  final VoidCallback onGenerateImage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('レシピ詳細'),
        actions: [
          IconButton(
            tooltip: '編集',
            onPressed: isDeleting ? null : onEdit,
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            tooltip: '削除',
            onPressed: isDeleting ? null : onDelete,
            icon: isDeleting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.delete_outline_rounded),
          ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            sliver: SliverList.list(
              children: [
                _buildHeroPlaceholder(colorScheme),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        recipe.title,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: recipe.isFavorite ? 'お気に入り解除' : 'お気に入りに追加',
                      onPressed: (isDeleting || isTogglingFavorite)
                          ? null
                          : onToggleFavorite,
                      icon: Icon(
                        recipe.isFavorite
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        color: recipe.isFavorite
                            ? colorScheme.primary
                            : colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _InfoChip(
                      icon: Icons.people_outline_rounded,
                      label: recipe.formattedServings,
                    ),
                    if (recipe.cookingTimeMinutes != null)
                      _InfoChip(
                        icon: Icons.timer_outlined,
                        label: '${recipe.cookingTimeMinutes}分',
                      ),
                    if (recipe.rating != null)
                      _RatingChip(rating: recipe.rating!),
                    _InfoChip(
                      icon: Icons.source_outlined,
                      label: recipe.sourceType.label,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final folder in assignedFolders)
                      ActionChip(
                        avatar: Icon(
                          FolderStyle.resolveIcon(folder.iconName),
                          size: 16,
                          color: FolderStyle.resolveColor(folder.colorHex),
                        ),
                        label: Text(folder.name),
                        onPressed: isDeleting
                            ? null
                            : () => onFolderTap(folder),
                      ),
                    ActionChip(
                      avatar: Icon(
                        Icons.create_new_folder_outlined,
                        size: 16,
                        color: colorScheme.primary,
                      ),
                      label: Text(
                        assignedFolders.isEmpty ? 'フォルダに追加' : 'フォルダ編集',
                      ),
                      onPressed: isDeleting ? null : onAssignFolders,
                    ),
                  ],
                ),
                if (_hasSourceDetail) ...[
                  const SizedBox(height: 12),
                  Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            recipe.sourceType == RecipeSourceType.web
                                ? Icons.link_rounded
                                : Icons.menu_book_outlined,
                            size: 18,
                            color: colorScheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            // NOTE: 将来 sourceUrl をタップして外部ブラウザで開く機能を追加する際は、
                            // RecipeValidator.validateWebUrl と同様に http / https スキームのみ許可すること。
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '引用元',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                if (recipe.sourceType == RecipeSourceType.web)
                                  SelectableText(
                                    recipe.sourceUrl!,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: colorScheme.primary,
                                    ),
                                  )
                                else
                                  Text(
                                    [
                                      if (recipe.sourceBookTitle != null)
                                        recipe.sourceBookTitle!,
                                      if (recipe.sourceBookPage != null)
                                        recipe.sourceBookPage!,
                                    ].join(' / '),
                                    style: theme.textTheme.bodyMedium,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Text(
                  '材料（${recipe.formattedServings}）',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          if (recipe.ingredients.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverToBoxAdapter(
                child: Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      '材料は登録されていません。',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverList.builder(
                itemCount: recipe.ingredients.length,
                itemBuilder: (context, index) {
                  final ingredient = recipe.ingredients[index];
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              ingredient.name,
                              style: theme.textTheme.bodyLarge,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            ingredient.amount,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            sliver: SliverToBoxAdapter(
              child: Text(
                '調理手順',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          if (recipe.steps.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverToBoxAdapter(
                child: Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      '手順は登録されていません。',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverList.builder(
                itemCount: recipe.steps.length,
                itemBuilder: (context, index) {
                  final step = recipe.steps[index];
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CircleAvatar(
                            radius: 13,
                            backgroundColor: colorScheme.primaryContainer,
                            child: Text(
                              '${step.order}',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colorScheme.primary,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  step.instruction,
                                  style: theme.textTheme.bodyLarge,
                                ),
                                if (step.note != null) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    step.note!,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          if (recipe.tasteMemo != null || recipe.notes != null)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              sliver: SliverToBoxAdapter(
                child: _DetailSection(
                  title: 'メモ',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (recipe.tasteMemo != null) ...[
                        Text('味のメモ・感想', style: theme.textTheme.labelLarge),
                        const SizedBox(height: 4),
                        Text(
                          recipe.tasteMemo!,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ],
                      if (recipe.tasteMemo != null && recipe.notes != null)
                        const SizedBox(height: 12),
                      if (recipe.notes != null) ...[
                        Text('備考', style: theme.textTheme.labelLarge),
                        const SizedBox(height: 4),
                        Text(recipe.notes!, style: theme.textTheme.bodyMedium),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 32)),
        ],
      ),
    );
  }

  bool get _hasSourceDetail {
    if (recipe.sourceType == RecipeSourceType.web) {
      return recipe.sourceUrl != null && recipe.sourceUrl!.isNotEmpty;
    }
    if (recipe.sourceType == RecipeSourceType.book) {
      return recipe.sourceBookTitle != null || recipe.sourceBookPage != null;
    }
    return false;
  }

  Widget _buildHeroPlaceholder(ColorScheme colorScheme) {
    final hasImage = isSafeImageUrl(recipe.imageUrl);
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: SizedBox(
        height: 210,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (hasImage)
              CachedNetworkImage(
                imageUrl: recipe.imageUrl!,
                fit: BoxFit.cover,
                memCacheWidth: 1024,
                placeholder: (_, _) => _buildPlaceholderContent(colorScheme),
                errorWidget: (_, _, _) => _buildPlaceholderContent(colorScheme),
              )
            else
              _buildPlaceholderContent(colorScheme),
            Positioned(
              right: 12,
              bottom: 12,
              child: FilledButton.tonalIcon(
                onPressed: isDeleting ? null : onGenerateImage,
                icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                label: Text(hasImage ? 'サムネ再生成' : 'AI画像生成'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlaceholderContent(ColorScheme colorScheme) {
    return Container(
      color: colorScheme.primaryContainer.withValues(alpha: 0.55),
      child: Center(
        child: Icon(
          Icons.restaurant_menu_rounded,
          size: 56,
          color: colorScheme.primary.withValues(alpha: 0.8),
        ),
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: colorScheme.primary),
          const SizedBox(width: 4),
          Text(label),
        ],
      ),
    );
  }
}

class _RatingChip extends StatelessWidget {
  const _RatingChip({required this.rating});

  final double rating;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(999),
      ),
      child: RecipeRatingStars(rating: rating, size: 16, showEmptyStars: true),
    );
  }
}

class _DetailSection extends StatelessWidget {
  const _DetailSection({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            child,
          ],
        ),
      ),
    );
  }
}
