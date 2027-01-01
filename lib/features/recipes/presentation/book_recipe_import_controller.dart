import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_service.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_utils.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_providers.dart';

/// 抽出済みレシピ1件分のプレビュー状態。
class ExtractedCandidateState {
  const ExtractedCandidateState({
    required this.extracted,
    this.selected = true,
    this.thumbnail,
    this.isGeneratingImage = false,
    this.imageError,
    this.savedRecipeId,
  });

  final ExtractedBookRecipe extracted;
  final bool selected;
  final GeneratedRecipeImage? thumbnail;
  final bool isGeneratingImage;
  final String? imageError;

  /// 保存済みまたは「フォームで編集」経由で登録済みのレシピ ID（重複防止用）。
  final String? savedRecipeId;

  bool get isSaved => savedRecipeId != null && savedRecipeId!.isNotEmpty;

  ExtractedCandidateState copyWith({
    bool? selected,
    Object? thumbnail = _unset,
    bool? isGeneratingImage,
    Object? imageError = _unset,
    Object? savedRecipeId = _unset,
  }) {
    return ExtractedCandidateState(
      extracted: extracted,
      selected: selected ?? this.selected,
      thumbnail: identical(thumbnail, _unset)
          ? this.thumbnail
          : thumbnail as GeneratedRecipeImage?,
      isGeneratingImage: isGeneratingImage ?? this.isGeneratingImage,
      imageError: identical(imageError, _unset)
          ? this.imageError
          : imageError as String?,
      savedRecipeId: identical(savedRecipeId, _unset)
          ? this.savedRecipeId
          : savedRecipeId as String?,
    );
  }
}

const Object _unset = Object();

/// 一括保存の結果。
class BookImportSaveResult {
  const BookImportSaveResult({
    required this.createdIds,
    required this.imageUploadFailedCount,
    this.failedCount = 0,
    this.unprocessedCount = 0,
    this.errorMessage,
  });

  final List<String> createdIds;
  final int imageUploadFailedCount;
  final int failedCount;
  final int unprocessedCount;
  final String? errorMessage;

  bool get hadError =>
      errorMessage != null || failedCount > 0 || unprocessedCount > 0;
}

/// 制限付き並列数で [items] を処理する汎用ワーカープールヘルパー。
///
/// 遅いタスクが他タスクの開始をブロックしないよう、空きワーカーから順に次の要素を取り出す。
Future<void> runWithConcurrencyLimit<T>({
  required List<T> items,
  required int concurrencyLimit,
  required Future<void> Function(T item) task,
  bool Function()? shouldContinue,
}) async {
  if (items.isEmpty || concurrencyLimit <= 0) {
    return;
  }
  final total = items.length;
  final workerCount = total < concurrencyLimit ? total : concurrencyLimit;
  var nextCursor = 0;

  Future<void> runWorker() async {
    while (shouldContinue == null || shouldContinue()) {
      if (nextCursor >= total) {
        return;
      }
      final item = items[nextCursor++];
      await task(item);
    }
  }

  await Future.wait([
    for (var i = 0; i < workerCount; i++) runWorker(),
  ]);
}

/// レシピ本取り込み画面の状態。
class BookRecipeImportState {
  const BookRecipeImportState({
    this.photos = const [],
    this.candidates = const [],
    this.selectedStyle = RecipeImageStyle.naturalPhoto,
    this.useBookPhotoForThumbnail = true,
    this.isExtracting = false,
    this.isGeneratingAll = false,
    this.isSaving = false,
    this.statusMessage,
    this.errorMessage,
  });

  final List<RecipePhotoInput> photos;
  final List<ExtractedCandidateState> candidates;
  final RecipeImageStyle selectedStyle;
  final bool useBookPhotoForThumbnail;
  final bool isExtracting;
  final bool isGeneratingAll;
  final bool isSaving;
  final String? statusMessage;
  final String? errorMessage;

  bool get isBusy => isExtracting || isGeneratingAll || isSaving;

  int get selectedCount =>
      candidates.where((c) => c.selected && !c.isSaved).length;

