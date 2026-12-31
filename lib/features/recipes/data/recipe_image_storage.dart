import 'dart:typed_data';

import 'package:firebase_storage/firebase_storage.dart';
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

  Future<void> deleteByPath(String storagePath);
}

/// Cloud Storage for Firebase 実装（`users/{uid}/recipes/...` へ保存）。
class FirebaseRecipeImageStorage implements RecipeImageStorage {
  FirebaseRecipeImageStorage({FirebaseStorage? storage})
    : _storage = storage ?? FirebaseStorage.instance;

  final FirebaseStorage _storage;

  @override
  Future<UploadedRecipeImage> uploadRecipeImage({
    required String uid,
    required String recipeId,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    if (uid.isEmpty || uid.contains('/') || recipeId.isEmpty) {
      throw const RecipeFailure('画像の保存先が不正です。');
    }

    final safeMime = mimeType.startsWith('image/') ? mimeType : 'image/png';
    final extension = switch (safeMime) {
      'image/jpeg' || 'image/jpg' => 'jpg',
      'image/webp' => 'webp',
      _ => 'png',
    };
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final storagePath = 'users/$uid/recipes/${recipeId}_$timestamp.$extension';

    try {
      final ref = _storage.ref(storagePath);
      await ref.putData(
        bytes,
        SettableMetadata(contentType: safeMime),
      );
      final downloadUrl = await ref.getDownloadURL();
      return UploadedRecipeImage(
        downloadUrl: downloadUrl,
        storagePath: storagePath,
      );
    } on FirebaseException catch (e) {
      throw RecipeFailure(
        _mapStorageError(e),
        code: e.code,
      );
    } catch (_) {
      throw const RecipeFailure('画像のアップロードに失敗しました。');
    }
  }

  @override
  Future<void> deleteByPath(String storagePath) async {
    if (storagePath.isEmpty) {
      return;
    }
    try {
      await _storage.ref(storagePath).delete();
    } on FirebaseException catch (e) {
      if (e.code == 'object-not-found') {
        return;
      }
      // 古いサムネイル削除失敗は致命的ではないため握りつぶす
    }
  }

  String _mapStorageError(FirebaseException e) {
    return switch (e.code) {
      'unauthorized' || 'permission-denied' =>
        '画像の保存権限がありません。再度ログインしてください。',
      'canceled' => '画像のアップロードがキャンセルされました。',
      _ => '画像のアップロードに失敗しました。接続を確認して再試行してください。',
    };
  }
}
