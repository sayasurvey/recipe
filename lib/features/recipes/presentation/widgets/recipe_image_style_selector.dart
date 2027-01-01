import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';

/// AI 画像生成のスタイル選択と追加指示入力をまとめた共通ウィジェット。
class RecipeImageStyleSelector extends StatelessWidget {
  const RecipeImageStyleSelector({
    super.key,
    required this.selectedStyle,
    required this.onStyleChanged,
    required this.customPromptController,
    required this.enabled,
    this.customPromptLabel = '追加の指示（任意）',
    this.customPromptHint = '例: 白いお皿に盛り付け、自然光で撮影',
  });

  final RecipeImageStyle selectedStyle;
  final ValueChanged<RecipeImageStyle> onStyleChanged;
  final TextEditingController customPromptController;
  final bool enabled;
  final String customPromptLabel;
  final String customPromptHint;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final style in RecipeImageStyle.values)
              ChoiceChip(
                label: Text(style.label),
                selected: selectedStyle == style,
                onSelected: enabled ? (_) => onStyleChanged(style) : null,
              ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: customPromptController,
          enabled: enabled,
          maxLength: AiConfig.maxCustomPromptLength,
          decoration: InputDecoration(
            labelText: customPromptLabel,
            hintText: customPromptHint,
            border: const OutlineInputBorder(),
          ),
        ),
      ],
    );
  }
}
