import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_service.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_utils.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_import_helpers.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_providers.dart';
import 'package:recipe_pocket/features/recipes/presentation/widgets/recipe_image_style_selector.dart';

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
      final compressor = ref.read(recipeImageCompressorProvider);
      final photo = await readPickedPhoto(file, compressor: compressor);
      if (!mounted) {
        return;
      }
      setState(() {
        _referencePhoto = photo;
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
      // 画面離脱（dispose）後に ref.read すると例外になるため、AI 呼び出し前に取得しておく
      final usageTracker = ref.read(aiUsageTrackerProvider);
      final uid = await ref.read(recipeImageUpdaterProvider).resolveUid();
      if (!mounted) {
        return;
      }
      final generated = await ref
          .read(recipeAiServiceProvider)
          .generateRecipeThumbnail(
            recipe: widget.recipe,
            referencePhotos: [?_referencePhoto],
            style: _selectedStyle,
            customPrompt: _customPromptController.text,
          );
      // AI 呼び出し完了後は圧縮成否・画面離脱に関わらず非同期で利用回数を記録する
      recordImageGenUsageUnawaited(usageTracker, uid);
      if (!mounted) {
        return;
      }
      // メモリ滞留を抑えるため、非圧縮バイト列は状態保持前にリサイズ・圧縮する
      final compressedPreview = await ref
          .read(recipeImageCompressorProvider)
          .compressForUpload(
            bytes: generated.bytes,
            mimeType: generated.mimeType,
          );
      final storedPreview = GeneratedRecipeImage(
        bytes: compressedPreview.bytes,
        mimeType: compressedPreview.mimeType,
        prompt: generated.prompt,
      );
      if (!mounted) {
        return;
      }
      setState(() => _preview = storedPreview);
    } on RecipeAiFailure catch (e) {
      if (kDebugMode) {
        debugPrint(
          '[AI_DEBUG] RecipeImageGenSheet RecipeAiFailure code=${e.code} message=${e.message}',
        );
      }
      if (!mounted) {
        return;
      }
      setState(() => _errorMessage = e.message);
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint(
          '[AI_DEBUG] RecipeImageGenSheet unexpected error type=${e.runtimeType} error=$e\n$st',
        );
      }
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
    } on RecipeFailure catch (e) {
      if (!mounted) {
        return;
      }
      setState(() => _errorMessage = e.message);
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() => _errorMessage = '画像の保存に失敗しました。時間をおいて再試行してください。');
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
    final usage = ref
        .watch(currentAppUserProvider)
        .value
        ?.monthlyAiUsage
        .forCurrentMonth();
    final isOverSoftLimit =
        usage != null &&
        usage.imageGenCount >= AiConfig.monthlyImageGenSoftLimit;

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
                        cacheWidth: 1024,
                        gaplessPlayback: true,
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
            RecipeImageStyleSelector(
              selectedStyle: _selectedStyle,
              onStyleChanged: (style) => setState(() => _selectedStyle = style),
              customPromptController: _customPromptController,
              enabled: !_isGenerating && !_isSaving,
              customPromptHint: '例: 白いお皿に盛り付け、粉糖をふる',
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
                      cacheWidth: 132,
                      gaplessPlayback: true,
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
            if (isOverSoftLimit) ...[
              const SizedBox(height: 12),
              Card(
                color: colorScheme.tertiaryContainer,
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Text(
                    '${AiConfig.imageGenSoftLimitWarning}。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onTertiaryContainer,
                    ),
                  ),
                ),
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
}
