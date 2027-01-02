// ignore_for_file: subtype_of_sealed_class
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';

class _FakeUser extends Fake implements User {
  @override
  String get uid => 'user_1';
}

class _FakeRecipeRepository extends Fake implements RecipeRepository {
  _FakeRecipeRepository({
    this.createHandler,
    this.updateHandler,
    this.deleteHandler,
    this.deleteRecipesHandler,
  });

  final Future<String> Function(String uid, Recipe recipe)? createHandler;
  final Future<void> Function(String uid, Recipe recipe)? updateHandler;
  final Future<void> Function(String uid, String recipeId)? deleteHandler;
  final Future<void> Function(String uid, List<String> recipeIds)?
  deleteRecipesHandler;

  bool watchRecipeCancelled = false;

  @override
  Stream<List<Recipe>> watchRecipes(String uid, {int? limit = 100}) {
    return Stream.value([Recipe(id: 'r1', title: 'テスト:$uid')]);
  }

  @override
  Stream<Recipe?> watchRecipe(String uid, String recipeId) {
    late final StreamController<Recipe?> controller;
    controller = StreamController<Recipe?>(
      onCancel: () {
        watchRecipeCancelled = true;
      },
    );
    controller.add(Recipe(id: recipeId, title: '詳細:$uid'));
    return controller.stream;
  }

  @override
  Future<String> createRecipe(String uid, Recipe recipe) async {
    if (createHandler != null) {
      return createHandler!(uid, recipe);
    }
    return 'new_id';
  }

  @override
  Future<void> updateRecipe(
    String uid,
    Recipe recipe, {
    bool includeFolderIds = false,
  }) async {
    if (updateHandler != null) {
      await updateHandler!(uid, recipe);
    }
  }

  @override
  Future<void> deleteRecipe(String uid, String recipeId) async {
    if (deleteHandler != null) {
      await deleteHandler!(uid, recipeId);
    }
  }

  @override
  Future<void> deleteRecipes(String uid, List<String> recipeIds) async {
    if (deleteRecipesHandler != null) {
      await deleteRecipesHandler!(uid, recipeIds);
    }
  }
}

