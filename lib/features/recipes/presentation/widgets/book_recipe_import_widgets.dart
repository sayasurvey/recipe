import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_service.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_utils.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_import_helpers.dart';

/// レシピ本写真の追加・プレビュー・削除セクション。
class BookPhotoSelectionSection extends StatelessWidget {
  const BookPhotoSelectionSection({
    super.key,
    required this.photos,
    required this.isBusy,
    required this.onCapture,
    required this.onPickGallery,
    required this.onRemovePhoto,
  });

  final List<RecipePhotoInput> photos;
  final bool isBusy;
  final VoidCallback onCapture;
  final VoidCallback onPickGallery;
  final ValueChanged<int> onRemovePhoto;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '1. レシピ本の写真を追加',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '1ページに複数レシピが載っている写真も自動で分けて読み取れます（最大${AiConfig.maxBookPhotosPerRequest}枚）。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: isBusy ? null : onCapture,
                    icon: const Icon(Icons.camera_alt_outlined),
                    label: const Text('カメラで撮影'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: isBusy ? null : onPickGallery,
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('写真を選択'),
                  ),
                ),
              ],
            ),
            if (photos.isNotEmpty) ...[
              const SizedBox(height: 12),
              SizedBox(
                height: 112,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: photos.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (context, index) {
                    return Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Image.memory(
                            photos[index].bytes,
                            width: 88,
                            height: 112,
                            fit: BoxFit.cover,
                            cacheWidth: 264,
                            gaplessPlayback: true,
                          ),
                        ),
                        Positioned(
                          top: 4,
                          right: 4,
                          child: IconButton.filledTonal(
                            style: IconButton.styleFrom(
                              minimumSize: const Size(28, 28),
                              padding: EdgeInsets.zero,
                              visualDensity: VisualDensity.compact,
                            ),
                            tooltip: '写真を削除',
                            onPressed: isBusy ? null : () => onRemovePhoto(index),
                            icon: const Icon(Icons.close_rounded, size: 16),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 抽出済みレシピ1件分のプレビューカード。
class ExtractedRecipeCard extends StatelessWidget {
  const ExtractedRecipeCard({
    super.key,
    required this.candidate,
    required this.isBusy,
    required this.onToggleSelected,
    required this.onGenerateImage,
    required this.onEditInForm,
    this.showSelectionCheckbox = true,
    this.fallbackImageUrl,
  });

  final ExtractedCandidateState candidate;
  final bool isBusy;
  final ValueChanged<bool> onToggleSelected;
  final VoidCallback onGenerateImage;
  final VoidCallback onEditInForm;
  final bool showSelectionCheckbox;

  /// AI サムネ未生成時に表示する外部画像 URL（料理画像や動画サムネなど）。
  final String? fallbackImageUrl;

  Widget _buildPlaceholderIcon(ColorScheme colorScheme) {
    return Container(
      color: colorScheme.primaryContainer.withValues(alpha: 0.45),
      child: Icon(
        Icons.restaurant_menu_rounded,
        color: colorScheme.primary.withValues(alpha: 0.7),
      ),
    );
  }

  Widget _buildThumbnail(ColorScheme colorScheme) {
    if (candidate.isGeneratingImage) {
      return Container(
        color: colorScheme.surfaceContainerHighest,
        child: const Center(
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (candidate.thumbnail != null) {
      return Image.memory(
        candidate.thumbnail!.bytes,
        fit: BoxFit.cover,
        cacheWidth: 252,
        gaplessPlayback: true,
      );
    }
    if (isSafeImageUrl(fallbackImageUrl)) {
      return CachedNetworkImage(
        imageUrl: fallbackImageUrl!,
        fit: BoxFit.cover,
        memCacheWidth: 252,
        placeholder: (_, _) => _buildPlaceholderIcon(colorScheme),
        errorWidget: (_, _, _) => _buildPlaceholderIcon(colorScheme),
      );
    }
    return _buildPlaceholderIcon(colorScheme);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final recipe = candidate.extracted.recipe;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showSelectionCheckbox)
                  Checkbox(
                    value: candidate.selected,
                    onChanged: isBusy || candidate.isSaved
                        ? null
                        : (value) => onToggleSelected(value ?? false),
                  ),
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 84,
                    height: 84,
                    child: _buildThumbnail(colorScheme),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        recipe.title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        [
                          recipe.formattedServings,
                          if (recipe.cookingTimeMinutes != null)
                            '${recipe.cookingTimeMinutes}分',
                          '材料${recipe.ingredients.length}件',
                          '手順${recipe.steps.length}件',
                        ].join(' ・ '),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      if (recipe.sourceBookPage != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          'P.${recipe.sourceBookPage}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                      if (candidate.isSaved) ...[
                        const SizedBox(height: 4),
                        Text(
                          '登録済み',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colorScheme.primary,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (recipe.sourceType == RecipeSourceType.web &&
                recipe.sourceUrl != null &&
                recipe.sourceUrl!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.55,
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.link_rounded,
                      size: 16,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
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
                          SelectableText(
                            recipe.sourceUrl!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (candidate.extracted.description != null) ...[
              const SizedBox(height: 8),
              Text(
                candidate.extracted.description!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (candidate.imageError != null) ...[
              const SizedBox(height: 8),
              Text(
                candidate.imageError!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 8),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('材料・手順を確認'),
              children: [
                if (recipe.ingredients.isNotEmpty) ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '材料',
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  for (final ing in recipe.ingredients)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          Expanded(child: Text(ing.name)),
                          Text(ing.amount),
                        ],
                      ),
                    ),
                  const SizedBox(height: 10),
                ],
                if (recipe.steps.isNotEmpty) ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '手順',
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  for (final step in recipe.steps)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${step.order}. ',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          Expanded(
                            child: Text(
                              step.note != null
                                  ? '[${step.note}] ${step.instruction}'
                                  : step.instruction,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                if (recipe.notes != null && recipe.notes!.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '備考',
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(recipe.notes!),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed:
                      isBusy || candidate.isGeneratingImage || candidate.isSaved
                      ? null
                      : onGenerateImage,
                  icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                  label: Text(
                    candidate.thumbnail == null ? 'サムネを生成' : 'サムネを再生成',
                  ),
                ),
                TextButton.icon(
                  onPressed: isBusy || candidate.isSaved ? null : onEditInForm,
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('フォームで編集'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