  BookRecipeImportState copyWith({
    List<RecipePhotoInput>? photos,
    List<ExtractedCandidateState>? candidates,
    RecipeImageStyle? selectedStyle,
    bool? useBookPhotoForThumbnail,
    bool? isExtracting,
    bool? isGeneratingAll,
    bool? isSaving,
    Object? statusMessage = _unset,
    Object? errorMessage = _unset,
  }) {
    return BookRecipeImportState(
      photos: photos ?? this.photos,
      candidates: candidates ?? this.candidates,
      selectedStyle: selectedStyle ?? this.selectedStyle,
      useBookPhotoForThumbnail:
          useBookPhotoForThumbnail ?? this.useBookPhotoForThumbnail,
      isExtracting: isExtracting ?? this.isExtracting,
      isGeneratingAll: isGeneratingAll ?? this.isGeneratingAll,
      isSaving: isSaving ?? this.isSaving,
      statusMessage: identical(statusMessage, _unset)
          ? this.statusMessage
          : statusMessage as String?,
      errorMessage: identical(errorMessage, _unset)
          ? this.errorMessage
          : errorMessage as String?,
    );
  }
}

final bookRecipeImportControllerProvider =
    NotifierProvider.autoDispose<
      BookRecipeImportController,
      BookRecipeImportState
    >(BookRecipeImportController.new);

/// レシピ本取り込み画面の状態管理・非同期処理を司る Controller。
class BookRecipeImportController extends Notifier<BookRecipeImportState> {
  @override
  BookRecipeImportState build() => const BookRecipeImportState();

  /// カメラで写真1枚を撮影して追加する。エラーは `state.errorMessage` に統一する。
  Future<void> capturePhoto() async {
    if (state.photos.length >= AiConfig.maxBookPhotosPerRequest) {
      state = state.copyWith(
        errorMessage: '写真は最大${AiConfig.maxBookPhotosPerRequest}枚まで選択できます。',
      );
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
      if (file == null || !ref.mounted) {
        return;
      }
      final compressor = ref.read(recipeImageCompressorProvider);
      final photo = await readPickedPhoto(
        file,
        compressor: compressor,
        maxDimension: AiConfig.ocrImageMaxDimension,
      );
      if (!ref.mounted) {
        return;
      }
      state = state.copyWith(
        photos: [...state.photos, photo],
        errorMessage: null,
      );
    } catch (_) {
      if (!ref.mounted) {
        return;
      }
      state = state.copyWith(
        errorMessage: 'カメラの起動または撮影に失敗しました。権限を確認してください。',
      );
    }
  }

  /// ギャラリーから複数写真を選択して追加する。エラーは `state.errorMessage` に統一する。
  Future<void> pickGalleryPhotos() async {
    final remaining = AiConfig.maxBookPhotosPerRequest - state.photos.length;
    if (remaining <= 0) {
      state = state.copyWith(
        errorMessage: '写真は最大${AiConfig.maxBookPhotosPerRequest}枚まで選択できます。',
      );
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
      if (files.isEmpty || !ref.mounted) {
        return;
      }
      final compressor = ref.read(recipeImageCompressorProvider);
      final targetFiles = files.take(remaining).toList(growable: false);
      final indexedResults = List<RecipePhotoInput?>.filled(
        targetFiles.length,
        null,
      );
      // 低スペック端末での一時的なメモリスパイクを抑えつつ、選択順序を維持して読み込み・圧縮する
      await runWithConcurrencyLimit<int>(
        items: [for (var i = 0; i < targetFiles.length; i++) i],
        concurrencyLimit: 2,
        shouldContinue: () => ref.mounted,
        task: (idx) async {
          final photo = await readPickedPhoto(
            targetFiles[idx],
            compressor: compressor,
            maxDimension: AiConfig.ocrImageMaxDimension,
          );
          indexedResults[idx] = photo;
        },
      );
      if (!ref.mounted) {
        return;
      }
      final added = indexedResults.whereType<RecipePhotoInput>().toList(
        growable: false,
      );
      state = state.copyWith(
        photos: [...state.photos, ...added],
        errorMessage: null,
      );
    } catch (_) {
      if (!ref.mounted) {
        return;
      }
      state = state.copyWith(
        errorMessage: '写真の選択に失敗しました。権限を確認してください。',
      );
    }
  }

  void removePhoto(int index) {
    if (index < 0 || index >= state.photos.length || state.isBusy) {
      return;
    }
    final next = [...state.photos]..removeAt(index);
    state = state.copyWith(photos: next);
  }

  void setSelectedStyle(RecipeImageStyle style) {
    if (state.isBusy) {
      return;
    }
    state = state.copyWith(selectedStyle: style);
  }

  void setUseBookPhotoForThumbnail(bool value) {
    if (state.isBusy) {
      return;
    }
    state = state.copyWith(useBookPhotoForThumbnail: value);
  }

