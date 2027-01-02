import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/recipes/data/ai_usage_tracker.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_service.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_storage.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_utils.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';
import 'package:recipe_pocket/features/recipes/data/web_recipe_extractor.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';

/// [RecipeAiService] の Provider（テスト時にオーバーライド可能）。
final recipeAiServiceProvider = Provider<RecipeAiService>((ref) {
  return FirebaseRecipeAiService();
});

/// [RecipeImageCompressor] の Provider（テスト時にオーバーライド可能）。
final recipeImageCompressorProvider = Provider<RecipeImageCompressor>((ref) {
  return const FlutterImageCompressor();
});

/// [RecipeImageStorage] の Provider（テスト時にオーバーライド可能）。
final recipeImageStorageProvider = Provider<RecipeImageStorage>((ref) {
  return FirebaseRecipeImageStorage(
    compressor: ref.watch(recipeImageCompressorProvider),
  );
});

/// [AiUsageTracker] の Provider（テスト時にオーバーライド可能）。
final aiUsageTrackerProvider = Provider<AiUsageTracker>((ref) {
  return FirestoreAiUsageTracker();
});

/// [ImagePicker] の Provider（テスト時にオーバーライド可能）。
final imagePickerProvider = Provider<ImagePicker>((ref) {
  return ImagePicker();
});

/// [WebRecipeFetcher] の Provider（テスト時にオーバーライド可能）。
final webRecipeFetcherProvider = Provider<WebRecipeFetcher>((ref) {
  final fetcher = HttpWebRecipeFetcher();
  ref.onDispose(fetcher.close);
  return fetcher;
});

/// 生成済みサムネイルを Cloud Storage へ保存し、レシピドキュメントを更新するヘルパー。
final recipeImageUpdaterProvider = Provider<RecipeImageUpdater>((ref) {
  return RecipeImageUpdater(ref);
});

/// 新規レシピと任意サムネイルの保存結果。
class CreatedRecipeResult {
  const CreatedRecipeResult({
    required this.recipeId,
    this.thumbnailUploadFailed = false,
    this.thumbnailErrorMessage,
  });

  final String recipeId;
  final bool thumbnailUploadFailed;
  final String? thumbnailErrorMessage;
}

class RecipeImageUpdater {
  const RecipeImageUpdater(this._ref);

  /// 一括画像削除のデフォルト同時実行数。
  static const int defaultImageDeleteConcurrency = 5;

  /// 一括画像削除時の1件あたりデフォルトタイムアウト。
  static const Duration defaultImageDeleteTimeout = Duration(seconds: 15);

  final Ref _ref;

  /// 既存レシピのサムネイル画像をアップロードして Firestore を更新する。
  ///
  /// Firestore 更新に失敗した場合は、孤立ファイル防止のため直前にアップロードした画像を削除する。
  Future<UploadedRecipeImage> saveRecipeThumbnail({
    required Recipe recipe,
    required Uint8List bytes,
    required String mimeType,
    String? prompt,
    RecipeImageSource imageSource = RecipeImageSource.aiGenerated,
  }) async {
    final uid = await resolveCurrentUid(_ref);
    if (uid == null) {
      throw const RecipeFailure('ログイン状態を確認できませんでした。再度ログインしてください。');
    }

    final storage = _ref.read(recipeImageStorageProvider);
    final uploaded = await storage.uploadRecipeImage(
      uid: uid,
      recipeId: recipe.id,
      bytes: bytes,
      mimeType: mimeType,
    );

    try {
      await _ref.read(recipeRepositoryProvider).updateRecipeImage(
        uid,
        recipeId: recipe.id,
        imageUrl: uploaded.downloadUrl,
        imageStoragePath: uploaded.storagePath,
        imageSource: imageSource,
        imagePrompt: imageSource == RecipeImageSource.aiGenerated
            ? prompt
            : null,
      );
    } catch (_) {
      await storage.deleteByPath(uploaded.storagePath, ownerUid: uid);
      rethrow;
    }

    final oldPath = recipe.imageStoragePath;
    if (oldPath != null && oldPath.isNotEmpty && oldPath != uploaded.storagePath) {
      // 旧画像削除は致命的ではないため保存完了レスポンスをブロックしない
      unawaited(storage.deleteByPath(oldPath, ownerUid: uid));
    }

    return uploaded;
  }

  /// 現在の認証済みユーザー UID を共通経路で取得する。
  Future<String?> resolveUid() => resolveCurrentUid(_ref);

  /// 対象レシピに Storage 画像が紐付いていれば安全に削除する。
  ///
  /// 一括削除などでは呼び出し元で取得した [ownerUid] を渡すことで、
  /// 毎回の UID 解決（`resolveCurrentUid`）を省略できる。
  Future<void> deleteRecipeImageIfPresent(
    Recipe recipe, {
    String? ownerUid,
  }) async {
    final imagePath = recipe.imageStoragePath;
    if (imagePath == null || imagePath.isEmpty) {
      return;
    }
    final uid = ownerUid ?? await resolveCurrentUid(_ref);
    if (uid == null || uid.isEmpty) {
      return;
    }
    await _ref
        .read(recipeImageStorageProvider)
        .deleteByPath(imagePath, ownerUid: uid);
  }

