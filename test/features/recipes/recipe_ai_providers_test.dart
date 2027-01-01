import 'dart:async';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_service.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_storage.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_providers.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';

class _FakeUser extends Fake implements User {
  _FakeUser(this.uid);

  @override
  final String uid;
}

class _FakeImageStorage implements RecipeImageStorage {
  _FakeImageStorage({
    this.shouldFailUpload = false,
    this.onDeleteByPath,
  });

  final bool shouldFailUpload;
  final Future<void> Function(String storagePath, String ownerUid)?
  onDeleteByPath;
  final List<String> deletedPaths = [];
  int uploadCount = 0;

  @override
  Future<UploadedRecipeImage> uploadRecipeImage({
    required String uid,
    required String recipeId,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    uploadCount++;
    if (shouldFailUpload) {
      throw const RecipeFailure('アップロード失敗');
    }
    return UploadedRecipeImage(
      downloadUrl: 'https://example.com/$recipeId.jpg',
      storagePath: 'users/$uid/recipes/${recipeId}_new.jpg',
    );
  }

  @override
  Future<void> deleteByPath(
    String storagePath, {
    required String ownerUid,
  }) async {
    if (onDeleteByPath != null) {
      await onDeleteByPath!(storagePath, ownerUid);
    }
    deletedPaths.add(storagePath);
  }
}

class _FakeRecipeRepository extends Fake implements RecipeRepository {
  _FakeRecipeRepository({this.shouldFailUpdateImage = false});

  final bool shouldFailUpdateImage;
  int createCount = 0;
  int updateImageCount = 0;

  @override
  Future<String> createRecipe(String uid, Recipe recipe) async {
    createCount++;
    return 'created_$createCount';
  }

