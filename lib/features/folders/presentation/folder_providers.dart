import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/folders/data/folder_repository.dart';
import 'package:recipe_pocket/features/folders/domain/folder.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_utils.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe_search.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';

/// [FolderRepository] のシングルトン Provider。
final folderRepositoryProvider = Provider<FolderRepository>((ref) {
  return FolderRepository();
});

/// ログイン中ユーザーのフォルダ一覧を `sortOrder` 昇順で購読する Provider。
final foldersProvider = StreamProvider<List<RecipeFolder>>((ref) {
  final uid = ref.watch(
    authStateChangesProvider.select((asyncUser) => asyncUser.value?.uid),
  );
  if (uid == null) {
    return Stream.value(const []);
  }
  return ref.watch(folderRepositoryProvider).watchFolders(uid);
});

/// 指定 ID のフォルダ1件をリアルタイム購読する Provider。
final folderByIdProvider = StreamProvider.autoDispose
    .family<RecipeFolder?, String>((ref, folderId) {
      final uid = ref.watch(
        authStateChangesProvider.select((asyncUser) => asyncUser.value?.uid),
      );
      if (uid == null || folderId.isEmpty) {
        return Stream.value(null);
      }
      return ref.watch(folderRepositoryProvider).watchFolder(uid, folderId);
    });

/// 存在するフォルダIDの集合を返すメモ化 Provider。
final existingFolderIdsProvider = Provider<Set<String>>((ref) {
  final folders = ref.watch(foldersProvider).value ?? const <RecipeFolder>[];
  return Set<String>.unmodifiable(folders.map((f) => f.id));
});

/// 選択されたフォルダIDのうち、現存するフォルダに含まれるもの（および [preserveIds]）だけを抽出する共通ヘルパー。
List<String> filterExistingFolderIds(
  Iterable<String> selectedFolderIds,
  Iterable<RecipeFolder> existingFolders, {
  Iterable<String> preserveIds = const [],
}) {
  final validIds = existingFolders.map((f) => f.id).toSet()..addAll(preserveIds);
  return selectedFolderIds.where(validIds.contains).toList(growable: false);
}

/// 指定されたフォルダに所属するレシピ一覧をメモ化して返す Provider。
final folderRecipesProvider = Provider.autoDispose
    .family<List<Recipe>, String>((ref, folderId) {
      final recipes = ref.watch(recipesProvider).value ?? const <Recipe>[];
      if (folderId.isEmpty || recipes.isEmpty) {
        return const <Recipe>[];
      }
      return List<Recipe>.unmodifiable(
        recipes.where((recipe) => recipe.folderIds.contains(folderId)),
      );
    });

/// 指定されたフォルダ内の検索インデックスをメモ化して返す Provider。
final folderRecipesSearchIndexProvider = Provider.autoDispose
    .family<RecipeSearchIndex, String>((ref, folderId) {
      final folderRecipes = ref.watch(folderRecipesProvider(folderId));
      return RecipeSearchIndex.fromRecipes(folderRecipes);
    });

/// フォルダごとのレシピ件数・カバーサムネイル画像URLをまとめた表示用集計モデル。
class FolderStats {
  const FolderStats({
    this.recipeCount = 0,
    this.coverImageUrls = const [],
  });

  final int recipeCount;
  final List<String> coverImageUrls;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is FolderStats &&
            runtimeType == other.runtimeType &&
            recipeCount == other.recipeCount &&
            listEquals(coverImageUrls, other.coverImageUrls);
  }

  @override
  int get hashCode =>
      Object.hash(recipeCount, Object.hashAll(coverImageUrls));
}

/// フォルダIDごとの所属レシピ数および最新画像URL（最大4件）を算出する Provider。
final folderStatsMapProvider = Provider<Map<String, FolderStats>>((ref) {
  final recipes = ref.watch(recipesProvider).value ?? const <Recipe>[];
  final counts = <String, int>{};
  final images = <String, List<String>>{};
  final seenInRecipe = <String>{};

  for (final recipe in recipes) {
    final folderIds = recipe.folderIds;
    if (folderIds.isEmpty) {
      continue;
    }
    final hasValidImage = isSafeImageUrl(recipe.imageUrl);
    if (folderIds.length == 1) {
      final folderId = folderIds.first;
      counts[folderId] = (counts[folderId] ?? 0) + 1;
      if (hasValidImage) {
        final list = images.putIfAbsent(folderId, () => <String>[]);
        if (list.length < 4) {
          list.add(recipe.imageUrl!);
        }
      }
      continue;
    }

    seenInRecipe.clear();
    for (final folderId in folderIds) {
      if (!seenInRecipe.add(folderId)) {
        continue;
      }
      counts[folderId] = (counts[folderId] ?? 0) + 1;
      if (hasValidImage) {
        final list = images.putIfAbsent(folderId, () => <String>[]);
        if (list.length < 4) {
          list.add(recipe.imageUrl!);
        }
      }
    }
  }

  return Map<String, FolderStats>.unmodifiable({
    for (final entry in counts.entries)
      entry.key: FolderStats(
        recipeCount: entry.value,
        coverImageUrls: List.unmodifiable(images[entry.key] ?? const []),
      ),
  });
});

