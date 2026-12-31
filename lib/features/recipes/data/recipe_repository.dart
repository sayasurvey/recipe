import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';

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

  final FirebaseFirestore _firestore;

  CollectionReference<Map<String, dynamic>> _recipesCollection(String uid) {
    return _firestore.collection('users').doc(uid).collection('recipes');
  }

  /// ユーザーのレシピ一覧を更新日時の降順でリアルタイム購読する。
  Stream<List<Recipe>> watchRecipes(String uid) {
    return _recipesCollection(uid)
        .orderBy('updatedAt', descending: true)
        .snapshots()
        .map(
          (snapshot) => snapshot.docs
              .map(Recipe.fromFirestore)
              .toList(growable: false),
        );
  }

  /// 指定されたレシピ1件をリアルタイム購読する。
  Stream<Recipe?> watchRecipe(String uid, String recipeId) {
    return _recipesCollection(uid).doc(recipeId).snapshots().map((doc) {
      if (!doc.exists) {
        return null;
      }
      return Recipe.fromFirestore(doc);
    });
  }

  /// 新規レシピを登録し、採番されたドキュメントIDを返す。
  Future<String> createRecipe(String uid, Recipe recipe) async {
    _validateForSave(recipe);

    try {
      final docRef = _recipesCollection(uid).doc();
      final payload = recipe.copyWith(id: docRef.id).toFirestoreMap()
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

  /// 既存レシピを更新する（`createdAt` はルール保護のため変更しない）。
  Future<void> updateRecipe(String uid, Recipe recipe) async {
    if (recipe.id.isEmpty) {
      throw const RecipeFailure('更新対象のレシピが見つかりません。');
    }
    _validateForSave(recipe);

    try {
      final docRef = _recipesCollection(uid).doc(recipe.id);
      final payload = recipe.toFirestoreMap()
        ..['updatedAt'] = FieldValue.serverTimestamp();

      await docRef.update(payload);
    } on FirebaseException catch (e) {
      throw _mapFirebaseException(e, fallback: 'レシピの更新に失敗しました。');
    } catch (_) {
      throw const RecipeFailure('レシピの更新に失敗しました。時間をおいて再試行してください。');
    }
  }

  /// レシピを削除する。
  Future<void> deleteRecipe(String uid, String recipeId) async {
    try {
      await _recipesCollection(uid).doc(recipeId).delete();
    } on FirebaseException catch (e) {
      throw _mapFirebaseException(e, fallback: 'レシピの削除に失敗しました。');
    } catch (_) {
      throw const RecipeFailure('レシピの削除に失敗しました。時間をおいて再試行してください。');
    }
  }

  void _validateForSave(Recipe recipe) {
    final title = recipe.title.trim();
    if (title.isEmpty) {
      throw const RecipeFailure('レシピ名を入力してください。');
    }
    if (title.length > Recipe.maxTitleLength) {
      throw const RecipeFailure('レシピ名は200文字以内で入力してください。');
    }
    if (recipe.servings <= 0 || recipe.servings > Recipe.maxServings) {
      throw const RecipeFailure('基準人数は1〜1000の範囲で入力してください。');
    }
    if (recipe.cookingTimeMinutes != null && recipe.cookingTimeMinutes! < 0) {
      throw const RecipeFailure('調理時間は0分以上で入力してください。');
    }
    if (recipe.sourceType == RecipeSourceType.web &&
        recipe.sourceUrl != null &&
        recipe.sourceUrl!.trim().isNotEmpty) {
      final url = recipe.sourceUrl!.trim();
      final uri = Uri.tryParse(url);
      final isWebUrl =
          uri != null &&
          (uri.scheme == 'http' || uri.scheme == 'https') &&
          uri.host.isNotEmpty;
      if (!isWebUrl || url.length > Recipe.maxUrlLength) {
        throw const RecipeFailure('有効なURL（http:// または https://）を入力してください。');
      }
    }
    if (recipe.ingredients.length > Recipe.maxIngredients) {
      throw const RecipeFailure('材料は200件以内で登録してください。');
    }
    if (recipe.steps.length > Recipe.maxSteps) {
      throw const RecipeFailure('調理手順は200件以内で登録してください。');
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
