import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/folders/domain/folder.dart';
import 'package:recipe_pocket/features/folders/domain/folder_style.dart';
import 'package:recipe_pocket/features/folders/presentation/folder_providers.dart';

/// フォルダ一覧画面の2列グリッドに表示するクックブック風フォルダカード。
class FolderGridCard extends StatelessWidget {
  const FolderGridCard({
    super.key,
    required this.folder,
    required this.stats,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
  });

  final RecipeFolder folder;
  final FolderStats stats;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final accentColor = FolderStyle.resolveColor(folder.colorHex);
    final coverImages = stats.coverImageUrls;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colorScheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _FolderCoverCollage(
                    imageUrls: coverImages,
                    accentColor: accentColor,
                    iconData: FolderStyle.resolveIcon(folder.iconName),
                  ),
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Material(
                      color: colorScheme.surface.withValues(alpha: 0.88),
                      shape: const CircleBorder(),
                      child: PopupMenuButton<String>(
                        tooltip: 'フォルダ操作',
                        iconSize: 18,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                        onSelected: (value) {
                          if (value == 'edit') {
                            onEdit();
                          } else if (value == 'delete') {
                            onDelete();
                          }
                        },
                        itemBuilder: (context) => [
                          const PopupMenuItem(
                            value: 'edit',
                            child: Row(
                              children: [
                                Icon(Icons.edit_outlined, size: 18),
                                SizedBox(width: 8),
                                Text('編集'),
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
                                  color: colorScheme.error,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '削除',
                                  style: TextStyle(color: colorScheme.error),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: accentColor.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      FolderStyle.resolveIcon(folder.iconName),
                      size: 16,
                      color: accentColor,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          folder.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          '${stats.recipeCount}件のレシピ',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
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

/// 所属レシピの画像（0枚〜4枚）に応じたコラージュカバー。
class _FolderCoverCollage extends StatelessWidget {
  const _FolderCoverCollage({
    required this.imageUrls,
    required this.accentColor,
    required this.iconData,
  });

  final List<String> imageUrls;
  final Color accentColor;
  final IconData iconData;

  @override
  Widget build(BuildContext context) {
    if (imageUrls.isEmpty) {
      return Container(
        color: accentColor.withValues(alpha: 0.14),
        child: Center(
          child: Icon(
            iconData,
            size: 46,
            color: accentColor.withValues(alpha: 0.8),
          ),
        ),
      );
    }

    if (imageUrls.length == 1) {
      return _CoverImageTile(
        imageUrl: imageUrls.first,
        accentColor: accentColor,
        iconData: iconData,
      );
    }

    if (imageUrls.length == 2 || imageUrls.length == 3) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _CoverImageTile(
              imageUrl: imageUrls[0],
              accentColor: accentColor,
              iconData: iconData,
            ),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: imageUrls.length == 2
                ? _CoverImageTile(
                    imageUrl: imageUrls[1],
                    accentColor: accentColor,
                    iconData: iconData,
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _CoverImageTile(
                          imageUrl: imageUrls[1],
                          accentColor: accentColor,
                          iconData: iconData,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Expanded(
                        child: _CoverImageTile(
                          imageUrl: imageUrls[2],
                          accentColor: accentColor,
                          iconData: iconData,
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      );
    }

    return Column(
      children: [
        Expanded(
          child: Row(
            children: [
              Expanded(
                child: _CoverImageTile(
                  imageUrl: imageUrls[0],
                  accentColor: accentColor,
                  iconData: iconData,
                ),
              ),
              const SizedBox(width: 2),
              Expanded(
                child: _CoverImageTile(
                  imageUrl: imageUrls[1],
                  accentColor: accentColor,
                  iconData: iconData,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 2),
        Expanded(
          child: Row(
            children: [
              Expanded(
                child: _CoverImageTile(
                  imageUrl: imageUrls[2],
                  accentColor: accentColor,
                  iconData: iconData,
                ),
              ),
              const SizedBox(width: 2),
              Expanded(
                child: _CoverImageTile(
                  imageUrl: imageUrls[3],
                  accentColor: accentColor,
                  iconData: iconData,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CoverImageTile extends StatelessWidget {
  const _CoverImageTile({
    required this.imageUrl,
    required this.accentColor,
    required this.iconData,
  });

  final String imageUrl;
  final Color accentColor;
  final IconData iconData;

  @override
  Widget build(BuildContext context) {
    return CachedNetworkImage(
      imageUrl: imageUrl,
      fit: BoxFit.cover,
      memCacheWidth: 320,
      placeholder: (_, _) => Container(color: accentColor.withValues(alpha: 0.12)),
      errorWidget: (_, _, _) => Container(
        color: accentColor.withValues(alpha: 0.14),
        child: Icon(iconData, size: 22, color: accentColor.withValues(alpha: 0.6)),
      ),
    );
  }
}
