import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_service.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_providers.dart';

/// レシピのサムネイル画像を AI 生成して保存するためのボトムシートを表示する。
Future<bool?> showRecipeImageGenSheet(
  BuildContext context, {
  required Recipe recipe,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => _RecipeImageGenSheet(recipe: recipe),
  );
}

class _RecipeImageGenSheet extends ConsumerStatefulWidget {
  const _RecipeImageGenSheet({required this.recipe});

  final Recipe recipe;

  @override
  ConsumerState<_RecipeImageGenSheet> createState() =>
      _RecipeImageGenSheetState();
}

class _RecipeImageGenSheetState extends ConsumerState<_RecipeImageGenSheet> {
  final _customPromptController = TextEditingController();
  RecipeImageStyle _selectedStyle = RecipeImageStyle.naturalPhoto;
  RecipePhotoInput? _referencePhoto;
  GeneratedRecipeImage? _preview;
  bool _isGenerating = false;
  bool _isSaving = false;
  String? _errorMessage;

  @override
  void dispose() {
    _customPromptController.dispose();
    super.dispose();
  }

  Future<void> _pickReferencePhoto(ImageSource source) async {
    try {
      final picker = ref.read(imagePickerProvider);
      final file = await picker.pickImage(
        source: source,
        maxWidth: AiConfig.pickerMaxImageDimension,
        maxHeight: AiConfig.pickerMaxImageDimension,
        imageQuality: AiConfig.pickerImageQuality,
      );
      if (file == null || !mounted) {
        return;
      }
      final bytes = await file.readAsBytes();
      if (!mounted) {
        return;
      }
      setState(() {
        _referencePhoto = RecipePhotoInput(
          bytes: bytes,
          mimeType: _inferMimeType(file.name),
          fileName: file.name,
        );
        _errorMessage = null;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _errorMessage = '写真の読み込みに失敗しました。権限を確認してください。';
      });
    }
  }

  Future<void> _generate() async {
    if (_isGenerating || _isSaving) {
      return;
    }
    setState(() {
      _isGenerating = true;
      _errorMessage = null;
    });

    try {
      final generated = await ref
          .read(recipeAiServiceProvider)
          .generateRecipeThumbnail(
            recipe: widget.recipe,
            referencePhotos: [?_referencePhoto],
            style: _selectedStyle,
            customPrompt: _customPromptController.text,
          );
      if (!mounted) {
        return;
      }
      setState(() => _preview = generated);
    } on RecipeAiFailure catch (e) {
      if (!mounted) {
        return;
      }
      setState(() => _errorMessage = e.message);
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() => _errorMessage = '画像の生成に失敗しました。時間をおいて再試行してください。');
    } finally {
      if (mounted) {
        setState(() => _isGenerating = false);
      }
    }
  }

  Future<void> _savePreview() async {
    final preview = _preview;
    if (preview == null || _isSaving || _isGenerating) {
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      await ref.read(recipeImageUpdaterProvider).saveGeneratedThumbnail(
        recipe: widget.recipe,
        bytes: preview.bytes,
        mimeType: preview.mimeType,
        prompt: preview.prompt,
      );
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) {
        return;
      }
      setState(() => _errorMessage = e.toString());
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
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'AIサムネイル生成',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '「${widget.recipe.title}」の完成イメージ画像を生成してサムネイルに設定します。',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            AspectRatio(
              aspectRatio: 1,
              child: Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.6,
                  ),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: _isGenerating
                    ? const Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(),
                            SizedBox(height: 12),
                            Text('料理画像を生成中...'),
                          ],
                        ),
                      )
                    : _preview != null
                    ? Image.memory(
                        _preview!.bytes,
                        fit: BoxFit.cover,
                      )
                    : Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.auto_awesome_outlined,
                              size: 44,
                              color: colorScheme.primary,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'スタイルを選んで生成してください',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'スタイル',
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final style in RecipeImageStyle.values)
                  ChoiceChip(
                    label: Text(style.label),
                    selected: _selectedStyle == style,
                    onSelected: _isGenerating || _isSaving
                        ? null
                        : (_) => setState(() => _selectedStyle = style),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _customPromptController,
              enabled: !_isGenerating && !_isSaving,
              decoration: const InputDecoration(
                labelText: '追加の指示（任意）',
                hintText: '例: 白いお皿に盛り付け、粉糖をふる',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isGenerating || _isSaving
                        ? null
                        : () => _pickReferencePhoto(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library_outlined, size: 18),
                    label: const Text('参考写真を選択'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isGenerating || _isSaving
                        ? null
                        : () => _pickReferencePhoto(ImageSource.camera),
                    icon: const Icon(Icons.camera_alt_outlined, size: 18),
                    label: const Text('参考写真を撮影'),
                  ),
                ),
              ],
            ),
            if (_referencePhoto != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.memory(
                      _referencePhoto!.bytes,
                      width: 44,
                      height: 44,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(child: Text('参考写真を使用します')),
                  IconButton(
                    tooltip: '参考写真を外す',
                    onPressed: _isGenerating || _isSaving
                        ? null
                        : () => setState(() => _referencePhoto = null),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ],
            if (_errorMessage != null) ...[
              const SizedBox(height: 12),
              Text(
                _errorMessage!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 16),
            if (_preview == null)
              FilledButton.icon(
                onPressed: _isGenerating ? null : _generate,
                icon: const Icon(Icons.auto_awesome_rounded),
                label: const Text('画像を生成'),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isGenerating || _isSaving ? null : _generate,
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('再生成'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _isGenerating || _isSaving
                          ? null
                          : _savePreview,
                      icon: _isSaving
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: colorScheme.onPrimary,
                              ),
                            )
                          : const Icon(Icons.check_rounded),
                      label: const Text('サムネに設定'),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  String _inferMimeType(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.png')) {
      return 'image/png';
    }
    if (lower.endsWith('.webp')) {
      return 'image/webp';
    }
    return 'image/jpeg';
  }
}
