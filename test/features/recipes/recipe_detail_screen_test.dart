// ignore_for_file: subtype_of_sealed_class
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/folders/domain/folder.dart';
import 'package:recipe_pocket/features/folders/presentation/folder_providers.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_storage.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_providers.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_detail_screen.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';

class _FakeUser extends Fake implements User {
  @override
  String get uid => 'test_uid';
}

class _FakeRecipeRepository extends Fake implements RecipeRepository {
  _FakeRecipeRepository({this.onDelete});

  final Future<void> Function(String uid, String recipeId)? onDelete;
  final List<String> deletedIds = [];
  final List<({String recipeId, bool isFavorite})> favoriteUpdates = [];

  @override
  Future<void> updateRecipeFavorite(
    String uid, {
    required String recipeId,
    required bool isFavorite,
  }) async {
    favoriteUpdates.add((recipeId: recipeId, isFavorite: isFavorite));
  }

  @override
  Future<void> deleteRecipe(String uid, String recipeId) async {
    deletedIds.add(recipeId);
    if (onDelete != null) {
      await onDelete!(uid, recipeId);
    }
  }
}

class _FakeImageStorage extends Fake implements RecipeImageStorage {
  final List<String> deletedPaths = [];

  @override
  Future<void> deleteByPath(
    String storagePath, {
    required String ownerUid,
  }) async {
    deletedPaths.add('$ownerUid:$storagePath');
  }
}

Recipe _sampleRecipe({
  String? imageStoragePath,
  List<String> folderIds = const [],
}) {
  return Recipe(
    id: 'r1',
    title: '鶏むね肉のネギ塩だれ',
    imageStoragePath: imageStoragePath,
    sourceType: RecipeSourceType.web,
    sourceUrl: 'https://example.com/recipe/1',
    servings: 2,
    cookingTimeMinutes: 15,
    rating: 4.5,
    isFavorite: true,
    folderIds: folderIds,
    ingredients: const [
      Ingredient(
        id: 'ing_1',
        name: '鶏むね肉',
        amount: '300g',
      ),
    ],
    steps: const [
      RecipeStep(order: 1, instruction: '鶏むね肉を切る', note: '繊維を断つ'),
    ],
    tasteMemo: 'さっぱりして美味しい',
    notes: 'お弁当にも向いている',
  );
}

Widget _buildDetailTestApp({
  required AsyncValue<Recipe?> recipeState,
  _FakeRecipeRepository? repository,
  _FakeImageStorage? imageStorage,
  List<RecipeFolder> folders = const [],
}) {
  final fakeRepo = repository ?? _FakeRecipeRepository();
  final fakeStorage = imageStorage ?? _FakeImageStorage();
  final router = GoRouter(
    initialLocation: '/recipes/r1',
    routes: [
      GoRoute(
        path: AppRoutes.home,
        builder: (context, state) => const Scaffold(
          body: Center(child: Text('ホーム画面')),
        ),
      ),
      GoRoute(
        path: '/recipes/:id',
        builder: (context, state) => Consumer(
          builder: (context, ref, _) {
            ref.watch(authStateChangesProvider);
            return RecipeDetailScreen(
              recipeId: state.pathParameters['id'] ?? '',
            );
          },
        ),
      ),
      GoRoute(
        path: '/recipes/:id/edit',
        builder: (context, state) => Scaffold(
          body: Center(child: Text('編集画面:${state.pathParameters['id']}')),
        ),
      ),
      GoRoute(
        path: AppRoutes.folderRecipes,
        builder: (context, state) => Scaffold(
          body: Center(child: Text('フォルダ画面:${state.pathParameters['id']}')),
        ),
      ),
    ],
  );

  return ProviderScope(
    retry: (_, _) => null,
    overrides: [
      authStateChangesProvider.overrideWith((ref) => Stream.value(_FakeUser())),
      foldersProvider.overrideWith((ref) => Stream.value(folders)),
      recipeRepositoryProvider.overrideWithValue(fakeRepo),
      recipeImageStorageProvider.overrideWithValue(fakeStorage),
      recipeByIdProvider('r1').overrideWith(
        (ref) => recipeState.when(
          loading: () => const Stream<Recipe?>.empty(),
          error: (e, st) => Stream<Recipe?>.error(e, st),
          data: Stream.value,
        ),
      ),
    ],
    child: MaterialApp.router(routerConfig: router),
  );
}

