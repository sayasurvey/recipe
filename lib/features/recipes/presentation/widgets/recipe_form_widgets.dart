import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';

/// フォーム内で材料1行分の入力コントローラと一意なローカルキーを保持するクラス。
class IngredientFormItem {
  IngredientFormItem({
    required this.keyId,
    required this.id,
    String name = '',
    String amount = '',
    String unit = '',
    String group = '',
    String note = '',
  }) : nameController = TextEditingController(text: name),
       amountController = TextEditingController(text: amount),
       unitController = TextEditingController(text: unit),
       groupController = TextEditingController(text: group),
       noteController = TextEditingController(text: note);

  factory IngredientFormItem.fromIngredient(
    Ingredient ingredient, {
    required String keyId,
  }) {
    return IngredientFormItem(
      keyId: keyId,
      id: ingredient.id,
      name: ingredient.name,
      amount: ingredient.amount,
      unit: ingredient.unit,
      group: ingredient.group ?? '',
      note: ingredient.note ?? '',
    );
  }

  /// `SliverReorderableList` の `ValueKey` 用ローカル専用キー。
  final String keyId;

  /// Firestore に保存する材料ID。
  final String id;
  final TextEditingController nameController;
  final TextEditingController amountController;
  final TextEditingController unitController;
  final TextEditingController groupController;
  final TextEditingController noteController;

  bool get hasDetails =>
      unitController.text.trim().isNotEmpty ||
      groupController.text.trim().isNotEmpty ||
      noteController.text.trim().isNotEmpty;

  bool get isCompletelyEmpty =>
      nameController.text.trim().isEmpty &&
      amountController.text.trim().isEmpty &&
      !hasDetails;

  Ingredient toIngredient() {
    return Ingredient(
      id: id,
      name: nameController.text.trim(),
      amount: amountController.text.trim(),
      unit: unitController.text.trim(),
      group: groupController.text.trim(),
      note: noteController.text.trim(),
    );
  }

  void dispose() {
    nameController.dispose();
    amountController.dispose();
    unitController.dispose();
    groupController.dispose();
    noteController.dispose();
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
///
/// 手動入力時はシンプルな材料名・分量のみを表示し、AI取り込み等で
/// `unit` / `group` / `note` が必要な場合は「詳細（任意）」から展開して編集・削除できる。
class IngredientRowEditor extends StatefulWidget {
  const IngredientRowEditor({
    super.key,
    required this.index,
    required this.item,
    required this.onRemove,
  });

  final int index;
  final IngredientFormItem item;
  final VoidCallback onRemove;

  @override
  State<IngredientRowEditor> createState() => _IngredientRowEditorState();
}

class _IngredientRowEditorState extends State<IngredientRowEditor> {
  late bool _showDetails;

  @override
  void initState() {
    super.initState();
    _showDetails = widget.item.hasDetails;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: 0.7),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ReorderableDragStartListener(
                index: widget.index,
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
                  controller: widget.item.nameController,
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
                  controller: widget.item.amountController,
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
                onPressed: widget.onRemove,
                icon: Icon(
                  Icons.close_rounded,
                  size: 20,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          TextButton.icon(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onPressed: () => setState(() => _showDetails = !_showDetails),
            icon: Icon(
              _showDetails
                  ? Icons.expand_less_rounded
                  : Icons.expand_more_rounded,
              size: 16,
            ),
            label: Text(
              _showDetails ? '詳細を閉じる' : '詳細（単位・グループ・メモ）',
              style: theme.textTheme.labelSmall,
            ),
          ),
          if (_showDetails) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: widget.item.unitController,
                    maxLength: Recipe.maxIngredientUnitLength,
                    decoration: const InputDecoration(
                      labelText: '単位',
                      hintText: '例: g',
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
                    controller: widget.item.groupController,
                    maxLength: Recipe.maxIngredientGroupLength,
                    decoration: const InputDecoration(
                      labelText: 'グループ（任意）',
                      hintText: '例: タレ',
                      isDense: true,
                      border: OutlineInputBorder(),
                      counterText: '',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: widget.item.noteController,
              maxLength: Recipe.maxIngredientNoteLength,
              decoration: const InputDecoration(
                labelText: 'メモ（任意）',
                hintText: '例: そぎ切りにしておく',
                isDense: true,
                border: OutlineInputBorder(),
                counterText: '',
              ),
            ),
          ],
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
  });

  final int index;
  final StepFormItem item;
  final VoidCallback onRemove;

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
          color: colorScheme.outlineVariant.withValues(alpha: 0.7),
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