  void toggleCandidateSelected(int index, bool selected) {
    if (index < 0 || index >= state.candidates.length || state.isBusy) {
      return;
    }
    final target = state.candidates[index];
    if (target.isSaved) {
      return;
    }
    final next = [...state.candidates];
    next[index] = target.copyWith(selected: selected);
    state = state.copyWith(candidates: next);
  }

  /// 「フォームで編集」画面で保存完了した場合に候補を登録済みに更新する。
  void markCandidateSaved(int index, String recipeId) {
    if (index < 0 || index >= state.candidates.length) {
      return;
    }
    final next = [...state.candidates];
    next[index] = next[index].copyWith(
      selected: false,
      savedRecipeId: recipeId,
    );
    state = state.copyWith(candidates: next);
  }

  /// 「フォームで編集」から戻った際、生成済みサムネイルがあれば対象レシピへ保存する。
  ///
  /// 実行中は `isSaving` を立てて画面全体の操作を抑止し、状態競合を防止する。
  /// 失敗した場合はユーザー向けエラーメッセージを返す（成功またはサムネなしは `null`）。
  Future<String?> attachThumbnailToSavedRecipe(
    int index,
    String recipeId,
  ) async {
    if (index < 0 || index >= state.candidates.length) {
      return null;
    }
    final candidate = state.candidates[index];
    final thumbnail = candidate.thumbnail;
    if (thumbnail == null) {
      return null;
    }
    state = state.copyWith(
      isSaving: true,
      statusMessage: 'サムネイル画像を保存しています...',
    );
    try {
      await ref.read(recipeImageUpdaterProvider).saveGeneratedThumbnail(
        recipe: candidate.extracted.recipe.copyWith(id: recipeId),
        bytes: thumbnail.bytes,
        mimeType: thumbnail.mimeType,
        prompt: thumbnail.prompt,
      );
      // アップロード完了後はメモリ滞留を抑えるため保持中のバイト列を解放する
      if (ref.mounted) {
        _updateCandidate(
          index,
          (current) => current.copyWith(thumbnail: null),
        );
      }
      return null;
    } on RecipeFailure catch (e) {
      return e.message;
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('attachThumbnailToSavedRecipe error: $e\n$st');
      }
      return 'サムネイル画像の保存に失敗しました。';
    } finally {
      if (ref.mounted) {
        state = state.copyWith(isSaving: false, statusMessage: null);
      }
    }
  }

  /// 添付写真からレシピを AI 抽出する。
  ///
  /// 課金対象の画像生成は仕様書 6.2「明示的ユーザー操作のみ実行」に従い、ここでは自動実行しない。
  Future<void> extractRecipes({
    required String bookTitleHint,
    required String bookPageHint,
  }) async {
    if (state.photos.isEmpty || state.isBusy) {
      return;
    }

    final usageWarning = _checkMonthlyExtractLimit();

    state = state.copyWith(
      isExtracting: true,
      errorMessage: null,
      statusMessage: usageWarning != null
          ? '写真からレシピを読み取っています...（$usageWarning）'
          : '写真からレシピを読み取っています...',
    );

    try {
      final extracted = await ref
          .read(recipeAiServiceProvider)
          .extractRecipesFromBookPhotos(
            List.unmodifiable(state.photos),
            bookTitleHint: bookTitleHint,
            bookPageHint: bookPageHint,
          );
      final uid = await resolveCurrentUid(ref);
      if (uid != null) {
        await ref.read(aiUsageTrackerProvider).recordExtractUsage(uid);
      }
      if (!ref.mounted) {
        return;
      }
      state = state.copyWith(
        candidates: extracted
            .map((item) => ExtractedCandidateState(extracted: item))
            .toList(),
        isExtracting: false,
        statusMessage: null,
      );
    } on RecipeAiFailure catch (e) {
      if (!ref.mounted) {
        return;
      }
      state = state.copyWith(
        errorMessage: e.message,
        statusMessage: null,
        isExtracting: false,
      );
    } catch (_) {
      if (!ref.mounted) {
        return;
      }
      state = state.copyWith(
        errorMessage: 'レシピの読み取りに失敗しました。通信環境を確認して再試行してください。',
        statusMessage: null,
        isExtracting: false,
      );
    }
  }

  /// 指定インデックスの候補についてサムネイル画像を1枚生成する。
  ///
  /// 成功した場合は `true`、失敗・スキップした場合は `false` を返す。
  Future<bool> generateThumbnailForCandidate(
    int index, {
    required String customPrompt,
    bool recordUsage = true,
  }) async {
    if (index < 0 || index >= state.candidates.length) {
      return false;
    }
    final candidate = state.candidates[index];
    if (candidate.isGeneratingImage || candidate.isSaved || state.isSaving) {
      return false;
    }

    final usageWarning = _checkMonthlyImageGenLimit();
    _updateCandidate(
      index,
      (current) => current.copyWith(isGeneratingImage: true, imageError: null),
    );
    if (recordUsage && usageWarning != null) {
      state = state.copyWith(statusMessage: usageWarning);
    }

    try {
      final generated = await ref
          .read(recipeAiServiceProvider)
          .generateRecipeThumbnail(
            recipe: candidate.extracted.recipe,
            referencePhotos: state.useBookPhotoForThumbnail
                ? List.unmodifiable(state.photos)
                : const [],
            description: candidate.extracted.description,
            visualHint: candidate.extracted.visualHint,
            style: state.selectedStyle,
            customPrompt: customPrompt,
          );
      // メモリ滞留を抑えるため、非圧縮バイト列は状態保持前にリサイズ・圧縮する
      final compressedThumb = await ref
          .read(recipeImageCompressorProvider)
          .compressForUpload(
            bytes: generated.bytes,
            mimeType: generated.mimeType,
          );
      final storedThumbnail = GeneratedRecipeImage(
        bytes: compressedThumb.bytes,
        mimeType: compressedThumb.mimeType,
        prompt: generated.prompt,
      );
      if (recordUsage) {
        final uid = await resolveCurrentUid(ref);
        if (uid != null) {
          await ref.read(aiUsageTrackerProvider).recordImageGenUsage(uid);
        }
      }
      if (!ref.mounted) {
        return false;
      }
      _updateCandidate(
        index,
        (current) => current.copyWith(
          thumbnail: storedThumbnail,
          isGeneratingImage: false,
          imageError: null,
        ),
      );
      if (recordUsage && usageWarning != null) {
        state = state.copyWith(statusMessage: null);
      }
      return true;
    } on RecipeAiFailure catch (e) {
      if (!ref.mounted) {
        return false;
      }
      _updateCandidate(
        index,
        (current) => current.copyWith(
          isGeneratingImage: false,
          imageError: e.message,
        ),
      );
      if (recordUsage && usageWarning != null) {
        state = state.copyWith(statusMessage: null);
      }
      return false;
    } catch (_) {
      if (!ref.mounted) {
        return false;
      }
      _updateCandidate(
        index,
        (current) => current.copyWith(
          isGeneratingImage: false,
          imageError: '画像生成に失敗しました。',
        ),
      );
      if (recordUsage && usageWarning != null) {
        state = state.copyWith(statusMessage: null);
      }
      return false;
    }
  }

  /// 選択中かつ未保存の候補について、制限付き並列でサムネイルを一括生成する。
  ///
  /// トランザクション競合を避けるため、生成回数はバッチ完了後にまとめて1回加算する。
  Future<void> generateSelectedThumbnails({
    required String customPrompt,
  }) async {
    if (state.isBusy) {
      return;
    }
    final targetIndices = <int>[
      for (var i = 0; i < state.candidates.length; i++)
        if (state.candidates[i].selected && !state.candidates[i].isSaved) i,
    ];
    if (targetIndices.isEmpty) {
      state = state.copyWith(errorMessage: 'サムネを生成するレシピを選択してください。');
      return;
    }

    final usageWarning = _checkMonthlyImageGenLimit();
    final total = targetIndices.length;
    var completed = 0;
    var successCount = 0;

    state = state.copyWith(
      isGeneratingAll: true,
      errorMessage: null,
      statusMessage: usageWarning != null
          ? 'サムネイル画像を生成中... (0 / $total)（$usageWarning）'
          : 'サムネイル画像を生成中... (0 / $total)',
    );

    try {
      await runWithConcurrencyLimit<int>(
        items: targetIndices,
        concurrencyLimit: AiConfig.maxParallelImageGen,
        shouldContinue: () => ref.mounted,
        task: (index) async {
          final ok = await generateThumbnailForCandidate(
            index,
            customPrompt: customPrompt,
            recordUsage: false,
          );
          if (ok) {
            successCount++;
          }
          completed++;
          if (ref.mounted) {
            state = state.copyWith(
              statusMessage: usageWarning != null
                  ? 'サムネイル画像を生成中... ($completed / $total)（$usageWarning）'
                  : 'サムネイル画像を生成中... ($completed / $total)',
            );
          }
        },
      );
    } finally {
      if (successCount > 0) {
        final uid = await resolveCurrentUid(ref);
        if (uid != null) {
          await ref
              .read(aiUsageTrackerProvider)
              .recordImageGenUsage(uid, count: successCount);
        }
      }
      if (ref.mounted) {
        state = state.copyWith(isGeneratingAll: false, statusMessage: null);
      }
    }
  }

  /// 選択中かつ未保存のレシピを制限付き並列で保存する。
  ///
  /// 途中で失敗しても保存済み候補は [ExtractedCandidateState.savedRecipeId] が記録されるため、
  /// 再試行時に重複登録が発生しない。
  Future<BookImportSaveResult?> saveSelectedRecipes() async {
    final targetIndices = <int>[
      for (var i = 0; i < state.candidates.length; i++)
        if (state.candidates[i].selected && !state.candidates[i].isSaved) i,
    ];
    if (targetIndices.isEmpty || state.isBusy) {
      return null;
    }

    final total = targetIndices.length;
    state = state.copyWith(
      isSaving: true,
      errorMessage: null,
      statusMessage: 'レシピを保存しています... (0 / $total)',
    );

    final updater = ref.read(recipeImageUpdaterProvider);
    final createdIds = <String>[];
    var imageUploadFailedCount = 0;
    var failedCount = 0;
    var completed = 0;
    String? firstErrorMessage;

    await runWithConcurrencyLimit<int>(
      items: targetIndices,
      concurrencyLimit: AiConfig.maxParallelRecipeSave,
      // 1件失敗した時点で後続の新規保存開始を止める（既に開始済みの並列タスクは整合性のため完了させる）
      shouldContinue: () => ref.mounted && firstErrorMessage == null,
      task: (index) async {
        final candidate = state.candidates[index];
        try {
          final result = await updater.createRecipeWithOptionalThumbnail(
            recipe: candidate.extracted.recipe,
            thumbnail: candidate.thumbnail,
          );
          createdIds.add(result.recipeId);
          if (result.thumbnailUploadFailed) {
            imageUploadFailedCount++;
          }
          if (ref.mounted) {
            markCandidateSaved(index, result.recipeId);
            // 保存完了後のサムネイルバイト列はメモリ解放する
            _updateCandidate(
              index,
              (current) => current.copyWith(thumbnail: null),
            );
          }
        } on RecipeFailure catch (e) {
          failedCount++;
          firstErrorMessage ??= e.message;
        } catch (e, st) {
          if (kDebugMode) {
            debugPrint('saveSelectedRecipes error: $e\n$st');
          }
          failedCount++;
          firstErrorMessage ??= 'レシピの保存に失敗しました。通信環境を確認して再試行してください。';
        } finally {
          completed++;
          if (ref.mounted) {
            state = state.copyWith(
              statusMessage: 'レシピを保存しています... ($completed / $total)',
            );
          }
        }
      },
    );

    if (!ref.mounted) {
      return null;
    }

    final unprocessedCount = total - createdIds.length;
    final displayErrorMessage = failedCount > 1 && firstErrorMessage != null
        ? '$firstErrorMessage（失敗: $failedCount件）'
        : firstErrorMessage;

    state = state.copyWith(
      isSaving: false,
      statusMessage: null,
      errorMessage: displayErrorMessage,
    );
    return BookImportSaveResult(
      createdIds: createdIds,
      imageUploadFailedCount: imageUploadFailedCount,
      failedCount: failedCount,
      unprocessedCount: unprocessedCount,
      errorMessage: displayErrorMessage,
    );
  }

  void _updateCandidate(
    int index,
    ExtractedCandidateState Function(ExtractedCandidateState) updater,
  ) {
    if (index < 0 || index >= state.candidates.length) {
      return;
    }
    final next = [...state.candidates];
    next[index] = updater(next[index]);
    state = state.copyWith(candidates: next);
  }

  String? _checkMonthlyExtractLimit() {
    final usage = ref.read(currentAppUserProvider).value?.monthlyAiUsage;
    if (usage != null &&
        usage.extractCount >= AiConfig.monthlyExtractSoftLimit) {
      return AiConfig.extractSoftLimitWarning;
    }
    return null;
  }

  String? _checkMonthlyImageGenLimit() {
    final usage = ref.read(currentAppUserProvider).value?.monthlyAiUsage;
    if (usage != null &&
        usage.imageGenCount >= AiConfig.monthlyImageGenSoftLimit) {
      return AiConfig.imageGenSoftLimitWarning;
    }
    return null;
  }
}
