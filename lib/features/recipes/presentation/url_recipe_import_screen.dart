import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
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
      final thumbError = await controller.completeFormSave(savedId);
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
          _UrlInputCard(
            urlController: _urlController,
            isBusy: state.isBusy,
            isExtracting: state.isExtracting,
            hasCandidate: candidate != null,
            onPaste: _pasteFromClipboard,
            onExtract: _extractRecipe,
          ),
          if (state.statusMessage != null) ...[
            const SizedBox(height: 12),
            _StatusBanner(message: state.statusMessage!),
          ],
          if (state.warningMessage != null) ...[
            const SizedBox(height: 12),
            _WarningBanner(message: state.warningMessage!),
          ],
          if (state.errorMessage != null) ...[
            const SizedBox(height: 12),
            _ErrorBanner(message: state.errorMessage!),
          ],
          if (candidate != null) ...[
            const SizedBox(height: 24),
            _ExtractedResultHeader(
              detectedSite: state.detectedSite,
              usedJsonLd: state.usedJsonLd,
            ),
            const SizedBox(height: 8),
            _ThumbnailSettingsCard(
              selectedStyle: state.selectedStyle,
              onStyleChanged: controller.setSelectedStyle,
              customPromptController: _customPromptController,
              isBusy: state.isBusy,
              isSaved: candidate.isSaved,
              isGeneratingImage: candidate.isGeneratingImage,
              hasThumbnail: candidate.thumbnail != null,
              hasReferenceImageSource: state.hasReferenceImageSource,
              useSiteImageForThumbnail: state.useSiteImageForThumbnail,
              onUseSiteImageChanged: controller.setUseSiteImageForThumbnail,
              onGenerateThumbnail: _generateThumbnail,
            ),
            const SizedBox(height: 12),
            ExtractedRecipeCard(
              candidate: candidate,
              isBusy: state.isBusy,
              showSelectionCheckbox: false,
              fallbackImageBytes: state.useSiteImageForThumbnail
                  ? state.referenceImage?.bytes
                  : null,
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

class _UrlInputCard extends StatelessWidget {
  const _UrlInputCard({
    required this.urlController,
    required this.isBusy,
    required this.isExtracting,
    required this.hasCandidate,
    required this.onPaste,
    required this.onExtract,
  });

  final TextEditingController urlController;
  final bool isBusy;
  final bool isExtracting;
  final bool hasCandidate;
  final VoidCallback onPaste;
  final VoidCallback onExtract;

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
              '1. レシピのURLを貼り付け',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '対応サイト（一部）: その他のレシピサイトも自動で読み込みます。'
              '\n登録時は引用元としてURLがレシピに明記・保存されます。',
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
              valueListenable: urlController,
              builder: (context, value, _) {
                return TextField(
                  controller: urlController,
                  enabled: !isBusy,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => onExtract(),
                  decoration: InputDecoration(
                    labelText: 'レシピURL',
                    hintText: 'https://cookpad.com/...',
                    prefixIcon: const Icon(Icons.link_rounded),
                    border: const OutlineInputBorder(),
                    suffixIcon: value.text.isEmpty
                        ? IconButton(
                            tooltip: '貼り付け',
                            onPressed: isBusy ? null : onPaste,
                            icon: const Icon(Icons.content_paste_rounded),
                          )
                        : IconButton(
                            tooltip: 'クリア',
                            onPressed: isBusy ? null : urlController.clear,
                            icon: const Icon(Icons.close_rounded),
                          ),
                  ),
                );
              },
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: isBusy ? null : onExtract,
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
                hasCandidate ? 'もう一度読み取る' : 'URLからレシピを読み取る',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        const SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            message,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
        ),
      ],
    );
  }
}

class _WarningBanner extends StatelessWidget {
  const _WarningBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Card(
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
                message,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onTertiaryContainer,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Card(
      color: colorScheme.errorContainer,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Text(
          message,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colorScheme.onErrorContainer,
          ),
        ),
      ),
    );
  }
}

class _ExtractedResultHeader extends StatelessWidget {
  const _ExtractedResultHeader({
    required this.detectedSite,
    required this.usedJsonLd,
  });

  final SupportedRecipeSite? detectedSite;
  final bool usedJsonLd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Wrap(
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
        if (detectedSite != null)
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
              detectedSite!.label,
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
            usedJsonLd ? '構造化データから抽出' : 'AIで抽出',
            style: theme.textTheme.labelSmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

class _ThumbnailSettingsCard extends StatelessWidget {
  const _ThumbnailSettingsCard({
    required this.selectedStyle,
    required this.onStyleChanged,
    required this.customPromptController,
    required this.isBusy,
    required this.isSaved,
    required this.isGeneratingImage,
    required this.hasThumbnail,
    required this.hasReferenceImageSource,
    required this.useSiteImageForThumbnail,
    required this.onUseSiteImageChanged,
    required this.onGenerateThumbnail,
  });

  final RecipeImageStyle selectedStyle;
  final ValueChanged<RecipeImageStyle> onStyleChanged;
  final TextEditingController customPromptController;
  final bool isBusy;
  final bool isSaved;
  final bool isGeneratingImage;
  final bool hasThumbnail;
  final bool hasReferenceImageSource;
  final bool useSiteImageForThumbnail;
  final ValueChanged<bool> onUseSiteImageChanged;
  final VoidCallback onGenerateThumbnail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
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
              onStyleChanged: onStyleChanged,
              customPromptController: customPromptController,
              enabled: !isBusy,
              customPromptLabel: '画像生成への追加指示（任意）',
              customPromptHint: '例: 白いお皿に盛り付けて自然光で撮影',
            ),
            if (hasReferenceImageSource) ...[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('サイト・動画の画像をサムネに使う'),
                subtitle: const Text(
                  'サムネ生成前は元ページの料理画像やサムネをそのまま登録します。AI生成時も参考にします',
                ),
                value: useSiteImageForThumbnail,
                onChanged: isBusy ? null : onUseSiteImageChanged,
              ),
            ],
            const SizedBox(height: 6),
            FilledButton.tonalIcon(
              onPressed: isBusy || isSaved ? null : onGenerateThumbnail,
              icon: isGeneratingImage
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.image_outlined),
              label: Text(hasThumbnail ? 'サムネを再生成' : 'サムネを生成'),
            ),
          ],
        ),
      ),
    );
  }
}
