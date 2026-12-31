import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_service.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_providers.dart';

/// 抽出済みレシピ1件分のプレビュー状態。
class _ExtractedCandidateState {
  _ExtractedCandidateState({required this.extracted}) : selected = true;

  final ExtractedBookRecipe extracted;
  bool selected;
  GeneratedRecipeImage? thumbnail;
  bool isGeneratingImage = false;
  String? imageError;
}

/// レシピ本の写真をアップロードまたはカメラ撮影し、
/// AI で材料・手順の抽出および料理サムネイル画像の生成を行う画面。
class BookRecipeImportScreen extends ConsumerStatefulWidget {
  const BookRecipeImportScreen({super.key});

  @override
  ConsumerState<BookRecipeImportScreen> createState() =>
      _BookRecipeImportScreenState();
}

class _BookRecipeImportScreenState
    extends ConsumerState<BookRecipeImportScreen> {
  final _bookTitleController = TextEditingController();
  final _bookPageController = TextEditingController();
  final _customPromptController = TextEditingController();

  final List<RecipePhotoInput> _photos = [];
  List<_ExtractedCandidateState> _candidates = [];

  RecipeImageStyle _selectedStyle = RecipeImageStyle.naturalPhoto;
  bool _useBookPhotoForThumbnail = true;
  bool _isExtracting = false;
  bool _isGeneratingAll = false;
  bool _isSaving = false;
  String? _statusMessage;
  String? _errorMessage;

  @override
  void dispose() {
    _bookTitleController.dispose();
    _bookPageController.dispose();
    _customPromptController.dispose();
    super.dispose();
  }

  Future<void> _capturePhoto() async {
    if (_photos.length >= AiConfig.maxBookPhotosPerRequest) {
      _showSnackBar('写真は最大${AiConfig.maxBookPhotosPerRequest}枚まで選択できます。');
      return;
    }
    try {
      final picker = ref.read(imagePickerProvider);
      final file = await picker.pickImage(
        source: ImageSource.camera,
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
        _photos.add(
          RecipePhotoInput(
            bytes: bytes,
            mimeType: _inferMimeType(file.name),
            fileName: file.name,
          ),
        );
        _errorMessage = null;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() => _errorMessage = 'カメラの起動または撮影に失敗しました。権限を確認してください。');
    }
  }

  Future<void> _pickGalleryPhotos() async {
    final remaining = AiConfig.maxBookPhotosPerRequest - _photos.length;
    if (remaining <= 0) {
      _showSnackBar('写真は最大${AiConfig.maxBookPhotosPerRequest}枚まで選択できます。');
      return;
    }
    try {
      final picker = ref.read(imagePickerProvider);
      final files = await picker.pickMultiImage(
        maxWidth: AiConfig.pickerMaxImageDimension,
        maxHeight: AiConfig.pickerMaxImageDimension,
        imageQuality: AiConfig.pickerImageQuality,
        limit: remaining,
      );
      if (files.isEmpty || !mounted) {
        return;
      }
      final added = <RecipePhotoInput>[];
      for (final file in files.take(remaining)) {
        final bytes = await file.readAsBytes();
        added.add(
          RecipePhotoInput(
            bytes: bytes,
            mimeType: _inferMimeType(file.name),
            fileName: file.name,
          ),
        );
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _photos.addAll(added);
        _errorMessage = null;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() => _errorMessage = '写真の選択に失敗しました。権限を確認してください。');
    }
  }

  Future<void> _extractRecipes() async {
    if (_photos.isEmpty || _isExtracting || _isSaving) {
      return;
    }
    FocusScope.of(context).unfocus();

    setState(() {
      _isExtracting = true;
      _errorMessage = null;
      _statusMessage = '写真からレシピを読み取っています...';
    });

    try {
      final extracted = await ref
          .read(recipeAiServiceProvider)
          .extractRecipesFromBookPhotos(
            List.unmodifiable(_photos),
            bookTitleHint: _bookTitleController.text,
            bookPageHint: _bookPageController.text,
          );
      if (!mounted) {
        return;
      }
      setState(() {
        _candidates = extracted
            .map((item) => _ExtractedCandidateState(extracted: item))
            .toList();
        _isExtracting = false;
        _statusMessage = null;
      });

      // 抽出成功後に、選択中のレシピのサムネイル画像を自動で生成する
      if (_candidates.isNotEmpty) {
        await _generateSelectedThumbnails();
      }
    } on RecipeAiFailure catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _errorMessage = e.message;
        _statusMessage = null;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _errorMessage = 'レシピの読み取りに失敗しました。通信環境を確認して再試行してください。';
        _statusMessage = null;
      });
    } finally {
      if (mounted) {
        setState(() => _isExtracting = false);
      }
    }
  }

  Future<void> _generateThumbnailForCandidate(int index) async {
    final candidate = _candidates[index];
    if (candidate.isGeneratingImage || _isSaving) {
      return;
    }

    setState(() {
      candidate.isGeneratingImage = true;
      candidate.imageError = null;
    });

    try {
      final generated = await ref
          .read(recipeAiServiceProvider)
          .generateRecipeThumbnail(
            recipe: candidate.extracted.recipe,
            referencePhotos: _useBookPhotoForThumbnail
                ? List.unmodifiable(_photos)
                : const [],
            description: candidate.extracted.description,
            visualHint: candidate.extracted.visualHint,
            style: _selectedStyle,
            customPrompt: _customPromptController.text,
          );
      if (!mounted) {
        return;
      }
      setState(() {
        candidate.thumbnail = generated;
      });
    } on RecipeAiFailure catch (e) {
      if (!mounted) {
        return;
      }
      setState(() => candidate.imageError = e.message);
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() => candidate.imageError = '画像生成に失敗しました。');
    } finally {
      if (mounted) {
        setState(() => candidate.isGeneratingImage = false);
      }
    }
  }

  Future<void> _generateSelectedThumbnails() async {
    if (_isGeneratingAll || _isSaving) {
      return;
    }
    final targetIndices = <int>[
      for (var i = 0; i < _candidates.length; i++)
        if (_candidates[i].selected) i,
    ];
    if (targetIndices.isEmpty) {
      _showSnackBar('サムネを生成するレシピを選択してください。');
      return;
    }

    setState(() {
      _isGeneratingAll = true;
      _statusMessage = 'サムネイル画像を生成中...';
    });

    try {
      for (final index in targetIndices) {
        if (!mounted) {
          return;
        }
        await _generateThumbnailForCandidate(index);
      }
    } finally {
      if (mounted) {
        setState(() {
          _isGeneratingAll = false;
          _statusMessage = null;
        });
      }
    }
  }

  Future<void> _saveSelectedRecipes() async {
    final targets = _candidates.where((c) => c.selected).toList();
    if (targets.isEmpty) {
      _showSnackBar('登録するレシピを1件以上選択してください。');
      return;
    }
    if (_isSaving || _isExtracting || _isGeneratingAll) {
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
      _statusMessage = 'レシピを保存しています...';
    });

    final updater = ref.read(recipeImageUpdaterProvider);
    final createdIds = <String>[];
    var imageUploadFailedCount = 0;

    try {
      for (final candidate in targets) {
        final result = await updater.createRecipeWithOptionalThumbnail(
          recipe: candidate.extracted.recipe,
          thumbnail: candidate.thumbnail,
        );
        createdIds.add(result.recipeId);
        if (result.thumbnailUploadFailed) {
          imageUploadFailedCount++;
        }
      }

      if (!mounted) {
        return;
      }

      if (createdIds.isEmpty) {
        setState(() {
          _errorMessage = 'レシピの保存に失敗しました。時間をおいて再試行してください。';
          _statusMessage = null;
        });
        return;
      }

      final message = imageUploadFailedCount > 0
          ? '${createdIds.length}件登録しました（一部サムネ画像の保存に失敗しました）。'
          : '${createdIds.length}件のレシピを登録しました。';
      _showSnackBar(message);

      if (createdIds.length == 1) {
        context.pushReplacement(AppRoutes.recipeDetailPath(createdIds.first));
      } else {
        context.go(AppRoutes.home);
      }
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('_saveSelectedRecipes error: $e\n$st');
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _errorMessage = e.toString();
        _statusMessage = null;
      });
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  void _openInForm(_ExtractedCandidateState candidate) {
    context.push(
      AppRoutes.recipeCreate,
      extra: candidate.extracted.recipe,
    );
  }

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final selectedCount = _candidates.where((c) => c.selected).length;
    final isBusy = _isExtracting || _isGeneratingAll || _isSaving;

    return Scaffold(
      appBar: AppBar(
        title: const Text('レシピ本から取り込み'),
      ),
      bottomNavigationBar: _candidates.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  onPressed: isBusy || selectedCount == 0
                      ? null
                      : _saveSelectedRecipes,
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
                  label: Text('選択したレシピを登録（$selectedCount件）'),
                ),
              ),
            ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          _PhotoSelectionSection(
            photos: _photos,
            isBusy: isBusy,
            onCapture: _capturePhoto,
            onPickGallery: _pickGalleryPhotos,
            onRemovePhoto: (index) {
              setState(() => _photos.removeAt(index));
            },
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _bookTitleController,
                  enabled: !isBusy,
                  decoration: const InputDecoration(
                    labelText: '書籍名（任意）',
                    hintText: '例: 毎日のマフィン',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _bookPageController,
                  enabled: !isBusy,
                  decoration: const InputDecoration(
                    labelText: 'ページ（任意）',
                    hintText: '例: 44',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: _photos.isEmpty || isBusy ? null : _extractRecipes,
            icon: _isExtracting
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colorScheme.onPrimary,
                    ),
                  )
                : const Icon(Icons.auto_awesome_rounded),
            label: Text(
              _candidates.isEmpty ? 'AIでレシピを読み取る' : 'もう一度レシピを読み取る',
            ),
          ),
          if (_statusMessage != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _statusMessage!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.primary,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (_errorMessage != null) ...[
            const SizedBox(height: 12),
            Card(
              color: colorScheme.errorContainer,
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  _errorMessage!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ),
          ],
          if (_candidates.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text(
              '抽出結果（${_candidates.length}件）',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'サムネイル画像のAI生成設定',
                      style: theme.textTheme.titleSmall?.copyWith(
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
                            onSelected: isBusy
                                ? null
                                : (_) => setState(() => _selectedStyle = style),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('本の料理画像を参考にする'),
                      subtitle: const Text('料理名に加えて、添付写真の見た目を反映して生成します'),
                      value: _useBookPhotoForThumbnail,
                      onChanged: isBusy
                          ? null
                          : (value) =>
                                setState(() => _useBookPhotoForThumbnail = value),
                    ),
                    TextField(
                      controller: _customPromptController,
                      enabled: !isBusy,
                      decoration: const InputDecoration(
                        labelText: '画像生成への追加指示（任意）',
                        hintText: '例: 木のプレートにのせて自然光で撮影',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    FilledButton.tonalIcon(
                      onPressed: isBusy || selectedCount == 0
                          ? null
                          : _generateSelectedThumbnails,
                      icon: _isGeneratingAll
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.image_outlined),
                      label: Text('選択中のサムネを一括生成（$selectedCount件）'),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            for (var i = 0; i < _candidates.length; i++) ...[
              _ExtractedRecipeCard(
                candidate: _candidates[i],
                isBusy: isBusy,
                onToggleSelected: (value) {
                  setState(() => _candidates[i].selected = value);
                },
                onGenerateImage: () => _generateThumbnailForCandidate(i),
                onEditInForm: () => _openInForm(_candidates[i]),
              ),
              const SizedBox(height: 12),
            ],
          ],
        ],
      ),
    );
  }
}