void main() {
  test('未ログイン時は recipesProvider と recipeByIdProvider が空値を返す', () async {
    final fakeRepo = _FakeRecipeRepository();
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        authStateChangesProvider.overrideWith((ref) => Stream.value(null)),
        recipeRepositoryProvider.overrideWithValue(fakeRepo),
      ],
    );
    addTearDown(container.dispose);

    final authSub = container.listen(authStateChangesProvider, (_, _) {});
    final listSub = container.listen(recipesProvider, (_, _) {});
    final detailSub = container.listen(recipeByIdProvider('r1'), (_, _) {});
    addTearDown(authSub.close);
    addTearDown(listSub.close);
    addTearDown(detailSub.close);

    expect(await container.read(recipesProvider.future), isEmpty);
    expect(await container.read(recipeByIdProvider('r1').future), isNull);
  });

  test('recipeByIdProvider は autoDispose で購読解除時にストリームを解放する', () async {
    final fakeRepo = _FakeRecipeRepository();
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        authStateChangesProvider.overrideWith(
          (ref) => Stream.value(_FakeUser()),
        ),
        recipeRepositoryProvider.overrideWithValue(fakeRepo),
      ],
    );
    addTearDown(container.dispose);

    final authSub = container.listen(authStateChangesProvider, (_, _) {});
    addTearDown(authSub.close);
    await container.read(authStateChangesProvider.future);

    final sub = container.listen(recipeByIdProvider('r1'), (_, _) {});
    await container.read(recipeByIdProvider('r1').future);

    sub.close();
    await Future<void>.delayed(Duration.zero);

    expect(fakeRepo.watchRecipeCancelled, isTrue);
  });

  test('RecipeController は未ログイン時にエラー状態へ遷移する', () async {
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        authStateChangesProvider.overrideWith((ref) => Stream.value(null)),
        recipeRepositoryProvider.overrideWithValue(_FakeRecipeRepository()),
      ],
    );
    addTearDown(container.dispose);

    final authSub = container.listen(authStateChangesProvider, (_, _) {});
    addTearDown(authSub.close);
    await container.read(authStateChangesProvider.future);

    final result = await container
        .read(recipeControllerProvider.notifier)
        .createRecipe(const Recipe(id: '', title: 'テスト'));

    expect(result, isNull);
    final state = container.read(recipeControllerProvider);
    expect(state.hasError, isTrue);
    expect(state.error.toString(), contains('ログイン'));

    container.read(recipeControllerProvider.notifier).clearError();
    expect(container.read(recipeControllerProvider).hasError, isFalse);
  });

  test('RecipeController は RecipeFailure と予期しない例外を適切に扱う', () async {
    final failureRepo = _FakeRecipeRepository(
      createHandler: (_, _) async => throw const RecipeFailure('検証エラー'),
      updateHandler: (_, _) async => throw StateError('unexpected'),
    );
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        authStateChangesProvider.overrideWith(
          (ref) => Stream.value(_FakeUser()),
        ),
        recipeRepositoryProvider.overrideWithValue(failureRepo),
      ],
    );
    addTearDown(container.dispose);

    final authSub = container.listen(authStateChangesProvider, (_, _) {});
    addTearDown(authSub.close);
    await container.read(authStateChangesProvider.future);
    final notifier = container.read(recipeControllerProvider.notifier);

    final created = await notifier.createRecipe(
      const Recipe(id: '', title: 'テスト'),
    );
    expect(created, isNull);
    expect(container.read(recipeControllerProvider).error, '検証エラー');

    final updated = await notifier.updateRecipe(
      const Recipe(id: 'r1', title: 'テスト'),
    );
    expect(updated, isFalse);
    expect(container.read(recipeControllerProvider).error, 'レシピの更新に失敗しました。');
  });

  testWidgets('listenRecipeError はエラー時に SnackBar を表示し状態をクリアする', (tester) async {
    final failureRepo = _FakeRecipeRepository(
      deleteHandler: (_, _) async => throw const RecipeFailure('削除エラー'),
    );
    late WidgetRef capturedRef;

    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          recipeRepositoryProvider.overrideWithValue(failureRepo),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                capturedRef = ref;
                ref.watch(authStateChangesProvider);
                ref.listenRecipeError(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await capturedRef.read(recipeControllerProvider.notifier).deleteRecipe('r1');
    await tester.pumpAndSettle();

    expect(find.text('削除エラー'), findsOneWidget);
    expect(capturedRef.read(recipeControllerProvider).hasError, isFalse);
  });

  group('RecipeController.deleteRecipes', () {
    test('成功時に true を返し、リポジトリへ委譲する', () async {
      List<String>? capturedIds;
      final fakeRepo = _FakeRecipeRepository(
        deleteRecipesHandler: (uid, recipeIds) async {
          expect(uid, 'user_1');
          capturedIds = recipeIds;
        },
      );
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          recipeRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container.dispose);

      final authSub = container.listen(authStateChangesProvider, (_, _) {});
      addTearDown(authSub.close);
      await container.read(authStateChangesProvider.future);

      final result = await container
          .read(recipeControllerProvider.notifier)
          .deleteRecipes(['r1', 'r2']);

      expect(result, isTrue);
      expect(capturedIds, ['r1', 'r2']);
      expect(container.read(recipeControllerProvider).hasError, isFalse);
    });

    test('RecipeFailure 発生時は false を返しエラー状態に遷移する', () async {
      final fakeRepo = _FakeRecipeRepository(
        deleteRecipesHandler: (_, _) async =>
            throw const RecipeFailure('一括削除失敗'),
      );
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          recipeRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container.dispose);

      final authSub = container.listen(authStateChangesProvider, (_, _) {});
      addTearDown(authSub.close);
      await container.read(authStateChangesProvider.future);

      final result = await container
          .read(recipeControllerProvider.notifier)
          .deleteRecipes(['r1']);

      expect(result, isFalse);
      final state = container.read(recipeControllerProvider);
      expect(state.hasError, isTrue);
      expect(state.error, '一括削除失敗');
    });

    test('未ログイン時は false を返しログインエラー状態に遷移する', () async {
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          authStateChangesProvider.overrideWith((ref) => Stream.value(null)),
          recipeRepositoryProvider.overrideWithValue(_FakeRecipeRepository()),
        ],
      );
      addTearDown(container.dispose);

      final authSub = container.listen(authStateChangesProvider, (_, _) {});
      addTearDown(authSub.close);
      await container.read(authStateChangesProvider.future);

      final result = await container
          .read(recipeControllerProvider.notifier)
          .deleteRecipes(['r1']);

      expect(result, isFalse);
      final state = container.read(recipeControllerProvider);
      expect(state.hasError, isTrue);
      expect(state.error.toString(), contains('ログイン'));
    });
  });
}
