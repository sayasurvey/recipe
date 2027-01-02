import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/folders/domain/folder.dart';
import 'package:recipe_pocket/features/folders/domain/folder_style.dart';
import 'package:recipe_pocket/features/folders/domain/folder_validator.dart';
import 'package:recipe_pocket/features/folders/presentation/folder_providers.dart';

/// フォルダ作成・編集用のモーダルボトムシートを表示する。
///
/// 新規作成成功時は作成されたフォルダID、編集成功時は編集対象フォルダIDを返す。
/// キャンセルされた場合は `null` を返す。
Future<String?> showFolderFormSheet(
  BuildContext context, {
  RecipeFolder? initialFolder,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => _FolderFormSheet(initialFolder: initialFolder),
  );
}

class _FolderFormSheet extends ConsumerStatefulWidget {
  const _FolderFormSheet({this.initialFolder});

  final RecipeFolder? initialFolder;

  bool get isEditing => initialFolder != null;

  @override
  ConsumerState<_FolderFormSheet> createState() => _FolderFormSheetState();
}

class _FolderFormSheetState extends ConsumerState<_FolderFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late String _selectedIconName;
  late String _selectedColorHex;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialFolder;
    _nameController = TextEditingController(text: initial?.name ?? '');
    _selectedIconName = initial?.iconName ?? RecipeFolder.defaultIconName;
    _selectedColorHex = FolderStyle.normalizeColorHex(
      initial?.colorHex ?? RecipeFolder.defaultColorHex,
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isSaving) {
      return;
    }
    FocusScope.of(context).unfocus();
    if (!_formKey.currentState!.validate()) {
      return;
    }

    setState(() => _isSaving = true);
    try {
      final controller = ref.read(folderControllerProvider.notifier);
      final name = _nameController.text.trim();

      if (widget.isEditing) {
        final updated = widget.initialFolder!.copyWith(
          name: name,
          iconName: _selectedIconName,
          colorHex: _selectedColorHex,
        );
        final success = await controller.updateFolder(updated);
        if (!mounted || !success) {
          return;
        }
        Navigator.of(context).pop(updated.id);
      } else {
        final createdId = await controller.createFolder(
          name: name,
          iconName: _selectedIconName,
          colorHex: _selectedColorHex,
        );
        if (!mounted || createdId == null) {
          return;
        }
        Navigator.of(context).pop(createdId);
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final selectedColor = FolderStyle.resolveColor(_selectedColorHex);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + bottomInset),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.isEditing ? 'フォルダを編集' : '新しいフォルダ',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: selectedColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      FolderStyle.resolveIcon(_selectedIconName),
                      color: selectedColor,
                      size: 26,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      controller: _nameController,
                      autofocus: !widget.isEditing,
                      maxLength: RecipeFolder.maxNameLength,
                      textInputAction: TextInputAction.done,
                      decoration: const InputDecoration(
                        labelText: 'フォルダ名',
                        hintText: '例: 平日15分レシピ',
                        border: OutlineInputBorder(),
                        counterText: '',
                      ),
                      validator: FolderValidator.validateName,
                      onFieldSubmitted: (_) => _submit(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text(
                'テーマカラー',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: FolderStyle.colorOptions.map((hex) {
                  final color = FolderStyle.resolveColor(hex);
                  final isSelected = _selectedColorHex == hex;
                  return InkWell(
                    onTap: _isSaving
                        ? null
                        : () => setState(() => _selectedColorHex = hex),
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isSelected
                              ? colorScheme.onSurface
                              : Colors.transparent,
                          width: 2.5,
                        ),
                      ),
                      child: isSelected
                          ? const Icon(
                              Icons.check_rounded,
                              size: 18,
                              color: Colors.white,
                            )
                          : null,
                    ),
                  );
                }).toList(growable: false),
              ),
              const SizedBox(height: 18),
              Text(
                'アイコン',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: FolderStyle.iconOptions.map((option) {
                  final isSelected = _selectedIconName == option.name;
                  return InkWell(
                    onTap: _isSaving
                        ? null
                        : () =>
                              setState(() => _selectedIconName = option.name),
                    borderRadius: BorderRadius.circular(12),
                    child: Tooltip(
                      message: option.label,
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: isSelected
                              ? selectedColor.withValues(alpha: 0.18)
                              : colorScheme.surfaceContainerHighest.withValues(
                                  alpha: 0.5,
                                ),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isSelected
                                ? selectedColor
                                : Colors.transparent,
                            width: 1.5,
                          ),
                        ),
                        child: Icon(
                          option.icon,
                          size: 22,
                          color: isSelected
                              ? selectedColor
                              : colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  );
                }).toList(growable: false),
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _isSaving ? null : _submit,
                child: _isSaving
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colorScheme.onPrimary,
                        ),
                      )
                    : Text(widget.isEditing ? '変更を保存' : 'フォルダを作成'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
