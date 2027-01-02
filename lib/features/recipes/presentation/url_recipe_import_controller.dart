import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_service.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';
import 'package:recipe_pocket/features/recipes/data/web_recipe_extractor.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_import_helpers.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_providers.dart';

const Object _unset = Object();

/// URL 取り込み画面の状態。
class UrlRecipeImportState {
  const UrlRecipeImportState({
    this.detectedSite,
    this.sourceUrl,
    this.candidate,
    this.previewImageUrl,
    this.referenceImage,
    this.usedJsonLd = false,
    this.selectedStyle = RecipeImageStyle.naturalPhoto,
    this.useSiteImageForThumbnail = true,
    this.isExtracting = false,
    this.isSaving = false,
    this.statusMessage,
    this.warningMessage,
    this.errorMessage,
  });

  final SupportedRecipeSite? detectedSite;
  final String? sourceUrl;
  final ExtractedCandidateState? candidate;

  /// 抽出元ページから取得した参照画像の URL（プレビュー表示・AI生成・未生成時保存で共通利用する）。
  final String? previewImageUrl;

  /// `fetchReferenceImage` 経由で1回だけ取得・圧縮した参照画像キャッシュ。
  final RecipePhotoInput? referenceImage;

  /// JSON-LD 構造化データから直接抽出できた場合は `true`（Gemini 抽出スキップ）。
  final bool usedJsonLd;
  final RecipeImageStyle selectedStyle;
  final bool useSiteImageForThumbnail;
  final bool isExtracting;
  final bool isSaving;

  /// 進行中処理のステータスメッセージ（インジケーター付きで表示）。
  final String? statusMessage;

  /// 月次上限目安超過などの警告メッセージ（エラーや進行中状態と分離して表示）。
  final String? warningMessage;

  /// エラーメッセージ。
  final String? errorMessage;

  bool get isGeneratingImage => candidate?.isGeneratingImage ?? false;
  bool get isBusy => isExtracting || isGeneratingImage || isSaving;
  bool get canSave => candidate != null && !candidate!.isSaved && !isBusy;

  /// サムネイル生成時に参照画像の利用スイッチを表示すべきかどうか。
  bool get hasReferenceImageSource =>
      previewImageUrl != null || referenceImage != null;

  UrlRecipeImportState copyWith({
    Object? detectedSite = _unset,
    Object? sourceUrl = _unset,
    Object? candidate = _unset,
    Object? previewImageUrl = _unset,
    Object? referenceImage = _unset,
    bool? usedJsonLd,
    RecipeImageStyle? selectedStyle,
    bool? useSiteImageForThumbnail,
    bool? isExtracting,
    bool? isSaving,
    Object? statusMessage = _unset,
    Object? warningMessage = _unset,
    Object? errorMessage = _unset,
  }) {
    return UrlRecipeImportState(
      detectedSite: identical(detectedSite, _unset)
          ? this.detectedSite
          : detectedSite as SupportedRecipeSite?,
      sourceUrl: identical(sourceUrl, _unset)
          ? this.sourceUrl
          : sourceUrl as String?,
      candidate: identical(candidate, _unset)
          ? this.candidate
          : candidate as ExtractedCandidateState?,
      previewImageUrl: identical(previewImageUrl, _unset)
          ? this.previewImageUrl
          : previewImageUrl as String?,
      referenceImage: identical(referenceImage, _unset)
          ? this.referenceImage
          : referenceImage as RecipePhotoInput?,
      usedJsonLd: usedJsonLd ?? this.usedJsonLd,
      selectedStyle: selectedStyle ?? this.selectedStyle,
      useSiteImageForThumbnail:
          useSiteImageForThumbnail ?? this.useSiteImageForThumbnail,
      isExtracting: isExtracting ?? this.isExtracting,
      isSaving: isSaving ?? this.isSaving,
      statusMessage: identical(statusMessage, _unset)
          ? this.statusMessage
          : statusMessage as String?,
      warningMessage: identical(warningMessage, _unset)
          ? this.warningMessage
          : warningMessage as String?,
      errorMessage: identical(errorMessage, _unset)
          ? this.errorMessage
          : errorMessage as String?,
    );
  }
}

