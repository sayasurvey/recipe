import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe_validator.dart';
import 'package:recipe_pocket/features/recipes/presentation/widgets/recipe_form_widgets.dart';

/// レシピフォームの基本情報セクション（レシピ名・基準人数・調理時間）。
class RecipeBasicInfoSection extends StatelessWidget {
  const RecipeBasicInfoSection({
    super.key,
    required this.titleController,
    required this.servingsController,
    required this.cookingTimeController,
  });

  final TextEditingController titleController;
  final TextEditingController servingsController;
  final TextEditingController cookingTimeController;

  @override
  Widget build(BuildContext context) {
    return RecipeFormSectionCard(
      title: '基本情報',
      icon: Icons.restaurant_menu_rounded,
      child: Column(
        children: [
          TextFormField(
            controller: titleController,
            textInputAction: TextInputAction.next,
            maxLength: Recipe.maxTitleLength,
            decoration: const InputDecoration(
              labelText: 'レシピ名 *',
              hintText: '例: 鶏むね肉のしっとりネギ塩だれ',
              border: OutlineInputBorder(),
            ),
            validator: RecipeValidator.validateTitle,
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextFormField(
                  controller: servingsController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(
                      RegExp(r'^\d*\.?\d{0,2}'),
                    ),
                  ],
                  decoration: const InputDecoration(
                    labelText: '基準人数 *',
                    suffixText: '人前',
                    border: OutlineInputBorder(),
                  ),
                  validator: RecipeValidator.validateServingsText,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  controller: cookingTimeController,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                    labelText: '調理時間',
                    hintText: '例: 15',
                    suffixText: '分',
                    border: OutlineInputBorder(),
                  ),
                  validator: RecipeValidator.validateCookingTimeText,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// レシピフォームの引用元情報セクション。
///
/// [sourceTypeListenable] の変更時のみこのセクション内を再ビルドする。
/// 種別を切り替えても各テキストフィールドの入力値は保持され（誤操作時の再入力を防ぐため）、
/// 保存時のみ `sourceType` に応じて不要項目が `null` として書き込まれる。
class RecipeSourceSection extends StatelessWidget {
  const RecipeSourceSection({
    super.key,
    required this.sourceTypeListenable,
    required this.onSourceTypeChanged,
    required this.sourceUrlController,
    required this.sourceBookTitleController,
    required this.sourceBookPageController,
  });

  final ValueListenable<RecipeSourceType> sourceTypeListenable;
  final ValueChanged<RecipeSourceType> onSourceTypeChanged;
  final TextEditingController sourceUrlController;
  final TextEditingController sourceBookTitleController;
  final TextEditingController sourceBookPageController;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<RecipeSourceType>(
      valueListenable: sourceTypeListenable,
      builder: (context, sourceType, _) {
        return RecipeFormSectionCard(
          title: '引用元情報',
          icon: Icons.menu_book_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SegmentedButton<RecipeSourceType>(
                segments: [
                  for (final type in RecipeSourceType.values)
                    ButtonSegment<RecipeSourceType>(
                      value: type,
                      label: Text(type.label),
                    ),
                ],
                selected: {sourceType},
                onSelectionChanged: (selection) {
                  onSourceTypeChanged(selection.first);
                },
              ),
              if (sourceType == RecipeSourceType.web) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: sourceUrlController,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'レシピURL',
                    hintText: 'https://example.com/recipe/...',
                    border: OutlineInputBorder(),
                  ),
                  validator: RecipeValidator.validateWebUrl,
                ),
              ] else if (sourceType == RecipeSourceType.book) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: sourceBookTitleController,
                  maxLength: Recipe.maxBookTitleLength,
                  decoration: const InputDecoration(
                    labelText: '書籍名',
                    hintText: '例: 毎日の定番ごはん',
                    border: OutlineInputBorder(),
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: sourceBookPageController,
                  maxLength: Recipe.maxBookPageLength,
                  decoration: const InputDecoration(
                    labelText: 'ページ番号',
                    hintText: '例: p.42',
                    border: OutlineInputBorder(),
                    counterText: '',
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// レシピフォームの評価・メモセクション。
///
/// [ratingListenable] の変更時のみ星評価行を再ビルドする。
class RecipeMemoAndRatingSection extends StatelessWidget {
  const RecipeMemoAndRatingSection({
    super.key,
    required this.ratingListenable,
    required this.onRatingChanged,
    required this.tasteMemoController,
    required this.notesController,
  });

  final ValueListenable<double?> ratingListenable;
  final ValueChanged<double?> onRatingChanged;
  final TextEditingController tasteMemoController;
  final TextEditingController notesController;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return RecipeFormSectionCard(
      title: '評価・メモ',
      icon: Icons.star_outline_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('評価（任意）', style: theme.textTheme.labelLarge),
          const SizedBox(height: 4),
          ValueListenableBuilder<double?>(
            valueListenable: ratingListenable,
            builder: (context, rating, _) {
              return Row(
                children: [
                  for (var star = 1; star <= 5; star++)
                    IconButton(
                      tooltip: '星$star',
                      onPressed: () {
                        onRatingChanged(
                          rating == star.toDouble() ? null : star.toDouble(),
                        );
                      },
                      icon: Icon(
                        (rating ?? 0) >= star
                            ? Icons.star_rounded
                            : Icons.star_border_rounded,
                        color: (rating ?? 0) >= star
                            ? Colors.amber.shade700
                            : colorScheme.outline,
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: tasteMemoController,
            maxLines: 3,
            maxLength: Recipe.maxTasteMemoLength,
            decoration: const InputDecoration(
              labelText: '味のメモ・感想',
              hintText: '例: 少し甘めだったので次は砂糖を控えめにする',
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
              counterText: '',
            ),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: notesController,
            maxLines: 3,
            maxLength: Recipe.maxNotesLength,
            decoration: const InputDecoration(
              labelText: '備考（アレンジ・日持ちなど）',
              hintText: '例: お弁当用ならニンニク抜きにする',
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
              counterText: '',
            ),
          ),
        ],
      ),
    );
  }
}