  @override
  Future<void> updateRecipeImage(
    String uid, {
    required String recipeId,
    required String imageUrl,
    required String imageStoragePath,
    required RecipeImageSource imageSource,
    String? imagePrompt,
  }) async {
    updateImageCount++;
    if (shouldFailUpdateImage) {
      throw const RecipeFailure('更新失敗');
    }
  }
}

void main() {
  test('saveGeneratedThumbnail は保存成功後に旧画像を削除する', () async {
    final storage = _FakeImageStorage();
    final repo = _FakeRecipeRepository();

    final container = ProviderContainer(
      overrides: [
        authStateChangesProvider.overrideWith(
          (ref) => Stream.value(_FakeUser('u1')),
        ),
        recipeImageStorageProvider.overrideWithValue(storage),
        recipeRepositoryProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(container.dispose);
    container.listen(authStateChangesProvider, (_, _) {});
    await container.read(authStateChangesProvider.future);

    final uploaded = await container
        .read(recipeImageUpdaterProvider)
        .saveGeneratedThumbnail(
          recipe: const Recipe(
            id: 'r1',
            title: 'カレー',
            imageStoragePath: 'users/u1/recipes/r1_old.jpg',
          ),
          bytes: Uint8List.fromList([1, 2, 3]),
          mimeType: 'image/png',
          prompt: 'prompt',
        );

    expect(uploaded.storagePath, 'users/u1/recipes/r1_new.jpg');
    expect(repo.updateImageCount, 1);
    // 旧画像削除は unawaited のためマイクロタスク完了を待って検証する
    await Future<void>.delayed(Duration.zero);
    expect(storage.deletedPaths, ['users/u1/recipes/r1_old.jpg']);
  });

  test('saveGeneratedThumbnail で Firestore 更新失敗時は新アップロード画像をロールバック削除する', () async {
    final storage = _FakeImageStorage();
    final repo = _FakeRecipeRepository(shouldFailUpdateImage: true);

    final container = ProviderContainer(
      overrides: [
        authStateChangesProvider.overrideWith(
          (ref) => Stream.value(_FakeUser('u1')),
        ),
        recipeImageStorageProvider.overrideWithValue(storage),
        recipeRepositoryProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(container.dispose);
    container.listen(authStateChangesProvider, (_, _) {});
    await container.read(authStateChangesProvider.future);

    await expectLater(
      container.read(recipeImageUpdaterProvider).saveGeneratedThumbnail(
        recipe: const Recipe(id: 'r1', title: 'カレー'),
        bytes: Uint8List.fromList([1, 2, 3]),
        mimeType: 'image/png',
        prompt: 'prompt',
      ),
      throwsA(isA<RecipeFailure>()),
    );

    expect(storage.deletedPaths, ['users/u1/recipes/r1_new.jpg']);
  });

  test('createRecipeWithOptionalThumbnail は画像失敗時に recipeId と失敗フラグを返す', () async {
    final storage = _FakeImageStorage(shouldFailUpload: true);
    final repo = _FakeRecipeRepository();

    final container = ProviderContainer(
      overrides: [
        authStateChangesProvider.overrideWith(
          (ref) => Stream.value(_FakeUser('u1')),
        ),
        recipeImageStorageProvider.overrideWithValue(storage),
        recipeRepositoryProvider.overrideWithValue(repo),
      ],
    );
    addTearDown(container.dispose);
    container.listen(authStateChangesProvider, (_, _) {});
    await container.read(authStateChangesProvider.future);

    final result = await container
        .read(recipeImageUpdaterProvider)
        .createRecipeWithOptionalThumbnail(
          recipe: const Recipe(id: '', title: 'マフィン'),
          thumbnail: GeneratedRecipeImage(
            bytes: Uint8List.fromList([1, 2, 3]),
            mimeType: 'image/png',
            prompt: 'prompt',
          ),
        );

    expect(result.recipeId, 'created_1');
    expect(result.thumbnailUploadFailed, isTrue);
    expect(repo.createCount, 1);
  });

  test('未ログイン時は RecipeFailure を投げる', () async {
    final container = ProviderContainer(
      overrides: [
        authStateChangesProvider.overrideWith((ref) => Stream.value(null)),
      ],
    );
    addTearDown(container.dispose);
    container.listen(authStateChangesProvider, (_, _) {});
    await container.read(authStateChangesProvider.future);

    await expectLater(
      container.read(recipeImageUpdaterProvider).createRecipeWithOptionalThumbnail(
        recipe: const Recipe(id: '', title: 'マフィン'),
      ),
      throwsA(isA<RecipeFailure>()),
    );
  });

  group('deleteRecipeImagesWithLimit', () {
    test('並列数を上限以下に制限しつつ全件削除し、一部失敗しても残りを削除する', () async {
      var active = 0;
      var maxActive = 0;
      final storage = _FakeImageStorage(
        onDeleteByPath: (storagePath, ownerUid) async {
          expect(ownerUid, 'u1');
          active++;
          if (active > maxActive) {
            maxActive = active;
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
          active--;
          if (storagePath.endsWith('r3.jpg')) {
            throw StateError('delete failed');
          }
        },
      );

      final container = ProviderContainer(
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser('u1')),
          ),
          recipeImageStorageProvider.overrideWithValue(storage),
        ],
      );
      addTearDown(container.dispose);
      container.listen(authStateChangesProvider, (_, _) {});
      await container.read(authStateChangesProvider.future);

      final recipes = [
        for (var i = 1; i <= 8; i++)
          Recipe(
            id: 'r$i',
            title: 'レシピ$i',
            imageStoragePath: 'users/u1/recipes/r$i.jpg',
          ),
        const Recipe(id: 'no_image', title: '画像なし'),
      ];

      final failedIds = await container
          .read(recipeImageUpdaterProvider)
          .deleteRecipeImagesWithLimit(recipes, concurrency: 3);

      expect(maxActive, lessThanOrEqualTo(3));
      expect(failedIds, ['r3']);
      expect(storage.deletedPaths.length, 7);
    });

    test('タイムアウトした画像削除を失敗として返し、他を継続する', () async {
      final neverCompletes = Completer<void>();
      final storage = _FakeImageStorage(
        onDeleteByPath: (storagePath, _) async {
          if (storagePath.endsWith('slow.jpg')) {
            return neverCompletes.future;
          }
        },
      );

      final container = ProviderContainer(
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser('u1')),
          ),
          recipeImageStorageProvider.overrideWithValue(storage),
        ],
      );
      addTearDown(container.dispose);
      container.listen(authStateChangesProvider, (_, _) {});
      await container.read(authStateChangesProvider.future);

      final failedIds = await container
          .read(recipeImageUpdaterProvider)
          .deleteRecipeImagesWithLimit(
            const [
              Recipe(
                id: 'slow',
                title: '遅延',
                imageStoragePath: 'users/u1/recipes/slow.jpg',
              ),
              Recipe(
                id: 'fast',
                title: '高速',
                imageStoragePath: 'users/u1/recipes/fast.jpg',
              ),
            ],
            timeout: const Duration(milliseconds: 20),
          );

      expect(failedIds, ['slow']);
      expect(storage.deletedPaths, ['users/u1/recipes/fast.jpg']);
    });
  });
}
