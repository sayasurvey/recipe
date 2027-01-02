// ignore_for_file: subtype_of_sealed_class
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/folders/data/folder_repository.dart';
import 'package:recipe_pocket/features/folders/domain/folder.dart';
import 'package:recipe_pocket/features/folders/presentation/folder_providers.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';

class _FakeUser extends Fake implements User {
  @override
  String get uid => 'user_1';
}

class _FakeFolderRepository extends Fake implements FolderRepository {
  _FakeFolderRepository({this.errorToThrow});

  final Object? errorToThrow;
  final List<RecipeFolder> createdFolders = [];
  final List<RecipeFolder> updatedFolders = [];
  final List<List<String>> reorderedLists = [];
  final List<String> deletedIds = [];

  @override
  Future<String> createFolder(String uid, RecipeFolder folder) async {
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    createdFolders.add(folder);
    return 'created_${createdFolders.length}';
  }

  @override
  Future<void> updateFolder(String uid, RecipeFolder folder) async {
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    updatedFolders.add(folder);
  }

  @override
  Future<void> reorderFolders(String uid, List<String> orderedFolderIds) async {
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    reorderedLists.add(orderedFolderIds);
  }

  @override
  Future<void> deleteFolder(String uid, String folderId) async {
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    deletedIds.add(folderId);
  }
}

class _FakeRecipeRepository extends Fake implements RecipeRepository {
  _FakeRecipeRepository({this.errorToThrow});

  final Object? errorToThrow;
  final List<({String recipeId, List<String> folderIds})> folderUpdates = [];

  @override
  Future<void> updateRecipeFolders(
    String uid, {
    required String recipeId,
    required List<String> folderIds,
  }) async {
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    folderUpdates.add((recipeId: recipeId, folderIds: folderIds));
  }
}

