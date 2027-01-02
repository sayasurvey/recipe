import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';

/// [RecipeRepository] のシングルトン Provider。
final recipeRepositoryProvider = Provider<RecipeRepository>((ref) {
  return RecipeRepository();
});

/// ログイン中ユーザーのレシピ一覧を購読する Provider。
///
/// 現在は [RecipeRepository.defaultRecipesLimit]（最新100件）を取得しており、
/// ホーム画面のクライアント側検索の対象もこの範囲に限定される。
final recipesProvider = StreamProvider<List<Recipe>>((ref) {
  final uid = ref.watch(
    authStateChangesProvider.select((asyncUser) => asyncUser.value?.uid),
  );
  if (uid == null) {
    return Stream.value(const []);
  }
  return ref.watch(recipeRepositoryProvider).watchRecipes(uid);
});

/// 指定 ID のレシピ1件をリアルタイム購読する Provider。
///
/// 画面を離れた際に Firestore リスナーを自動解放するため `autoDispose` を使用する。
final recipeByIdProvider = StreamProvider.autoDispose.family<Recipe?, String>((
  ref,
  recipeId,
) {
  final uid = ref.watch(
    authStateChangesProvider.select((asyncUser) => asyncUser.value?.uid),
  );
  if (uid == null || recipeId.isEmpty) {
    return Stream.value(null);
  }
  return ref.watch(recipeRepositoryProvider).watchRecipe(uid, recipeId);
});

/// レシピ作成・更新・削除の非同期状態を管理する Notifier。
class RecipeController extends Notifier<AsyncValue<void>> {
  @override
  AsyncValue<void> build() => const AsyncData(null);

  /// 新規レシピを登録し、成功時はドキュメントIDを返す。
  Future<String?> createRecipe(Recipe recipe) {
    return _runAction<String>(
      (uid) => ref.read(recipeRepositoryProvider).createRecipe(uid, recipe),
      fallbackErrorMessage: 'レシピの登録に失敗しました。',
    );
  }

  /// 既存レシピを更新する。
  ///
  /// [includeFolderIds] を `true` にすると `folderIds` も同一リクエストでアトミックに更新する。
  Future<bool> updateRecipe(
    Recipe recipe, {
    bool includeFolderIds = false,
  }) async {
    final result = await _runAction<bool>(
      (uid) async {
        await ref
            .read(recipeRepositoryProvider)
            .updateRecipe(uid, recipe, includeFolderIds: includeFolderIds);
        return true;
      },
      fallbackErrorMessage: 'レシピの更新に失敗しました。',
    );
    return result ?? false;
  }

  /// レシピのお気に入り状態を更新する。
  Future<bool> updateFavorite({
    required String recipeId,
    required bool isFavorite,
  }) async {
    final result = await _runAction<bool>(
      (uid) async {
        await ref
            .read(recipeRepositoryProvider)
            .updateRecipeFavorite(
              uid,
              recipeId: recipeId,
              isFavorite: isFavorite,
            );
        return true;
      },
      fallbackErrorMessage: 'お気に入りの更新に失敗しました。',
    );
    return result ?? false;
  }

  /// レシピを削除する。
  Future<bool> deleteRecipe(String recipeId) async {
    final result = await _runAction<bool>(
      (uid) async {
        await ref.read(recipeRepositoryProvider).deleteRecipe(uid, recipeId);
        return true;
      },
      fallbackErrorMessage: 'レシピの削除に失敗しました。',
    );
    return result ?? false;
  }

  /// 複数のレシピを一括削除する。
  Future<bool> deleteRecipes(List<String> recipeIds) async {
    final result = await _runAction<bool>(
      (uid) async {
        await ref.read(recipeRepositoryProvider).deleteRecipes(uid, recipeIds);
        return true;
      },
      fallbackErrorMessage: 'レシピの削除に失敗しました。',
    );
    return result ?? false;
  }

  Future<T?> _runAction<T>(
    Future<T> Function(String uid) action, {
    required String fallbackErrorMessage,
  }) async {
    final currentUser =
        ref.read(authStateChangesProvider).value ??
        await ref.read(authStateChangesProvider.future);
    final uid = currentUser?.uid;
    if (uid == null) {
      state = AsyncError('ログイン状態を確認できませんでした。再度ログインしてください。', StackTrace.current);
      return null;
    }

    state = const AsyncLoading();
    try {
      final result = await action(uid);
      if (!ref.mounted) {
        return null;
      }
      state = const AsyncData(null);
      return result;
    } on RecipeFailure catch (e, st) {
      if (!ref.mounted) {
        return null;
      }
      state = AsyncError(e.message, st);
      return null;
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('RecipeController error: $e\n$st');
      }
      if (!ref.mounted) {
        return null;
      }
      state = AsyncError(fallbackErrorMessage, st);
      return null;
    }
  }

  void clearError() {
    if (state.hasError) {
      state = const AsyncData(null);
    }
  }
}

/// レシピの作成・更新・削除アクションを実行する Provider。
final recipeControllerProvider =
    NotifierProvider<RecipeController, AsyncValue<void>>(RecipeController.new);

/// [recipeControllerProvider] のエラーを監視し、SnackBar 表示と状態クリアを行う拡張。
extension RecipeErrorListenerX on WidgetRef {
  void listenRecipeError(BuildContext context) {
    listen<AsyncValue<void>>(recipeControllerProvider, (_, next) {
      if (next.hasError && context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(next.error.toString()),
              behavior: SnackBarBehavior.floating,
            ),
          );
        read(recipeControllerProvider.notifier).clearError();
      }
    });
  }
}
