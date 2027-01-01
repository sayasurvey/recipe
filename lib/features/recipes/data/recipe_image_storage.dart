import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_utils.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';

/// アップロード済みレシピ画像の保存結果。
class UploadedRecipeImage {
  const UploadedRecipeImage({
    required this.downloadUrl,
    required this.storagePath,
  });

  final String downloadUrl;
  final String storagePath;
}

/// Cloud Storage のレシピ画像保存・削除を扱うリポジトリ抽象。
abstract interface class RecipeImageStorage {
  Future<UploadedRecipeImage> uploadRecipeImage({
    required String uid,
    required String recipeId,
    required Uint8List bytes,
    required String mimeType,
  });

  /// `users/{ownerUid}/recipes/{fileName}` のパスとパストラバーサルを検証して削除する。
  Future<void> deleteByPath(
    String storagePath, {
    required String ownerUid,
  });
}

/// Cloud Storage for Firebase 実装（`users/{uid}/recipes/...` へ保存）。
class FirebaseRecipeImageStorage implements RecipeImageStorage {
  FirebaseRecipeImageStorage({
    FirebaseStorage? storage,
    RecipeImageCompressor? compressor,
    int Function()? nowMillis,
  }) : _storage = storage ?? FirebaseStorage.instance,
       _compressor = compressor ?? const FlutterImageCompressor(),
       _nowMillis = nowMillis ?? _defaultNowMillis;

  final FirebaseStorage _storage;
  final RecipeImageCompressor _compressor;
  final int Function() _nowMillis;

  static int _defaultNowMillis() => DateTime.now().millisecondsSinceEpoch;

  @override
  Future<UploadedRecipeImage> uploadRecipeImage({
    required String uid,
    required String recipeId,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    if (!RecipeRepository.isValidDocumentId(uid) ||
        !RecipeRepository.isValidDocumentId(recipeId)) {
      throw const RecipeFailure('画像の保存先が不正です。');
    }
    if (bytes.isEmpty) {
      throw const RecipeFailure('アップロードする画像データが空です。');
    }

    final normalizedInputMime = normalizeImageMimeType(mimeType);
    if (normalizedInputMime == null) {
      throw const RecipeFailure('対応していない画像形式です。');
    }

    // 自己申告 MIME だけでなくマジックバイトで実体形式を検証する
    final detectedInputMime = detectImageMimeTypeFromBytes(bytes);
    if (detectedInputMime == null) {
      throw const RecipeFailure('対応していない画像形式です。');
    }

    final compressed = await _compressor.compressForUpload(
      bytes: bytes,
      mimeType: detectedInputMime,
    );

    if (compressed.bytes.length >= AiConfig.maxUploadImageBytes) {
      throw const RecipeFailure('画像サイズが大きすぎます（5MB未満にしてください）。');
    }

    final detectedOutputMime = detectImageMimeTypeFromBytes(compressed.bytes);
    if (detectedOutputMime == null) {
      throw const RecipeFailure('対応していない画像形式です。');
    }
    final safeMime = detectedOutputMime;
    final extension = extensionForImageMimeType(safeMime);
    final timestamp = _nowMillis();
    final storagePath = 'users/$uid/recipes/${recipeId}_$timestamp.$extension';

    try {
      final ref = _storage.ref(storagePath);
      await ref.putData(
        compressed.bytes,
        SettableMetadata(contentType: safeMime),
      );
      final downloadUrl = await ref.getDownloadURL();
      return UploadedRecipeImage(
        downloadUrl: downloadUrl,
        storagePath: storagePath,
      );
    } on FirebaseException catch (e) {
      throw RecipeFailure(
        mapStorageError(e),
        code: e.code,
      );
    } catch (_) {
      throw const RecipeFailure('画像のアップロードに失敗しました。');
    }
  }

  @override
  Future<void> deleteByPath(
    String storagePath, {
    required String ownerUid,
  }) async {
    final trimmedPath = storagePath.trim();
    final expectedPrefix = 'users/$ownerUid/recipes/';
    if (trimmedPath.isEmpty ||
        !RecipeRepository.isValidDocumentId(ownerUid) ||
        trimmedPath.contains('..') ||
        !trimmedPath.startsWith(expectedPrefix)) {
      return;
    }
    final fileName = trimmedPath.substring(expectedPrefix.length);
    if (fileName.isEmpty || fileName.contains('/')) {
      return;
    }
    try {
      await _storage.ref(trimmedPath).delete();
    } on FirebaseException catch (e) {
      if (e.code == 'object-not-found') {
        return;
      }
      // 古いサムネイル削除失敗は致命的ではないため握りつぶす
      // TODO(observability): Crashlytics 導入後は非致命的エラーとして記録する
      if (kDebugMode) {
        debugPrint('deleteByPath failed ($trimmedPath): $e');
      }
    }
  }

  /// Firebase Storage のエラーコードをユーザー向け文言へ変換する。
  static String mapStorageError(FirebaseException e) {
    return switch (e.code) {
      'unauthorized' || 'permission-denied' =>
        '画像の保存権限がありません。再度ログインしてください。',
      'canceled' => '画像のアップロードがキャンセルされました。',
      _ => '画像のアップロードに失敗しました。接続を確認して再試行してください。',
    };
  }
}
