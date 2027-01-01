import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/features/recipes/data/web_recipe_extractor.dart';
import 'package:recipe_pocket/features/recipes/presentation/url_recipe_import_controller.dart';
import 'package:recipe_pocket/features/recipes/presentation/widgets/book_recipe_import_widgets.dart';
import 'package:recipe_pocket/features/recipes/presentation/widgets/recipe_image_style_selector.dart';

/// レシピサイトや YouTube の URL からレシピを抽出し、
/// 本からの取り込みと同様に AI でサムネイル画像を作成・登録する画面。
class UrlRecipeImportScreen extends ConsumerStatefulWidget {
  const UrlRecipeImportScreen({super.key});

  @override
  ConsumerState<UrlRecipeImportScreen> createState() =>
      _UrlRecipeImportScreenState();
}

class _UrlRecipeImportScreenState extends ConsumerState<UrlRecipeImportScreen> {
  final _urlController = TextEditingController();
  final _customPromptController = TextEditingController();

  @override
  void dispose() {
    _urlController.dispose();
    _customPromptController.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text == null || text.isEmpty || !mounted) {
      return;
    }
    _urlController.text = text;
    _urlController.selection = TextSelection.collapsed(offset: text.length);
  }

  Future<void> _extractRecipe() async {
    final hasCandidate =
        ref.read(urlRecipeImportControllerProvider).candidate != null;
    if (hasCandidate) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('レシピを再取得しますか？'),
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
              child: const Text('再取得する'),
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
        .read(urlRecipeImportControllerProvider.notifier)
        .extractFromUrl(_urlController.text);
  }

  Future<void> _generateThumbnail() async {
    await ref
        .read(urlRecipeImportControllerProvider.notifier)
        .generateThumbnail(customPrompt: _customPromptController.text);
  }

  Future<void> _saveRecipe() async {
    final result = await ref
        .read(urlRecipeImportControllerProvider.notifier)
        .saveRecipe();
    if (result == null || !mounted) {
      return;
    }

    final message = result.thumbnailUploadFailed
        ? 'レシピを登録しました（サムネ画像の保存に失敗しました。詳細画面から再設定できます）。'
        : 'レシピを登録しました。';
    _showSnackBar(message);
    context.pushReplacement(AppRoutes.recipeDetailPath(result.recipeId));
  }

  Future<void> _openInForm() async {
    final candidate = ref.read(urlRecipeImportControllerProvider).candidate;
    if (candidate == null) {
      return;
    }
    final savedId = await context.push<Object?>(
      AppRoutes.recipeCreate,
      extra: candidate.extracted.recipe,
    );
    if (!mounted || savedId == null) {
      return;
    }
    if (savedId is String && savedId.isNotEmpty) {
      final controller = ref.read(urlRecipeImportControllerProvider.notifier);
      controller.markCandidateSaved(savedId);
      final thumbError = await controller.attachThumbnailToSavedRecipe(savedId);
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
    final state = ref.watch(urlRecipeImportControllerProvider);
    final controller = ref.read(urlRecipeImportControllerProvider.notifier);
    final candidate = state.candidate;

    return Scaffold(
      appBar: AppBar(
        title: const Text('URLから取り込み'),
      ),
      bottomNavigationBar: candidate == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  onPressed: state.canSave ? _saveRecipe : null,
                  icon: state.isSaving
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colorScheme.onPrimary,
                          ),
                        )
                      : const Icon(Icons.check_rounded),
                  label: Text(candidate.isSaved ? '登録済み' : 'このレシピを登録'),
                ),
              ),
            ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '1. レシピのURLを貼り付け',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '対応サイト（一部）: その他のレシピサイトも自動で読み込みます。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final site in SupportedRecipeSite.majorSites)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            site.label,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _urlController,
                    builder: (context, value, _) {
                      return TextField(
                        controller: _urlController,
                        enabled: !state.isBusy,
                        keyboardType: TextInputType.url,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _extractRecipe(),
                        decoration: InputDecoration(
                          labelText: 'レシピURL',
                          hintText: 'https://cookpad.com/...',
                          prefixIcon: const Icon(Icons.link_rounded),
                          border: const OutlineInputBorder(),
                          suffixIcon: value.text.isEmpty
                              ? IconButton(
                                  tooltip: '貼り付け',
                                  onPressed:
                                      state.isBusy ? null : _pasteFromClipboard,
                                  icon: const Icon(Icons.content_paste_rounded),
                                )
                              : IconButton(
                                  tooltip: 'クリア',
                                  onPressed:
                                      state.isBusy ? null : _urlController.clear,
                                  icon: const Icon(Icons.close_rounded),
                                ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: state.isBusy ? null : _extractRecipe,
                    icon: state.isExtracting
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
                      candidate == null ? 'URLからレシピを読み取る' : 'もう一度読み取る',
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (state.statusMessage != null) ...[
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
                    state.statusMessage!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.primary,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (state.warningMessage != null) ...[
            const SizedBox(height: 12),
            Card(
              color: colorScheme.tertiaryContainer,
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 18,
                      color: colorScheme.onTertiaryContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        state.warningMessage!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onTertiaryContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (state.errorMessage != null) ...[
            const SizedBox(height: 12),
            Card(
              color: colorScheme.errorContainer,
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  state.errorMessage!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ),
          ],
          if (candidate != null) ...[
            const SizedBox(height: 24),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '抽出結果',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (state.detectedSite != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      state.detectedSite!.label,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colorScheme.onPrimaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    state.usedJsonLd ? '構造化データから抽出' : 'AIで抽出',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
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
                      selectedStyle: state.selectedStyle,
                      onStyleChanged: controller.setSelectedStyle,
                      customPromptController: _customPromptController,
                      enabled: !state.isBusy,
                      customPromptLabel: '画像生成への追加指示（任意）',
                      customPromptHint: '例: 白いお皿に盛り付けて自然光で撮影',
                    ),
                    if (state.hasReferenceImageSource) ...[
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('サイト・動画の画像を参考にする'),
                        subtitle: const Text(
                          'サムネイル生成時のみ元ページの画像を読み込み、統一感のある画像を生成します',
                        ),
                        value: state.useSiteImageForThumbnail,
                        onChanged: state.isBusy
                            ? null
                            : controller.setUseSiteImageForThumbnail,
                      ),
                    ],
                    const SizedBox(height: 6),
                    FilledButton.tonalIcon(
                      onPressed: state.isBusy || candidate.isSaved
                          ? null
                          : _generateThumbnail,
                      icon: candidate.isGeneratingImage
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.image_outlined),
                      label: Text(
                        candidate.thumbnail == null ? 'サムネを生成' : 'サムネを再生成',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            ExtractedRecipeCard(
              candidate: candidate,
              isBusy: state.isBusy,
              showSelectionCheckbox: false,
              onToggleSelected: (_) {},
              onGenerateImage: _generateThumbnail,
              onEditInForm: _openInForm,
            ),
          ],
        ],
      ),
    );
  }
}