  /// 複数レシピに紐付く Storage 画像を、UID 解決を1回に抑え並列数を制限して削除する。
  ///
  /// 1件ごとの失敗・タイムアウトは捕捉して残りの削除を継続し、失敗したレシピID一覧を返す。
  Future<List<String>> deleteRecipeImagesWithLimit(
    List<Recipe> targets, {
    int concurrency = defaultImageDeleteConcurrency,
    Duration timeout = defaultImageDeleteTimeout,
  }) async {
    final targetsWithImage = targets
        .where(
          (recipe) =>
              recipe.imageStoragePath != null &&
              recipe.imageStoragePath!.isNotEmpty,
        )
        .toList(growable: false);
    if (targetsWithImage.isEmpty) {
      return const [];
    }

    final ownerUid = await resolveUid();
    if (ownerUid == null || ownerUid.isEmpty) {
      return targetsWithImage.map((r) => r.id).toList(growable: false);
    }

    final safeConcurrency = concurrency < 1 ? 1 : concurrency;
    final failedRecipeIds = <String>[];

    for (var i = 0; i < targetsWithImage.length; i += safeConcurrency) {
      final end = (i + safeConcurrency < targetsWithImage.length)
          ? i + safeConcurrency
          : targetsWithImage.length;
      final chunk = targetsWithImage.sublist(i, end);
      await Future.wait(
        chunk.map((recipe) async {
          try {
            await deleteRecipeImageIfPresent(
              recipe,
              ownerUid: ownerUid,
            ).timeout(timeout);
          } catch (e, st) {
            failedRecipeIds.add(recipe.id);
            // TODO(observability): Crashlytics 導入後は非致命的エラーとして記録する
            if (kDebugMode) {
              debugPrint(
                'failed to delete recipe image (recipeId=${recipe.id}): $e\n$st',
              );
            }
          }
        }),
      );
    }

    return List.unmodifiable(failedRecipeIds);
  }

  /// 新規レシピとサムネイル（任意）をまとめて登録する。
  ///
  /// AI 生成サムネイルは [thumbnail] に、元ページ画像やユーザー写真は [photoThumbnail] に渡す。
  /// レシピ本体の保存が成功したあとにサムネイル画像のアップロードだけが失敗した場合は、
  /// 呼び出し元で再試行による重複登録が起きないよう [CreatedRecipeResult.recipeId] を返す。
  Future<CreatedRecipeResult> createRecipeWithOptionalThumbnail({
    required Recipe recipe,
    GeneratedRecipeImage? thumbnail,
    RecipePhotoInput? photoThumbnail,
    RecipeImageSource imageSource = RecipeImageSource.aiGenerated,
  }) async {
    final uid = await resolveCurrentUid(_ref);
    if (uid == null) {
      throw const RecipeFailure('ログイン状態を確認できませんでした。再度ログインしてください。');
    }

    final repository = _ref.read(recipeRepositoryProvider);
    final recipeId = await repository.createRecipe(uid, recipe);

    final bytes = thumbnail?.bytes ?? photoThumbnail?.bytes;
    final mimeType = thumbnail?.mimeType ?? photoThumbnail?.mimeType;
    final resolvedSource = thumbnail != null
        ? imageSource
        : RecipeImageSource.userPhoto;
    final resolvedPrompt =
        thumbnail != null && resolvedSource == RecipeImageSource.aiGenerated
        ? thumbnail.prompt
        : null;

    if (bytes != null && mimeType != null) {
      final storage = _ref.read(recipeImageStorageProvider);
      UploadedRecipeImage? uploaded;
      try {
        uploaded = await storage.uploadRecipeImage(
          uid: uid,
          recipeId: recipeId,
          bytes: bytes,
          mimeType: mimeType,
        );
        await repository.updateRecipeImage(
          uid,
          recipeId: recipeId,
          imageUrl: uploaded.downloadUrl,
          imageStoragePath: uploaded.storagePath,
          imageSource: resolvedSource,
          imagePrompt: resolvedPrompt,
        );
      } catch (e, st) {
        if (uploaded != null) {
          await storage.deleteByPath(uploaded.storagePath, ownerUid: uid);
        }
        if (kDebugMode) {
          debugPrint('thumbnail upload failed (recipeId=$recipeId): $e\n$st');
        }
        return CreatedRecipeResult(
          recipeId: recipeId,
          thumbnailUploadFailed: true,
          thumbnailErrorMessage: e.toString(),
        );
      }
    }

    return CreatedRecipeResult(recipeId: recipeId);
  }
}
