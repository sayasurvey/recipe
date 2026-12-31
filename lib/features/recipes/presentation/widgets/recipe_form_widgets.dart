import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';

/// フォーム内で材料1行分の入力コントローラと一意なローカルキーを保持するクラス。
class IngredientFormItem {
  IngredientFormItem({
    required this.keyId,
    required this.id,
    String name = '',
    String amount = '',
  }) : nameController = TextEditingController(text: name),
       amountController = TextEditingController(text: amount);

  factory IngredientFormItem.fromIngredient(
    Ingredient ingredient, {
    required String keyId,
  }) {
    return IngredientFormItem(
      keyId: keyId,
      id: ingredient.id,
      name: ingredient.name,
      amount: ingredient.amount,
    );
  }

  /// `SliverReorderableList` の `ValueKey` 用ローカル専用キー。
  final String keyId;

  /// Firestore に保存する材料ID。
  final String id;
  final TextEditingController nameController;
  final TextEditingController amountController;

  bool get isCompletelyEmpty =>
      nameController.text.trim().isEmpty &&
      amountController.text.trim().isEmpty;

  Ingredient toIngredient() {
    return Ingredient(
      id: id,
      name: nameController.text.trim(),
      amount: amountController.text.trim(),
    );
  }

  void dispose() {
    nameController.dispose();
    amountController.dispose();
  }
}

/// フォーム内で調理手順1ステップ分の入力コントローラと一意なローカルキーを保持するクラス。
class StepFormItem {
  StepFormItem({
    required this.keyId,
    String instruction = '',
    String note = '',
  }) : instructionController = TextEditingController(text: instruction),
       noteController = TextEditingController(text: note);

  factory StepFormItem.fromStep(RecipeStep step, {required String keyId}) {
    return StepFormItem(
      keyId: keyId,
      instruction: step.instruction,
      note: step.note ?? '',
    );
  }

  /// `SliverReorderableList` の `ValueKey` 用ローカル専用キー。
  final String keyId;
  final TextEditingController instructionController;
  final TextEditingController noteController;

  bool get isCompletelyEmpty =>
      instructionController.text.trim().isEmpty &&
      noteController.text.trim().isEmpty;

  RecipeStep toStep(int order) {
    return RecipeStep(
      order: order,
      instruction: instructionController.text.trim(),
      note: noteController.text.trim(),
    );
  }

  void dispose() {
    instructionController.dispose();
    noteController.dispose();
  }
}

/// レシピフォーム画面の各入力セクションを囲むカード。
class RecipeFormSectionCard extends StatelessWidget {
  const RecipeFormSectionCard({
    super.key,
    required this.title,
    required this.icon,
    required this.child,
    this.trailing,
  });

  final String title;
  final IconData icon;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 20, color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}

/// Sliver 構成のセクション先頭ヘッダー（材料・手順など）。
class RecipeFormSectionHeader extends StatelessWidget {
  const RecipeFormSectionHeader({
    super.key,
    required this.title,
    required this.icon,
    this.trailing,
  });

  final String title;
  final IconData icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Row(
        children: [
          Icon(icon, size: 20, color: colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// 材料1行分の入力・並び替え・削除を提供するエディタ。
class IngredientRowEditor extends StatelessWidget {
  const IngredientRowEditor({
    super.key,
    required this.index,
    required this.item,
    required this.onRemove,
    this.hasError = false,
  });

  final int index;
  final IngredientFormItem item;
  final VoidCallback onRemove;
  final bool hasError;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: hasError
              ? colorScheme.error
              : colorScheme.outlineVariant.withValues(alpha: 0.7),
          width: hasError ? 1.5 : 1,
        ),
      ),
      child: Row(
        children: [
          ReorderableDragStartListener(
            index: index,
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Icon(
                Icons.drag_indicator_rounded,
                color: colorScheme.outline,
              ),
            ),
          ),
          Expanded(
            flex: 3,
            child: TextFormField(
              controller: item.nameController,
              maxLength: Recipe.maxIngredientNameLength,
              decoration: const InputDecoration(
                labelText: '材料名',
                hintText: '例: 鶏むね肉',
                isDense: true,
                border: OutlineInputBorder(),
                counterText: '',
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: TextFormField(
              controller: item.amountController,
              maxLength: Recipe.maxIngredientAmountLength,
              decoration: const InputDecoration(
                labelText: '分量',
                hintText: '例: 300g',
                isDense: true,
                border: OutlineInputBorder(),
                counterText: '',
              ),
            ),
          ),
          IconButton(
            tooltip: '材料を削除',
            onPressed: onRemove,
            icon: Icon(
              Icons.close_rounded,
              size: 20,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// 調理手順1ステップ分の入力・並び替え・削除を提供するエディタ。
class StepRowEditor extends StatelessWidget {
  const StepRowEditor({
    super.key,
    required this.index,
    required this.item,
    required this.onRemove,
    this.hasError = false,
  });

  final int index;
  final StepFormItem item;
  final VoidCallback onRemove;
  final bool hasError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: hasError
              ? colorScheme.error
              : colorScheme.outlineVariant.withValues(alpha: 0.7),
          width: hasError ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ReorderableDragStartListener(
                index: index,
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Icon(
                    Icons.drag_indicator_rounded,
                    color: colorScheme.outline,
                  ),
                ),
              ),
              CircleAvatar(
                radius: 12,
                backgroundColor: colorScheme.primaryContainer,
                child: Text(
                  '${index + 1}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colorScheme.primary,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text('ステップ ${index + 1}', style: theme.textTheme.labelLarge),
              const Spacer(),
              IconButton(
                tooltip: '手順を削除',
                onPressed: onRemove,
                icon: Icon(
                  Icons.close_rounded,
                  size: 20,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: item.instructionController,
            maxLines: 3,
            minLines: 2,
            maxLength: Recipe.maxStepInstructionLength,
            decoration: const InputDecoration(
              labelText: '手順',
              hintText: '例: 鶏むね肉をそぎ切りにし、片栗粉をまぶす。',
              isDense: true,
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
              counterText: '',
            ),
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: item.noteController,
            maxLength: Recipe.maxStepNoteLength,
            decoration: const InputDecoration(
              labelText: 'コツ・補足メモ（任意）',
              hintText: '例: 繊維を断ち切るように切ると柔らかい',
              isDense: true,
              border: OutlineInputBorder(),
              counterText: '',
            ),
          ),
        ],
      ),
    );
  }
}
