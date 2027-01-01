import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/features/recipes/presentation/book_recipe_import_controller.dart';
import 'package:recipe_pocket/features/recipes/presentation/widgets/book_recipe_import_widgets.dart';
import 'package:recipe_pocket/features/recipes/presentation/widgets/recipe_image_style_selector.dart';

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

  @override
  void dispose() {
    _bookTitleController.dispose();
    _bookPageController.dispose();
    _customPromptController.dispose();
    super.dispose();
  }

  Future<void> _extractRecipes() async {
    final hasCandidates = ref
        .read(bookRecipeImportControllerProvider)
        .candidates
        .isNotEmpty;
    if (hasCandidates) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('レシピを再抽出しますか？'),
          content: const Text(
            'もう一度読み取ると、現在の抽出結果や生成済みサムネイルは破棄されます。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('キャンセル'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('再抽出する'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) {
        return;
      }
    }

    FocusScope.of(context).unfocus();
    await ref
        .read(bookRecipeImportControllerProvider.notifier)
        .extractRecipes(
          bookTitleHint: _bookTitleController.text,
          bookPageHint: _bookPageController.text,
        );
  }

  Future<void> _generateSelectedThumbnails() async {
    await ref
        .read(bookRecipeImportControllerProvider.notifier)
        .generateSelectedThumbnails(
          customPrompt: _customPromptController.text,
        );
  }

  Future<void> _saveSelectedRecipes() async {
    final result = await ref
        .read(bookRecipeImportControllerProvider.notifier)
        .saveSelectedRecipes();
    if (result == null || !mounted) {
      return;
    }

    if (result.createdIds.isEmpty) {
      return;
    }

    final baseMessage = result.imageUploadFailedCount > 0
        ? '${result.createdIds.length}件登録しました（一部サムネ画像の保存に失敗しました）。'
        : '${result.createdIds.length}件のレシピを登録しました。';
    final message = result.hadError
        ? '$baseMessage 未登録のレシピ${result.unprocessedCount > 0 ? '（${result.unprocessedCount}件）' : ''}は再試行できます${result.failedCount > 0 ? '（失敗: ${result.failedCount}件）' : ''}。'
        : baseMessage;
    _showSnackBar(message);

    if (result.hadError) {
      return;
    }

    if (result.createdIds.length == 1) {
      context.pushReplacement(AppRoutes.recipeDetailPath(result.createdIds.first));
    } else {
      context.go(AppRoutes.home);
    }
  }

  Future<void> _openInForm(int index, ExtractedCandidateState candidate) async {
    final savedId = await context.push<Object?>(
      AppRoutes.recipeCreate,
      extra: candidate.extracted.recipe,
    );
    if (!mounted || savedId == null) {
      return;
    }
    if (savedId is String && savedId.isNotEmpty) {
      final controller = ref.read(bookRecipeImportControllerProvider.notifier);
      controller.markCandidateSaved(index, savedId);
      final thumbError = await controller.attachThumbnailToSavedRecipe(
        index,
        savedId,
      );
      if (thumbError != null && mounted) {
        _showSnackBar('レシピを登録しましたが、$thumbError レシピ詳細画面からサムネを設定できます。');
      }
    }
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final controller = ref.read(bookRecipeImportControllerProvider.notifier);

    final isBusy = ref.watch(
      bookRecipeImportControllerProvider.select((s) => s.isBusy),
    );
    final isExtracting = ref.watch(
      bookRecipeImportControllerProvider.select((s) => s.isExtracting),
    );
    final isGeneratingAll = ref.watch(
      bookRecipeImportControllerProvider.select((s) => s.isGeneratingAll),
    );
    final isSaving = ref.watch(
      bookRecipeImportControllerProvider.select((s) => s.isSaving),
    );
    final photos = ref.watch(
      bookRecipeImportControllerProvider.select((s) => s.photos),
    );
    final selectedStyle = ref.watch(
      bookRecipeImportControllerProvider.select((s) => s.selectedStyle),
    );
    final useBookPhotoForThumbnail = ref.watch(
      bookRecipeImportControllerProvider.select(
        (s) => s.useBookPhotoForThumbnail,
      ),
    );
    final statusMessage = ref.watch(
      bookRecipeImportControllerProvider.select((s) => s.statusMessage),
    );
    final errorMessage = ref.watch(
      bookRecipeImportControllerProvider.select((s) => s.errorMessage),
    );
    final candidateCount = ref.watch(
      bookRecipeImportControllerProvider.select((s) => s.candidates.length),
    );
    final selectedCount = ref.watch(
      bookRecipeImportControllerProvider.select((s) => s.selectedCount),
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('レシピ本から取り込み'),
      ),
      bottomNavigationBar: candidateCount == 0
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  onPressed: isBusy || selectedCount == 0
                      ? null
                      : _saveSelectedRecipes,
                  icon: isSaving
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
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  BookPhotoSelectionSection(
                    photos: photos,
                    isBusy: isBusy,
                    onCapture: controller.capturePhoto,
                    onPickGallery: controller.pickGalleryPhotos,
                    onRemovePhoto: controller.removePhoto,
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
                    onPressed: photos.isEmpty || isBusy
                        ? null
                        : _extractRecipes,
                    icon: isExtracting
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
                      candidateCount == 0 ? 'AIでレシピを読み取る' : 'もう一度レシピを読み取る',
                    ),
                  ),
                  if (statusMessage != null) ...[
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
                            statusMessage,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colorScheme.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (errorMessage != null) ...[
                    const SizedBox(height: 12),
                    Card(
                      color: colorScheme.errorContainer,
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          errorMessage,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onErrorContainer,
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (candidateCount > 0) ...[
                    const SizedBox(height: 24),
                    Text(
                      '抽出結果（$candidateCount件）',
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
                            RecipeImageStyleSelector(
                              selectedStyle: selectedStyle,
                              onStyleChanged: controller.setSelectedStyle,
                              customPromptController: _customPromptController,
                              enabled: !isBusy,
                              customPromptLabel: '画像生成への追加指示（任意）',
                              customPromptHint: '例: 木のプレートにのせて自然光で撮影',
                            ),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('本の料理画像を参考にする'),
                              subtitle: Text(
                                '料理名に加えて、添付写真の先頭${AiConfig.maxReferencePhotosForImageGen}枚を参考に生成します',
                              ),
                              value: useBookPhotoForThumbnail,
                              onChanged: isBusy
                                  ? null
                                  : controller.setUseBookPhotoForThumbnail,
                            ),
                            const SizedBox(height: 6),
                            FilledButton.tonalIcon(
                              onPressed: isBusy || selectedCount == 0
                                  ? null
                                  : _generateSelectedThumbnails,
                              icon: isGeneratingAll
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.image_outlined),
                              label: Text('選択中のサムネを一括生成（$selectedCount件）'),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                ],
              ),
            ),
          ),
          if (candidateCount > 0)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
              sliver: SliverList.builder(
                itemCount: candidateCount,
                itemBuilder: (context, index) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _CandidateCardContainer(
                    index: index,
                    customPromptController: _customPromptController,
                    onEditInForm: _openInForm,
                  ),
                ),
              ),
            )
          else
            const SliverToBoxAdapter(child: SizedBox(height: 32)),
        ],
      ),
    );
  }
}

/// 候補1件分の状態だけを `select` して不要な全体リビルドを避けるラッパー。
class _CandidateCardContainer extends ConsumerWidget {
  const _CandidateCardContainer({
    required this.index,
    required this.customPromptController,
    required this.onEditInForm,
  });

  final int index;
  final TextEditingController customPromptController;
  final Future<void> Function(int index, ExtractedCandidateState candidate)
  onEditInForm;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final candidate = ref.watch(
      bookRecipeImportControllerProvider.select(
        (s) => index < s.candidates.length ? s.candidates[index] : null,
      ),
    );
    if (candidate == null) {
      return const SizedBox.shrink();
    }
    final isBusy = ref.watch(
      bookRecipeImportControllerProvider.select((s) => s.isBusy),
    );
    final controller = ref.read(bookRecipeImportControllerProvider.notifier);

    return ExtractedRecipeCard(
      candidate: candidate,
      isBusy: isBusy,
      onToggleSelected: (value) =>
          controller.toggleCandidateSelected(index, value),
      onGenerateImage: () => controller.generateThumbnailForCandidate(
        index,
        customPrompt: customPromptController.text,
      ),
      onEditInForm: () => onEditInForm(index, candidate),
    );
  }
}