class _PhotoSelectionSection extends StatelessWidget {
  const _PhotoSelectionSection({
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

class _ExtractedRecipeCard extends StatelessWidget {
  const _ExtractedRecipeCard({
    required this.candidate,
    required this.isBusy,
    required this.onToggleSelected,
    required this.onGenerateImage,
    required this.onEditInForm,
  });

  final _ExtractedCandidateState candidate;
  final bool isBusy;
  final ValueChanged<bool> onToggleSelected;
  final VoidCallback onGenerateImage;
  final VoidCallback onEditInForm;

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
                Checkbox(
                  value: candidate.selected,
                  onChanged: isBusy
                      ? null
                      : (value) => onToggleSelected(value ?? false),
                ),
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 84,
                    height: 84,
                    child: candidate.isGeneratingImage
                        ? Container(
                            color: colorScheme.surfaceContainerHighest,
                            child: const Center(
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : candidate.thumbnail != null
                        ? Image.memory(
                            candidate.thumbnail!.bytes,
                            fit: BoxFit.cover,
                          )
                        : Container(
                            color: colorScheme.primaryContainer.withValues(
                              alpha: 0.45,
                            ),
                            child: Icon(
                              Icons.restaurant_menu_rounded,
                              color: colorScheme.primary.withValues(alpha: 0.7),
                            ),
                          ),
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
                    ],
                  ),
                ),
              ],
            ),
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
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: isBusy || candidate.isGeneratingImage
                      ? null
                      : onGenerateImage,
                  icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                  label: Text(
                    candidate.thumbnail == null ? 'サムネを生成' : 'サムネを再生成',
                  ),
                ),
                TextButton.icon(
                  onPressed: isBusy ? null : onEditInForm,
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
