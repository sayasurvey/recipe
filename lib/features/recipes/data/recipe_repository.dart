import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:recipe_pocket/core/constants/firestore_collections.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_utils.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe_validator.dart';

/// レシピ操作時に発生するユーザー向けエラー。
class RecipeFailure implements Exception {
  const RecipeFailure(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => message;
}

/// Cloud Firestore の `users/{uid}/recipes` を扱うリポジトリ。
class RecipeRepository {
  RecipeRepository({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;

  /// レシピ一覧購読のデフォルト取得件数上限。
  static const int defaultRecipesLimit = 100;

  /// Firestore の WriteBatch 1回あたりの最大操作件数。
  static const int maxBatchDeleteSize = 500;

  final FirebaseFirestore _firestore;

  CollectionReference<Map<String, dynamic>> _recipesCollection(String uid) {
    return _firestore
        .collection(FirestoreCollections.users)
        .doc(uid)
        .collection(FirestoreCollections.recipes);
  }

  /// ユーザーのレシピ一覧を更新日時の降順でリアルタイム購読する。
  ///
  /// 現フェーズでは読み取り件数抑制のためデフォルト [defaultRecipesLimit]（100件）を適用する。
  /// 100件超の閲覧（カーソルベースページネーション）および複合クエリ用インデックス定義は次フェーズで対応予定。
  Stream<List<Recipe>> watchRecipes(
    String uid, {
    int? limit = defaultRecipesLimit,
  }) {
    if (!isValidDocumentId(uid)) {
      return Stream.error(const RecipeFailure('ユーザーIDが不正です。'));
    }
    Query<Map<String, dynamic>> query = _recipesCollection(
      uid,
    ).orderBy('updatedAt', descending: true);
    if (limit != null) {
      query = query.limit(limit);
    }
    return query.snapshots().map(
      (snapshot) => snapshot.docs
          .map(Recipe.fromFirestore)
          .toList(growable: false),
    );
  }

  /// 指定されたレシピ1件をリアルタイム購読する。
  Stream<Recipe?> watchRecipe(String uid, String recipeId) {
    if (!isValidDocumentId(uid)) {
      return Stream.error(const RecipeFailure('ユーザーIDが不正です。'));
    }
    if (!isValidDocumentId(recipeId)) {
      return Stream.error(const RecipeFailure('対象のレシピIDが不正です。'));
    }
    return _recipesCollection(uid).doc(recipeId).snapshots().map((doc) {
      if (!doc.exists) {
        return null;
      }
      return Recipe.fromFirestore(doc);
    });
  }

  /// 新規レシピを登録し、採番されたドキュメントIDを返す。
  Future<String> createRecipe(String uid, Recipe recipe) async {
    if (!isValidDocumentId(uid)) {
      throw const RecipeFailure('ユーザーIDが不正です。');
    }
    final normalizedFolderIds = normalizeAndValidateFolderIds(recipe.folderIds);
    final sanitizedRecipe = recipe.copyWith(folderIds: normalizedFolderIds);
    _validateForSave(sanitizedRecipe);

    try {
      final docRef = _recipesCollection(uid).doc();
      final payload = sanitizedRecipe.copyWith(id: docRef.id).toFirestoreMap()
        ..['createdAt'] = FieldValue.serverTimestamp()
        ..['updatedAt'] = FieldValue.serverTimestamp();

      await docRef.set(payload);
      return docRef.id;
    } on FirebaseException catch (e) {
      throw _mapFirebaseException(e, fallback: 'レシピの登録に失敗しました。');
    } catch (_) {
      throw const RecipeFailure('レシピの登録に失敗しました。時間をおいて再試行してください。');
    }
  }

  /// 既存レシピを更新する。
  ///
  /// `createdAt` やフォーム非編集項目（`cookedCount` / `lastCookedAt` /
  /// `folderIds` / `imageUrl` 等）を上書きしないよう部分更新を行う。
  /// [includeFolderIds] を `true` にすると `folderIds` も同一リクエストでアトミックに更新する。
  Future<void> updateRecipe(
    String uid,
    Recipe recipe, {
    bool includeFolderIds = false,
  }) async {
    if (!isValidDocumentId(uid)) {
      throw const RecipeFailure('ユーザーIDが不正です。');
    }
    if (!isValidDocumentId(recipe.id)) {
      throw const RecipeFailure('更新対象のレシピが見つかりません。');
    }
    final sanitizedRecipe = includeFolderIds
        ? recipe.copyWith(
            folderIds: normalizeAndValidateFolderIds(recipe.folderIds),
          )
        : recipe;
    _validateForSave(sanitizedRecipe);

    try {
      final docRef = _recipesCollection(uid).doc(sanitizedRecipe.id);
      final payload = sanitizedRecipe.toEditableFirestoreMap(
        includeFolderIds: includeFolderIds,
      )..['updatedAt'] = FieldValue.serverTimestamp();

      await docRef.update(payload);
    } on FirebaseException catch (e) {
      throw _mapFirebaseException(e, fallback: 'レシピの更新に失敗しました。');
    } catch (_) {
      throw const RecipeFailure('レシピの更新に失敗しました。時間をおいて再試行してください。');
    }
  }

  /// レシピのサムネイル画像メタデータのみを部分更新する。
  Future<void> updateRecipeImage(
    String uid, {
    required String recipeId,
    required String imageUrl,
    required String imageStoragePath,
    required RecipeImageSource imageSource,
    String? imagePrompt,
  }) async {
    if (!isValidDocumentId(uid)) {
      throw const RecipeFailure('ユーザーIDが不正です。');
    }
    if (!isValidDocumentId(recipeId)) {
      throw const RecipeFailure('更新対象のレシピが見つかりません。');
    }
    final normalizedUrl = imageUrl.trim();
    if (!isSafeImageUrl(normalizedUrl)) {
      throw const RecipeFailure('画像URLが不正です。');
    }
    final normalizedStoragePath = imageStoragePath.trim();
    final expectedPrefix = 'users/$uid/recipes/';
    if (normalizedStoragePath.isEmpty ||
        !normalizedStoragePath.startsWith(expectedPrefix) ||
        normalizedStoragePath.contains('..')) {
      throw const RecipeFailure('画像保存パスが不正です。');
    }
    final trimmedPrompt = imagePrompt?.trim();
    final safePrompt = (trimmedPrompt == null || trimmedPrompt.isEmpty)
        ? null
        : (trimmedPrompt.length > Recipe.maxImagePromptLength
              ? trimmedPrompt.substring(0, Recipe.maxImagePromptLength)
              : trimmedPrompt);

    try {
      await _recipesCollection(uid).doc(recipeId).update({
        'imageUrl': normalizedUrl,
        'imageStoragePath': normalizedStoragePath,
        'imageSource': imageSource.value,
        'imagePrompt': safePrompt,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } on FirebaseException catch (e) {
      throw _mapFirebaseException(e, fallback: 'サムネイル画像の更新に失敗しました。');
    } catch (_) {
      throw const RecipeFailure('サムネイル画像の更新に失敗しました。時間をおいて再試行してください。');
    }
  }

  /// レシピのお気に入り状態のみを部分更新する。
  Future<void> updateRecipeFavorite(
    String uid, {
    required String recipeId,
    required bool isFavorite,
  }) async {
    if (!isValidDocumentId(uid)) {
      throw const RecipeFailure('ユーザーIDが不正です。');
    }
    if (!isValidDocumentId(recipeId)) {
      throw const RecipeFailure('更新対象のレシピが見つかりません。');
    }

    try {
      await _recipesCollection(uid).doc(recipeId).update({
        'isFavorite': isFavorite,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } on FirebaseException catch (e) {
      throw _mapFirebaseException(e, fallback: 'お気に入りの更新に失敗しました。');
    } catch (_) {
      throw const RecipeFailure('お気に入りの更新に失敗しました。時間をおいて再試行してください。');
    }
  }

  /// `folderIds` をトリム・重複排除・件数上限・ドキュメントID検証する共通ヘルパー。
  static List<String> normalizeAndValidateFolderIds(List<String> folderIds) {
    final normalizedIds = folderIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList(growable: false);
    if (normalizedIds.length > Recipe.maxFolderIds) {
      throw RecipeFailure('フォルダは${Recipe.maxFolderIds}件以内で指定してください。');
    }
    for (final folderId in normalizedIds) {
      if (!isValidDocumentId(folderId)) {
        throw const RecipeFailure('指定されたフォルダIDが不正です。');
      }
    }
    return normalizedIds;
  }

  /// レシピの所属フォルダID一覧のみを部分更新する。
  Future<void> updateRecipeFolders(
    String uid, {
    required String recipeId,
    required List<String> folderIds,
  }) async {
    if (!isValidDocumentId(uid)) {
      throw const RecipeFailure('ユーザーIDが不正です。');
    }
    if (!isValidDocumentId(recipeId)) {
      throw const RecipeFailure('更新対象のレシピが見つかりません。');
    }
    final normalizedIds = normalizeAndValidateFolderIds(folderIds);

    try {
      await _recipesCollection(uid).doc(recipeId).update({
        'folderIds': normalizedIds,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    } on FirebaseException catch (e) {
      throw _mapFirebaseException(e, fallback: 'フォルダ設定の更新に失敗しました。');
    } catch (_) {
      throw const RecipeFailure('フォルダ設定の更新に失敗しました。時間をおいて再試行してください。');
    }
  }

  /// レシピを削除する。
  Future<void> deleteRecipe(String uid, String recipeId) async {
    if (!isValidDocumentId(uid)) {
      throw const RecipeFailure('ユーザーIDが不正です。');
    }
    if (!isValidDocumentId(recipeId)) {
      throw const RecipeFailure('削除対象のレシピが見つかりません。');
    }
    try {
      await _recipesCollection(uid).doc(recipeId).delete();
    } on FirebaseException catch (e) {
      throw _mapFirebaseException(e, fallback: 'レシピの削除に失敗しました。');
    } catch (_) {
      throw const RecipeFailure('レシピの削除に失敗しました。時間をおいて再試行してください。');
    }
  }

  /// 複数のレシピを WriteBatch で一括削除する。
  ///
  /// Firestore の 1 バッチ上限（[maxBatchDeleteSize] 件）を超える場合は複数バッチに分割してコミットする。
  /// 分割コミットはアトミックではないため、2バッチ目以降で失敗した場合は部分的に削除された状態になり得る。
  /// （現行の一覧取得上限 [defaultRecipesLimit] = 100件の範囲では1バッチで完了する）
  Future<void> deleteRecipes(String uid, List<String> recipeIds) async {
    if (!isValidDocumentId(uid)) {
      throw const RecipeFailure('ユーザーIDが不正です。');
    }
    final uniqueIds = recipeIds.toSet().toList(growable: false);
    if (uniqueIds.isEmpty) {
      return;
    }
    for (final recipeId in uniqueIds) {
      if (!isValidDocumentId(recipeId)) {
        throw const RecipeFailure('削除対象のレシピが見つかりません。');
      }
    }
    try {
      final collection = _recipesCollection(uid);
      for (var i = 0; i < uniqueIds.length; i += maxBatchDeleteSize) {
        final end = (i + maxBatchDeleteSize < uniqueIds.length)
            ? i + maxBatchDeleteSize
            : uniqueIds.length;
        final batch = _firestore.batch();
        for (var j = i; j < end; j++) {
          batch.delete(collection.doc(uniqueIds[j]));
        }
        await batch.commit();
      }
    } on FirebaseException catch (e) {
      throw _mapFirebaseException(e, fallback: 'レシピの削除に失敗しました。');
    } catch (_) {
      throw const RecipeFailure('レシピの削除に失敗しました。時間をおいて再試行してください。');
    }
  }

  /// Firestore のドキュメントID（UID や recipeId 等）として安全か検証する。
  static bool isValidDocumentId(String id) {
    return id.isNotEmpty && !id.contains('/') && id != '.' && id != '..';
  }

  void _validateForSave(Recipe recipe) {
    final error = RecipeValidator.validateForSave(recipe);
    if (error != null) {
      throw RecipeFailure(error);
    }
  }

  RecipeFailure _mapFirebaseException(
    FirebaseException error, {
    required String fallback,
  }) {
    switch (error.code) {
      case 'permission-denied':
        return RecipeFailure('保存権限がありません。再度ログインしてください。', code: error.code);
      case 'unavailable':
        return RecipeFailure(
          'ネットワークに接続できませんでした。接続を確認して再試行してください。',
          code: error.code,
        );
      case 'not-found':
        return RecipeFailure('対象のレシピが見つかりませんでした。', code: error.code);
      default:
        return RecipeFailure(fallback, code: error.code);
    }
  }
}