void main() {
  group('FolderStats', () {
    test('同一内容のインスタンスは等価と判定される', () {
      const a = FolderStats(
        recipeCount: 2,
        coverImageUrls: ['https://example.com/1.jpg', 'https://example.com/2.jpg'],
      );
      const b = FolderStats(
        recipeCount: 2,
        coverImageUrls: ['https://example.com/1.jpg', 'https://example.com/2.jpg'],
      );
      const c = FolderStats(
        recipeCount: 2,
        coverImageUrls: ['https://example.com/1.jpg'],
      );

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });
  });

  group('folderStatsMapProvider / existingFolderIdsProvider', () {
    test('重複 folderId を二重カウントせず、安全な画像URLを最大4枚まで集計する', () async {
      const folders = [
        RecipeFolder(id: 'f1', name: '時短'),
        RecipeFolder(id: 'f2', name: '定番'),
      ];
      const recipes = [
        Recipe(
          id: 'r1',
          title: 'r1',
          imageUrl: 'https://example.com/1.jpg',
          folderIds: ['f1', 'f1'],
        ),
        Recipe(
          id: 'r2',
          title: 'r2',
          imageUrl: 'http://insecure.example.com/2.jpg',
          folderIds: ['f1'],
        ),
        Recipe(
          id: 'r3',
          title: 'r3',
          imageUrl: 'https://example.com/3.jpg',
          folderIds: ['f1'],
        ),
        Recipe(
          id: 'r4',
          title: 'r4',
          imageUrl: 'https://example.com/4.jpg',
          folderIds: ['f1'],
        ),
        Recipe(
          id: 'r5',
          title: 'r5',
          imageUrl: 'https://example.com/5.jpg',
          folderIds: ['f1'],
        ),
        Recipe(
          id: 'r6',
          title: 'r6',
          imageUrl: 'https://example.com/6.jpg',
          folderIds: ['f1'],
        ),
      ];

      final container = ProviderContainer(
        overrides: [
          foldersProvider.overrideWith((ref) => Stream.value(folders)),
          recipesProvider.overrideWith((ref) => Stream.value(recipes)),
        ],
      );
      addTearDown(container.dispose);

      container.listen(foldersProvider, (_, _) {});
      container.listen(recipesProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);

      expect(container.read(existingFolderIdsProvider), {'f1', 'f2'});

      final statsMap = container.read(folderStatsMapProvider);
      expect(statsMap['f1']?.recipeCount, 6);
      expect(statsMap['f1']?.coverImageUrls, [
        'https://example.com/1.jpg',
        'https://example.com/3.jpg',
        'https://example.com/4.jpg',
        'https://example.com/5.jpg',
      ]);
      expect(statsMap.containsKey('f2'), isFalse);
    });
  });

  group('FolderController.createFolder', () {
    test('既存フォルダの最大 sortOrder + 1 で新規フォルダを作成する', () async {
      final repo = _FakeFolderRepository();
      final container = ProviderContainer(
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          foldersProvider.overrideWith(
            (ref) => Stream.value(const [
              RecipeFolder(id: 'f1', name: 'A', sortOrder: 1),
              RecipeFolder(id: 'f2', name: 'B', sortOrder: 5),
            ]),
          ),
          folderRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);

      container.listen(authStateChangesProvider, (_, _) {});
      container.listen(foldersProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);

      final createdId = await container
          .read(folderControllerProvider.notifier)
          .createFolder(
            name: ' C ',
            iconName: 'timer',
            colorHex: '#FF7043',
          );

      expect(createdId, 'created_1');
      expect(repo.createdFolders.single.name, 'C');
      expect(repo.createdFolders.single.sortOrder, 6);
    });

    test('maxFolders 件到達時は作成を拒否しエラー状態にする', () async {
      final repo = _FakeFolderRepository();
      final maxList = List.generate(
        RecipeFolder.maxFolders,
        (i) => RecipeFolder(id: 'f_$i', name: 'Folder $i', sortOrder: i),
      );
      final container = ProviderContainer(
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          foldersProvider.overrideWith((ref) => Stream.value(maxList)),
          folderRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);

      container.listen(authStateChangesProvider, (_, _) {});
      container.listen(foldersProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);

      final createdId = await container
          .read(folderControllerProvider.notifier)
          .createFolder(
            name: 'Overflow',
            iconName: 'folder',
            colorHex: '#D8603C',
          );

      expect(createdId, isNull);
      expect(repo.createdFolders, isEmpty);
      expect(container.read(folderControllerProvider).hasError, isTrue);
    });
  });

  group('filterExistingFolderIds / folderRecipesProvider / folderStatsByIdProvider', () {
    test('現存フォルダIDのみ抽出し、フォルダ別レシピ・統計を返す', () async {
      const folders = [
        RecipeFolder(id: 'f1', name: '時短'),
        RecipeFolder(id: 'f2', name: '定番'),
      ];
      const recipes = [
        Recipe(id: 'r1', title: '親子丼', folderIds: ['f1']),
        Recipe(id: 'r2', title: 'カレー', folderIds: ['f2']),
      ];

      expect(
        filterExistingFolderIds(['f1', 'deleted', 'f2'], folders),
        ['f1', 'f2'],
      );
      expect(
        filterExistingFolderIds(
          ['f1', 'just_created', 'deleted'],
          folders,
          preserveIds: const ['just_created'],
        ),
        ['f1', 'just_created'],
      );

      final container = ProviderContainer(
        overrides: [
          foldersProvider.overrideWith((ref) => Stream.value(folders)),
          recipesProvider.overrideWith((ref) => Stream.value(recipes)),
        ],
      );
      addTearDown(container.dispose);

      container.listen(recipesProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);

      expect(
        container.read(folderRecipesProvider('f1')).map((r) => r.id).toList(),
        ['r1'],
      );
      expect(
        container
            .read(folderRecipesSearchIndexProvider('f1'))
            .filter('おやこ')
            .map((r) => r.id)
            .toList(),
        ['r1'],
      );
      expect(container.read(folderStatsByIdProvider('f1')).recipeCount, 1);
      expect(container.read(folderStatsByIdProvider('none')).recipeCount, 0);
    });
  });

  group('FolderController の全操作とエラーハンドリング', () {
    test('updateFolder / reorderFolders / deleteFolder / updateRecipeFolders が成功する', () async {
      final folderRepo = _FakeFolderRepository();
      final recipeRepo = _FakeRecipeRepository();
      final container = ProviderContainer(
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          folderRepositoryProvider.overrideWithValue(folderRepo),
          recipeRepositoryProvider.overrideWithValue(recipeRepo),
        ],
      );
      addTearDown(container.dispose);

      container.listen(authStateChangesProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);

      final notifier = container.read(folderControllerProvider.notifier);
      const folder = RecipeFolder(id: 'f1', name: '更新後');

      expect(await notifier.updateFolder(folder), isTrue);
      expect(folderRepo.updatedFolders, [folder]);

      expect(await notifier.reorderFolders(['f2', 'f1']), isTrue);
      expect(folderRepo.reorderedLists, [['f2', 'f1']]);

      expect(await notifier.deleteFolder('f1'), isTrue);
      expect(folderRepo.deletedIds, ['f1']);

      expect(
        await notifier.updateRecipeFolders(
          recipeId: 'r1',
          folderIds: ['f1', 'f2'],
        ),
        isTrue,
      );
      expect(recipeRepo.folderUpdates.length, 1);
      expect(recipeRepo.folderUpdates.single.recipeId, 'r1');
      expect(recipeRepo.folderUpdates.single.folderIds, ['f1', 'f2']);
    });

    test('未ログイン・FolderFailure・RecipeFailure・予期せぬ例外でエラー状態になる', () async {
      // 未ログイン
      final loggedOut = ProviderContainer(
        overrides: [
          authStateChangesProvider.overrideWith((ref) => Stream.value(null)),
        ],
      );
      addTearDown(loggedOut.dispose);
      loggedOut.listen(authStateChangesProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);

      final loggedOutOk = await loggedOut
          .read(folderControllerProvider.notifier)
          .deleteFolder('f1');
      expect(loggedOutOk, isFalse);
      expect(loggedOut.read(folderControllerProvider).hasError, isTrue);

      // FolderFailure
      final failureContainer = ProviderContainer(
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          folderRepositoryProvider.overrideWithValue(
            _FakeFolderRepository(
              errorToThrow: const FolderFailure('権限エラー'),
            ),
          ),
        ],
      );
      addTearDown(failureContainer.dispose);
      failureContainer.listen(authStateChangesProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);

      expect(
        await failureContainer
            .read(folderControllerProvider.notifier)
            .deleteFolder('f1'),
        isFalse,
      );
      expect(
        failureContainer.read(folderControllerProvider).error.toString(),
        '権限エラー',
      );

      // RecipeFailure
      final recipeFailureContainer = ProviderContainer(
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          recipeRepositoryProvider.overrideWithValue(
            _FakeRecipeRepository(
              errorToThrow: const RecipeFailure('レシピ更新エラー'),
            ),
          ),
        ],
      );
      addTearDown(recipeFailureContainer.dispose);
      recipeFailureContainer.listen(authStateChangesProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);

      expect(
        await recipeFailureContainer
            .read(folderControllerProvider.notifier)
            .updateRecipeFolders(recipeId: 'r1', folderIds: ['f1']),
        isFalse,
      );
      expect(
        recipeFailureContainer.read(folderControllerProvider).error.toString(),
        'レシピ更新エラー',
      );

      // 予期せぬ例外
      final unexpectedContainer = ProviderContainer(
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          folderRepositoryProvider.overrideWithValue(
            _FakeFolderRepository(errorToThrow: Exception('boom')),
          ),
        ],
      );
      addTearDown(unexpectedContainer.dispose);
      unexpectedContainer.listen(authStateChangesProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);

      expect(
        await unexpectedContainer
            .read(folderControllerProvider.notifier)
            .deleteFolder('f1'),
        isFalse,
      );
      expect(
        unexpectedContainer.read(folderControllerProvider).error.toString(),
        'フォルダの削除に失敗しました。',
      );
    });
  });
}