/// 指定IDのフォルダ統計情報のみを返すメモ化 Provider（他フォルダの変化で再ビルドされない）。
final folderStatsByIdProvider = Provider.autoDispose
    .family<FolderStats, String>((ref, folderId) {
      return ref.watch(
        folderStatsMapProvider.select(
          (map) => map[folderId] ?? const FolderStats(),
        ),
      );
    });

/// フォルダ作成・更新・並び替え・削除・レシピ割り当ての非同期状態を管理する Notifier。
class FolderController extends Notifier<AsyncValue<void>> {
  @override
  AsyncValue<void> build() => const AsyncData(null);

  /// 新規フォルダを作成し、成功時は採番されたフォルダIDを返す。
  Future<String?> createFolder({
    required String name,
    required String iconName,
    required String colorHex,
  }) {
    return _runAction<String>((uid) async {
      final loadedFolders = ref.read(foldersProvider).value;
      final currentFolders =
          loadedFolders ?? await ref.read(foldersProvider.future);
      if (currentFolders == null) {
        throw const FolderFailure('フォルダ一覧を読み込めませんでした。時間をおいて再試行してください。');
      }
      if (currentFolders.length >= RecipeFolder.maxFolders) {
        throw const FolderFailure(
          'フォルダは最大${RecipeFolder.maxFolders}件まで作成できます。',
        );
      }
      final nextSortOrder = currentFolders.isEmpty
          ? 0
          : currentFolders
                    .map((f) => f.sortOrder)
                    .reduce((a, b) => a > b ? a : b) +
                1;
      final folder = RecipeFolder(
        id: '',
        name: name.trim(),
        iconName: iconName,
        colorHex: colorHex,
        sortOrder: nextSortOrder,
      );
      return ref.read(folderRepositoryProvider).createFolder(uid, folder);
    }, fallbackErrorMessage: 'フォルダの作成に失敗しました。');
  }

  /// 既存フォルダの名前・アイコン・テーマカラーを更新する。
  Future<bool> updateFolder(RecipeFolder folder) async {
    final result = await _runAction<bool>((uid) async {
      await ref.read(folderRepositoryProvider).updateFolder(uid, folder);
      return true;
    }, fallbackErrorMessage: 'フォルダの更新に失敗しました。');
    return result ?? false;
  }

  /// フォルダの並び順を一括更新する。
  Future<bool> reorderFolders(List<String> orderedFolderIds) async {
    final result = await _runAction<bool>((uid) async {
      await ref
          .read(folderRepositoryProvider)
          .reorderFolders(uid, orderedFolderIds);
      return true;
    }, fallbackErrorMessage: 'フォルダの並び替えに失敗しました。');
    return result ?? false;
  }

  /// フォルダを安全に削除する（中のレシピは削除されず参照のみ解除される）。
  Future<bool> deleteFolder(String folderId) async {
    final result = await _runAction<bool>((uid) async {
      await ref.read(folderRepositoryProvider).deleteFolder(uid, folderId);
      return true;
    }, fallbackErrorMessage: 'フォルダの削除に失敗しました。');
    return result ?? false;
  }

  /// レシピの所属フォルダ一覧を更新する。
  Future<bool> updateRecipeFolders({
    required String recipeId,
    required List<String> folderIds,
  }) async {
    final result = await _runAction<bool>((uid) async {
      await ref
          .read(recipeRepositoryProvider)
          .updateRecipeFolders(uid, recipeId: recipeId, folderIds: folderIds);
      return true;
    }, fallbackErrorMessage: 'フォルダ設定の更新に失敗しました。');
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
    } on FolderFailure catch (e, st) {
      if (!ref.mounted) {
        return null;
      }
      state = AsyncError(e.message, st);
      return null;
    } on RecipeFailure catch (e, st) {
      if (!ref.mounted) {
        return null;
      }
      state = AsyncError(e.message, st);
      return null;
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('FolderController error: $e\n$st');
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

/// フォルダ操作を実行する Provider。
final folderControllerProvider =
    NotifierProvider<FolderController, AsyncValue<void>>(FolderController.new);

/// [folderControllerProvider] のエラーを監視し、SnackBar 表示と状態クリアを行う拡張。
extension FolderErrorListenerX on WidgetRef {
  void listenFolderError(BuildContext context) {
    listen<AsyncValue<void>>(folderControllerProvider, (_, next) {
      if (next.hasError && context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(next.error.toString()),
              behavior: SnackBarBehavior.floating,
            ),
          );
        read(folderControllerProvider.notifier).clearError();
      }
    });
  }
}