final urlRecipeImportControllerProvider =
    NotifierProvider.autoDispose<
      UrlRecipeImportController,
      UrlRecipeImportState
    >(UrlRecipeImportController.new);

/// URL 取り込み画面の状態管理・非同期処理を司る Controller。
class UrlRecipeImportController extends Notifier<UrlRecipeImportState> {
  Future<RecipePhotoInput?>? _pendingReferenceImageFetch;

  @override
  UrlRecipeImportState build() => const UrlRecipeImportState();

  void setSelectedStyle(RecipeImageStyle style) {
    if (state.isBusy) {
      return;
    }
    state = state.copyWith(selectedStyle: style);
  }

  void setUseSiteImageForThumbnail(bool value) {
    if (state.isBusy) {
      return;
    }
    state = state.copyWith(useSiteImageForThumbnail: value);
    if (value && state.referenceImage == null && state.previewImageUrl != null) {
      _prefetchReferenceImage();
    }
  }

  /// 入力 URL（または共有テキスト）からレシピを取得・抽出する。
  ///
  /// JSON-LD が含まれているサイトは Gemini テキスト抽出をスキップしトークンを節約する。
  /// 「サイト・動画の画像をサムネに使う」が有効な場合は、`fetchReferenceImage` 経由で
  /// 参照画像を1回だけ取得・圧縮し、プレビュー表示・AI生成・未生成時保存で再利用する。
  /// 課金対象のサムネイル画像生成は仕様書 6.2 に従い、ユーザーの明示操作時のみ実行する。
  Future<void> extractFromUrl(String rawInput) async {
    if (state.isBusy) {
      return;
    }

    final validated = validateExternalRecipeUrl(rawInput);
    if (!validated.isValid) {
      state = state.copyWith(
        errorMessage: validated.errorMessage,
      );
      return;
    }

    final normalizedUrl = validated.normalizedUrl!;
    final site = validated.site!;
    // 再取得失敗時に古い結果と新しいエラーが混在しないよう、開始時点で抽出結果をクリアする
    _pendingReferenceImageFetch = null;
    state = state.copyWith(
      detectedSite: site,
      sourceUrl: normalizedUrl,
      candidate: null,
      previewImageUrl: null,
      referenceImage: null,
      usedJsonLd: false,
      isExtracting: true,
      errorMessage: null,
      warningMessage: null,
      statusMessage: '${site.label}からレシピ情報を取得しています...',
    );

    try {
      final fetcher = ref.read(webRecipeFetcherProvider);
      final fetched = await fetcher.fetchRecipePage(normalizedUrl);
      if (!ref.mounted) {
        return;
      }

      final structured = fetched.structuredRecipe;
      if (structured != null) {
        state = state.copyWith(
          detectedSite: fetched.site,
          sourceUrl: fetched.sourceUrl,
          previewImageUrl: fetched.previewImageUrl,
          usedJsonLd: true,
          candidate: ExtractedCandidateState(
            extracted: ExtractedRecipe(
              recipe: structured,
              description: fetched.description,
              visualHint: fetched.visualHint,
            ),
          ),
          isExtracting: false,
          statusMessage: null,
        );
        if (state.useSiteImageForThumbnail && state.previewImageUrl != null) {
          _prefetchReferenceImage();
        }
        return;
      }

      final contentText = fetched.cleanedText;
      if (contentText == null || contentText.trim().isEmpty) {
        state = state.copyWith(
          isExtracting: false,
          statusMessage: null,
          errorMessage: 'レシピ情報が見つかりませんでした。別のURLをお試しください。',
        );
        return;
      }

      final usageWarning = checkMonthlyExtractLimit(ref);
      final usageTracker = ref.read(aiUsageTrackerProvider);
      final uid = await resolveCurrentUid(ref);
      if (!ref.mounted) {
        return;
      }
      state = state.copyWith(
        statusMessage: 'AIでレシピ内容を構造化しています...',
        warningMessage: usageWarning,
      );

      final extracted = await ref
          .read(recipeAiServiceProvider)
          .extractRecipeFromWebContent(
            sourceUrl: fetched.sourceUrl,
            contentText: contentText,
            siteName: fetched.site.label,
            pageTitle: fetched.pageTitle,
          );
      // AI 呼び出し完了後は画面離脱（dispose）の有無に関わらず非同期で利用回数を記録する
      recordExtractUsageUnawaited(usageTracker, uid);
      if (!ref.mounted) {
        return;
      }

      state = state.copyWith(
        detectedSite: fetched.site,
        sourceUrl: fetched.sourceUrl,
        previewImageUrl: fetched.previewImageUrl,
        usedJsonLd: false,
        candidate: ExtractedCandidateState(extracted: extracted),
        isExtracting: false,
        statusMessage: null,
      );
      if (state.useSiteImageForThumbnail && state.previewImageUrl != null) {
        _prefetchReferenceImage();
      }
    } on WebRecipeExtractorFailure catch (e) {
      if (!ref.mounted) {
        return;
      }
      state = state.copyWith(
        isExtracting: false,
        statusMessage: null,
        errorMessage: e.message,
      );
    } on RecipeAiFailure catch (e) {
      if (!ref.mounted) {
        return;
      }
      state = state.copyWith(
        isExtracting: false,
        statusMessage: null,
        errorMessage: e.message,
      );
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('extractFromUrl error: $e\n$st');
      }
      if (!ref.mounted) {
        return;
      }
      state = state.copyWith(
        isExtracting: false,
        statusMessage: null,
        errorMessage: 'レシピの取得に失敗しました。通信環境とURLを確認して再試行してください。',
      );
    }
  }

  /// 抽出済みレシピのサムネイル画像を AI で生成する。
  ///
  /// 「サイト・動画の画像をサムネに使う」が有効な場合のみ参照画像を取得・圧縮して添付する。
  Future<bool> generateThumbnail({required String customPrompt}) async {
    final candidate = state.candidate;
    if (candidate == null || candidate.isSaved || state.isBusy) {
      return false;
    }

    final usageWarning = checkMonthlyImageGenLimit(ref);
    state = state.copyWith(
      candidate: candidate.copyWith(
        isGeneratingImage: true,
        imageError: null,
      ),
      errorMessage: null,
      warningMessage: usageWarning,
      statusMessage: 'サムネイル画像を生成しています...',
    );

    try {
      var refImage = state.referenceImage;
      String? fallbackWarning;
      if (state.useSiteImageForThumbnail &&
          refImage == null &&
          state.previewImageUrl != null) {
        refImage = await _fetchAndCacheReferenceImage();
        if (!ref.mounted) {
          return false;
        }
        if (refImage == null) {
          fallbackWarning = '元ページの画像を取得できなかったため、テキスト情報をもとに生成しました。';
        }
      }

      if (fallbackWarning != null) {
        final combinedWarning = usageWarning == null
            ? fallbackWarning
            : '$usageWarning\n$fallbackWarning';
        state = state.copyWith(warningMessage: combinedWarning);
      }

      final usageTracker = ref.read(aiUsageTrackerProvider);
      final uid = await resolveCurrentUid(ref);
      if (!ref.mounted) {
        return false;
      }
      final generated = await ref
          .read(recipeAiServiceProvider)
          .generateRecipeThumbnail(
            recipe: candidate.extracted.recipe,
            referencePhotos: state.useSiteImageForThumbnail && refImage != null
                ? [refImage]
                : const [],
            description: candidate.extracted.description,
            visualHint: candidate.extracted.visualHint,
            style: state.selectedStyle,
            customPrompt: customPrompt,
          );
      // AI 呼び出し完了後は画面離脱（dispose）の有無に関わらず非同期で利用回数を記録する
      recordImageGenUsageUnawaited(usageTracker, uid);
      if (!ref.mounted) {
        return false;
      }
      final compressed = await ref
          .read(recipeImageCompressorProvider)
          .compressForUpload(
            bytes: generated.bytes,
            mimeType: generated.mimeType,
          );
      if (!ref.mounted) {
        return false;
      }
      final storedThumbnail = GeneratedRecipeImage(
        bytes: compressed.bytes,
        mimeType: compressed.mimeType,
        prompt: generated.prompt,
      );
      state = state.copyWith(
        candidate: state.candidate?.copyWith(
          thumbnail: storedThumbnail,
          isGeneratingImage: false,
          imageError: null,
        ),
        statusMessage: null,
      );
      return true;
    } on RecipeAiFailure catch (e) {
      if (!ref.mounted) {
        return false;
      }
      state = state.copyWith(
        candidate: state.candidate?.copyWith(
          isGeneratingImage: false,
          imageError: e.message,
        ),
        statusMessage: null,
      );
      return false;
    } catch (_) {
      if (!ref.mounted) {
        return false;
      }
      state = state.copyWith(
        candidate: state.candidate?.copyWith(
          isGeneratingImage: false,
          imageError: '画像生成に失敗しました。',
        ),
        statusMessage: null,
      );
      return false;
    }
  }

  /// 抽出済みレシピとサムネイルを Firestore / Storage へ登録する。
  ///
  /// AIサムネ未生成かつ「サイト・動画の画像をサムネに使う」が有効な場合は、
  /// 元ページの料理画像・動画サムネイルをデフォルトサムネとして保存する。
  Future<CreatedRecipeResult?> saveRecipe() async {
    final candidate = state.candidate;
    if (candidate == null || candidate.isSaved || state.isBusy) {
      return null;
    }

    final needsSiteImageFetch =
        candidate.thumbnail == null &&
        state.useSiteImageForThumbnail &&
        state.referenceImage == null &&
        state.previewImageUrl != null;
    state = state.copyWith(
      isSaving: true,
      errorMessage: null,
      statusMessage: needsSiteImageFetch
          ? '元ページの画像を取得しています...'
          : 'レシピを保存しています...',
    );

    try {
      final resolved = await _resolveThumbnailToSave(candidate);
      if (!ref.mounted) {
        return null;
      }
      if (needsSiteImageFetch) {
        state = state.copyWith(statusMessage: 'レシピを保存しています...');
      }

      // 法的配慮のため、URL 取り込み時は必ず sourceType=web と引用元 URL を保持して保存する
      final recipeToSave = _ensureWebSourceUrl(
        candidate.extracted.recipe,
        fallbackUrl: state.sourceUrl,
      );
      final result = await ref
          .read(recipeImageUpdaterProvider)
          .createRecipeWithOptionalThumbnail(
            recipe: recipeToSave,
            thumbnail: resolved.generatedThumbnail,
            photoThumbnail: resolved.photoThumbnail,
            imageSource: resolved.imageSource,
          );
      final finalResult = resolved.siteImageFetchFailed
          ? CreatedRecipeResult(
              recipeId: result.recipeId,
              thumbnailUploadFailed: true,
              thumbnailErrorMessage: '元ページの画像を取得できませんでした。',
            )
          : result;
      if (!ref.mounted) {
        return finalResult;
      }
      _markCandidateSaved(finalResult.recipeId);
      return finalResult;
    } on RecipeFailure catch (e) {
      if (!ref.mounted) {
        return null;
      }
      state = state.copyWith(
        isSaving: false,
        statusMessage: null,
        errorMessage: e.message,
      );
      return null;
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('saveRecipe error: $e\n$st');
      }
      if (!ref.mounted) {
        return null;
      }
      state = state.copyWith(
        isSaving: false,
        statusMessage: null,
        errorMessage: 'レシピの保存に失敗しました。通信環境を確認して再試行してください。',
      );
      return null;
    }
  }

  /// 「フォームで編集」画面から戻った際に候補を登録済みに更新し、
  /// 生成済みサムネイル（未生成時は元ページの料理画像・動画サムネイル）を対象レシピへ保存する。
  ///
  /// サムネイルの保存に失敗した場合もエラーメッセージを返しつつメモリを解放し、
  /// 画面側で詳細画面からの再設定を案内する。
  Future<String?> completeFormSave(String recipeId) async {
    final trimmedId = recipeId.trim();
    final candidate = state.candidate;
    if (trimmedId.isEmpty ||
        candidate == null ||
        candidate.isSaved ||
        state.isBusy) {
      return null;
    }
    final hasGenerated = candidate.thumbnail != null;
    final canUseSiteImage =
        state.useSiteImageForThumbnail && state.hasReferenceImageSource;
    if (!hasGenerated && !canUseSiteImage) {
      _markCandidateSaved(trimmedId);
      return null;
    }

    state = state.copyWith(
      isSaving: true,
      statusMessage: 'サムネイル画像を保存しています...',
    );
    try {
      final resolved = await _resolveThumbnailToSave(candidate);
      if (!ref.mounted) {
        return null;
      }
      if (resolved.siteImageFetchFailed) {
        return '元ページの画像を取得できませんでした。';
      }
      final bytes =
          resolved.generatedThumbnail?.bytes ?? resolved.photoThumbnail?.bytes;
      final mimeType =
          resolved.generatedThumbnail?.mimeType ??
          resolved.photoThumbnail?.mimeType;
      if (bytes == null || mimeType == null) {
        return null;
      }
      await ref.read(recipeImageUpdaterProvider).saveRecipeThumbnail(
        recipe: candidate.extracted.recipe.copyWith(id: trimmedId),
        bytes: bytes,
        mimeType: mimeType,
        prompt: resolved.generatedThumbnail?.prompt,
        imageSource: resolved.imageSource,
      );
      return null;
    } on RecipeFailure catch (e) {
      return e.message;
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('completeFormSave thumbnail error: $e\n$st');
      }
      return 'サムネイル画像の保存に失敗しました。';
    } finally {
      if (ref.mounted) {
        _markCandidateSaved(trimmedId);
      }
    }
  }

  /// 保存完了後の状態更新と画像キャッシュ破棄を共通化する。
  void _markCandidateSaved(String recipeId) {
    _pendingReferenceImageFetch = null;
    final current = state.candidate;
    state = state.copyWith(
      candidate: current?.copyWith(
        selected: false,
        savedRecipeId: recipeId,
        thumbnail: null,
      ),
      referenceImage: null,
      isSaving: false,
      statusMessage: null,
    );
  }

  /// プレビュー表示用に参照画像を非同期で先読みする（失敗時はプレースホルダーのまま継続）。
  ///
  /// プレビューを即座に表示するための意図的なトレードオフとして、
  /// デフォルト有効時は抽出完了直後に取得・圧縮を実行する。
  void _prefetchReferenceImage() {
    unawaited(
      _fetchAndCacheReferenceImage().catchError((Object e) {
        if (kDebugMode) {
          debugPrint('prefetchReferenceImage skipped: $e');
        }
        return null;
      }),
    );
  }

  /// 参照画像を1回だけ取得・圧縮し、[UrlRecipeImportState.referenceImage] にキャッシュして返す。
  ///
  /// 同時呼び出しによる二重ダウンロードを防ぐため進行中の Future を共有する。
  Future<RecipePhotoInput?> _fetchAndCacheReferenceImage() async {
    final cached = state.referenceImage;
    if (cached != null) {
      return cached;
    }
    final imageUrl = state.previewImageUrl;
    if (imageUrl == null) {
      return null;
    }
    final inFlight = _pendingReferenceImageFetch;
    if (inFlight != null) {
      return inFlight;
    }

    final future = () async {
      final fetchedImage = await ref
          .read(webRecipeFetcherProvider)
          .fetchReferenceImage(imageUrl);
      if (!ref.mounted || fetchedImage == null) {
        return null;
      }
      final compressedRef = await ref
          .read(recipeImageCompressorProvider)
          .compressForUpload(
            bytes: fetchedImage.bytes,
            mimeType: fetchedImage.mimeType,
          );
      if (!ref.mounted) {
        return null;
      }
      // レシピ再取得等で対象 URL が切り替わっていた場合、または既に保存済みの場合は
      // 古い先読み結果で state.referenceImage を上書き・再キャッシュしない
      if (state.previewImageUrl != imageUrl ||
          state.candidate?.isSaved == true) {
        return null;
      }
      final refImage = RecipePhotoInput(
        bytes: compressedRef.bytes,
        mimeType: compressedRef.mimeType,
        fileName: fetchedImage.fileName,
      );
      state = state.copyWith(referenceImage: refImage);
      return refImage;
    }();

    _pendingReferenceImageFetch = future;
    try {
      return await future;
    } finally {
      if (identical(_pendingReferenceImageFetch, future)) {
        _pendingReferenceImageFetch = null;
      }
    }
  }

  /// AI生成サムネがあればそれを優先し、未生成かつサイト画像利用が有効なら元ページの画像を取得して返す。
  ///
  /// 既存の Firestore ルール・モデル（`RecipeImageSource`）との互換性を維持するため、
  /// Web 由来画像は `RecipeImageSource.userPhoto` として保存し、`imagePrompt` は `null` にする。
  Future<
    ({
      GeneratedRecipeImage? generatedThumbnail,
      RecipePhotoInput? photoThumbnail,
      RecipeImageSource imageSource,
      bool siteImageFetchFailed,
    })
  >
  _resolveThumbnailToSave(ExtractedCandidateState candidate) async {
    final generated = candidate.thumbnail;
    if (generated != null) {
      return (
        generatedThumbnail: generated,
        photoThumbnail: null,
        imageSource: RecipeImageSource.aiGenerated,
        siteImageFetchFailed: false,
      );
    }
    if (!state.useSiteImageForThumbnail || !state.hasReferenceImageSource) {
      return (
        generatedThumbnail: null,
        photoThumbnail: null,
        imageSource: RecipeImageSource.aiGenerated,
        siteImageFetchFailed: false,
      );
    }

    final refImage = await _fetchAndCacheReferenceImage();
    if (!ref.mounted) {
      return (
        generatedThumbnail: null,
        photoThumbnail: null,
        imageSource: RecipeImageSource.userPhoto,
        siteImageFetchFailed: false,
      );
    }

    if (refImage == null) {
      return (
        generatedThumbnail: null,
        photoThumbnail: null,
        imageSource: RecipeImageSource.userPhoto,
        siteImageFetchFailed: true,
      );
    }

    return (
      generatedThumbnail: null,
      photoThumbnail: refImage,
      imageSource: RecipeImageSource.userPhoto,
      siteImageFetchFailed: false,
    );
  }

  /// 引用元 URL が欠落している場合に [fallbackUrl] で補完する。
  static Recipe _ensureWebSourceUrl(
    Recipe recipe, {
    required String? fallbackUrl,
  }) {
    final existing = recipe.sourceUrl?.trim();
    final resolvedUrl = (existing != null && existing.isNotEmpty)
        ? existing
        : fallbackUrl?.trim();
    if (recipe.sourceType == RecipeSourceType.web &&
        existing != null &&
        existing.isNotEmpty) {
      return recipe;
    }
    return recipe.copyWith(
      sourceType: RecipeSourceType.web,
      sourceUrl: resolvedUrl,
    );
  }
}