void main() {
  testWidgets('詳細画面にレシピの各情報が正しく表示される', (tester) async {
    await tester.pumpWidget(
      _buildDetailTestApp(recipeState: AsyncData(_sampleRecipe())),
    );
    await tester.pumpAndSettle();

    expect(find.text('鶏むね肉のネギ塩だれ'), findsOneWidget);
    expect(find.text('2人前'), findsOneWidget);
    expect(find.text('15分'), findsOneWidget);
    expect(find.byIcon(Icons.star_rounded), findsNWidgets(5));
    expect(find.text('4.5'), findsNothing);
    expect(find.text('Webサイト'), findsOneWidget);
    expect(find.text('引用元'), findsOneWidget);
    expect(find.text('https://example.com/recipe/1'), findsOneWidget);
    expect(find.text('鶏むね肉'), findsOneWidget);
    expect(find.text('300g'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('鶏むね肉を切る'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('鶏むね肉を切る'), findsOneWidget);
    expect(find.text('繊維を断つ'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('お弁当にも向いている'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('さっぱりして美味しい'), findsOneWidget);
    expect(find.text('お弁当にも向いている'), findsOneWidget);
    expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
  });

  testWidgets('編集ボタンをタップすると編集画面へ遷移する', (tester) async {
    await tester.pumpWidget(
      _buildDetailTestApp(recipeState: AsyncData(_sampleRecipe())),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('編集'));
    await tester.pumpAndSettle();

    expect(find.text('編集画面:r1'), findsOneWidget);
  });

  testWidgets('削除確認ダイアログでキャンセルすると削除されない', (tester) async {
    final fakeRepo = _FakeRecipeRepository();
    await tester.pumpWidget(
      _buildDetailTestApp(
        recipeState: AsyncData(_sampleRecipe()),
        repository: fakeRepo,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('削除'));
    await tester.pumpAndSettle();
    expect(find.text('レシピを削除しますか？'), findsOneWidget);

    await tester.tap(find.text('キャンセル'));
    await tester.pumpAndSettle();

    expect(fakeRepo.deletedIds, isEmpty);
    expect(find.text('鶏むね肉のネギ塩だれ'), findsOneWidget);
  });

  testWidgets('削除確認ダイアログで確定すると削除されホーム画面へ遷移する', (tester) async {
    final fakeRepo = _FakeRecipeRepository();
    final fakeStorage = _FakeImageStorage();
    await tester.pumpWidget(
      _buildDetailTestApp(
        recipeState: AsyncData(_sampleRecipe()),
        repository: fakeRepo,
        imageStorage: fakeStorage,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('削除'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, '削除'));
    await tester.pumpAndSettle();

    expect(fakeRepo.deletedIds, ['r1']);
    expect(fakeStorage.deletedPaths, isEmpty);
    expect(find.text('ホーム画面'), findsOneWidget);
    expect(find.text('レシピを削除しました。'), findsOneWidget);
  });

  testWidgets('削除処理中は編集・削除ボタンが無効化され二重送信を防ぐ', (tester) async {
    final completer = Completer<void>();
    final fakeRepo = _FakeRecipeRepository(
      onDelete: (_, _) => completer.future,
    );
    await tester.pumpWidget(
      _buildDetailTestApp(
        recipeState: AsyncData(_sampleRecipe()),
        repository: fakeRepo,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('削除'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '削除'));
    await tester.pump();

    final editButton = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.edit_outlined),
    );
    expect(editButton.onPressed, isNull);
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );

    completer.complete();
    await tester.pumpAndSettle();
    expect(fakeRepo.deletedIds, ['r1']);
  });

  testWidgets('レシピが見つからない場合に適切なメッセージを表示する', (tester) async {
    await tester.pumpWidget(
      _buildDetailTestApp(recipeState: const AsyncData(null)),
    );
    await tester.pumpAndSettle();
    expect(find.text('レシピが見つかりませんでした。'), findsOneWidget);
  });

  testWidgets('レシピ読み込みエラー時に適切なメッセージを表示する', (tester) async {
    await tester.pumpWidget(
      _buildDetailTestApp(
        recipeState: AsyncError(Exception('boom'), StackTrace.empty),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('レシピの読み込みに失敗しました。'), findsOneWidget);
  });

  testWidgets('画像付きレシピ削除時に Storage の deleteByPath も呼ばれる', (tester) async {
    final fakeRepo = _FakeRecipeRepository();
    final fakeStorage = _FakeImageStorage();
    await tester.pumpWidget(
      _buildDetailTestApp(
        recipeState: AsyncData(
          _sampleRecipe(imageStoragePath: 'users/test_uid/recipes/r1.jpg'),
        ),
        repository: fakeRepo,
        imageStorage: fakeStorage,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('削除'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '削除'));
    await tester.pumpAndSettle();

    expect(fakeRepo.deletedIds, ['r1']);
    expect(fakeStorage.deletedPaths, ['test_uid:users/test_uid/recipes/r1.jpg']);
  });

  testWidgets('Web出典レシピで引用元ラベルと SelectableText を表示する', (tester) async {
    await tester.pumpWidget(
      _buildDetailTestApp(recipeState: AsyncData(_sampleRecipe())),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('引用元'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is SelectableText &&
            (widget.data?.contains('https://example.com/recipe/1') ?? false),
      ),
      findsOneWidget,
    );
  });

  testWidgets('ハートアイコンタップでお気に入りを切り替えられる', (tester) async {
    final fakeRepo = _FakeRecipeRepository();
    await tester.pumpWidget(
      _buildDetailTestApp(
        recipeState: AsyncData(_sampleRecipe()),
        repository: fakeRepo,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('お気に入り解除'));
    await tester.pumpAndSettle();

    expect(fakeRepo.favoriteUpdates, [(recipeId: 'r1', isFavorite: false)]);
  });

  testWidgets('所属フォルダチップ表示とタップ遷移ができ、フォルダ追加・編集ボタンは表示されない', (tester) async {
    await tester.pumpWidget(
      _buildDetailTestApp(
        recipeState: AsyncData(_sampleRecipe(folderIds: ['f1'])),
        folders: const [RecipeFolder(id: 'f1', name: '平日15分')],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('平日15分'), findsOneWidget);
    expect(find.text('フォルダに追加'), findsNothing);
    expect(find.text('フォルダ編集'), findsNothing);

    await tester.tap(find.text('平日15分'));
    await tester.pumpAndSettle();
    expect(find.text('フォルダ画面:f1'), findsOneWidget);
  });

  testWidgets('フォルダ未所属時にフォルダ追加ボタンが表示されない', (tester) async {
    await tester.pumpWidget(
      _buildDetailTestApp(
        recipeState: AsyncData(_sampleRecipe()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('フォルダに追加'), findsNothing);
    expect(find.text('フォルダ編集'), findsNothing);
  });
}
