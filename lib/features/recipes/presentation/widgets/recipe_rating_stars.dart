import 'package:material_ui/material_ui.dart';

/// レシピ評価を星アイコンで表示する共通ウィジェット。
///
/// [showEmptyStars] が `true` の場合は5つの星すべてを描画し、
/// `false` の場合は評価値分の塗りつぶし星のみを描画する。
class RecipeRatingStars extends StatelessWidget {
  const RecipeRatingStars({
    super.key,
    required this.rating,
    this.size = 14,
    this.showEmptyStars = false,
  });

  final double rating;
  final double size;
  final bool showEmptyStars;

  @override
  Widget build(BuildContext context) {
    final filledStars = rating.round().clamp(0, 5);
    final totalStars = showEmptyStars ? 5 : filledStars;
    final colorScheme = Theme.of(context).colorScheme;

    return Semantics(
      label: '評価 $filledStars',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var star = 1; star <= totalStars; star++)
            Icon(
              star <= filledStars
                  ? Icons.star_rounded
                  : Icons.star_border_rounded,
              size: size,
              color: star <= filledStars
                  ? Colors.amber.shade700
                  : colorScheme.outline,
            ),
        ],
      ),
    );
  }
}
