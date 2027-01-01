// ignore_for_file: subtype_of_sealed_class
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/home/presentation/home_screen.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_storage.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_providers.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';

class _FakeUser extends Fake implements User {
  @override
  String get uid => 'test_uid';

  @override
  String? get displayName => 'テストユーザー';
}

class _FakeRecipeRepository extends Fake implements RecipeRepository {
  _FakeRecipeRepository({this.onDeleteRecipes});

  final Future<void> Function(String uid, List<String> recipeIds)?
  onDeleteRecipes;

  @override
  Future<void> deleteRecipes(String uid, List<String> recipeIds) async {
    if (onDeleteRecipes != null) {
      await onDeleteRecipes!(uid, recipeIds);
    }
  }
}

class _FakeRecipeImageStorage extends Fake implements RecipeImageStorage {
  _FakeRecipeImageStorage({this.errorToThrow});

  final Object? errorToThrow;
  final List<String> deletedPaths = [];

  @override
  Future<void> deleteByPath(String storagePath, {String? ownerUid}) async {
    deletedPaths.add(storagePath);
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
  }
}

Widget _buildHomeTestApp({
  required Stream<List<Recipe>> Function() stream,
  RecipeRepository? repository,
  RecipeImageStorage? imageStorage,
}) {
  final router = GoRouter(
    initialLocation: AppRoutes.home,
    routes: [
      GoRoute(
        path: AppRoutes.home,
        builder: (context, state) => const HomeScreen(),
      ),
      GoRoute(
        path: '/recipes/:id',
        builder: (context, state) => Scaffold(
          body: Center(child: Text('詳細:${state.pathParameters['id']}')),
        ),
      ),
    ],
  );

  return ProviderScope(
    retry: (_, _) => null,
    overrides: [
      authStateChangesProvider.overrideWith((ref) => Stream.value(_FakeUser())),
      recipesProvider.overrideWith((ref) => stream()),
      if (repository != null)
        recipeRepositoryProvider.overrideWithValue(repository),
      if (imageStorage != null)
        recipeImageStorageProvider.overrideWithValue(imageStorage),
    ],
    child: MaterialApp.router(routerConfig: router),
  );
}

void main() {
  testWidgets('レシピが0件の場合は空状態メッセージを表示する', (tester) async {
    await tester.pumpWidget(
      _buildHomeTestApp(stream: () => Stream.value(const [])),
    );
    await tester.pumpAndSettle();

    expect(find.text('ようこそ、テストユーザー さん'), findsOneWidget);
    expect(find.text('レシピを登録する'), findsOneWidget);
  });

  testWidgets('レシピ一覧がグリッド表示され、カードタップで詳細画面へ遷移する', (tester) async {
    final recipes = [
      const Recipe(
        id: 'r1',
        title: 'カレーライス',
        isFavorite: true,
        rating: 4.0,
        cookingTimeMinutes: 30,
      ),
      const Recipe(
        id: 'r2',
        title: '親子丼',
        servings: 2,
      ),
    ];

    await tester.pumpWidget(
      _buildHomeTestApp(stream: () => Stream.value(recipes)),
    );
    await tester.pumpAndSettle();

    expect(find.text('カレーライス'), findsOneWidget);
    expect(find.byIcon(Icons.star_rounded), findsNWidgets(4));
    expect(find.text('4.0'), findsNothing);
    expect(find.text('30分'), findsOneWidget);
    expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);

    expect(find.text('親子丼'), findsOneWidget);
    expect(find.text('2人前'), findsOneWidget);

    await tester.tap(find.text('カレーライス'));
    await tester.pumpAndSettle();

    expect(find.text('詳細:r1'), findsOneWidget);
  });

  testWidgets('読み込みエラー時はエラーメッセージと再読み込みボタンを表示する', (tester) async {
    var callCount = 0;
    await tester.pumpWidget(
      _buildHomeTestApp(
        stream: () {
          callCount++;
          if (callCount == 1) {
            return Stream.error(Exception('load failed'));
          }
          return Stream.value(const [Recipe(id: 'r1', title: '復旧後レシピ')]);
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('レシピ一覧の読み込みに失敗しました。'), findsOneWidget);
    await tester.tap(find.text('再読み込み'));
    await tester.pumpAndSettle();

    expect(find.text('復旧後レシピ'), findsOneWidget);
  });

  testWidgets('読み込み中はローディングインジケーターを表示する', (tester) async {
    await tester.pumpWidget(
      _buildHomeTestApp(stream: () => const Stream.empty()),
    );
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('FABタップでレシピ追加シートが表示される', (tester) async {
    await tester.pumpWidget(
      _buildHomeTestApp(stream: () => Stream.value(const [])),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('レシピ追加'));
    await tester.pumpAndSettle();

    expect(find.text('レシピを追加'), findsOneWidget);
    expect(find.text('手動で入力'), findsOneWidget);
  });

  testWidgets('長いタイトル・高評価・調理時間を同時表示してもオーバーフローしない', (tester) async {
    final recipes = [
      const Recipe(
        id: 'r1',
        title: 'とてもとてもとても長いタイトルの絶品レシピ（週末の作り置きにもおすすめ）',
        isFavorite: true,
        rating: 5.0,
        cookingTimeMinutes: 120,
      ),
    ];

    await tester.pumpWidget(
      _buildHomeTestApp(stream: () => Stream.value(recipes)),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.star_rounded), findsNWidgets(5));
    expect(find.text('120分'), findsOneWidget);
  });

  testWidgets('しょうゆ検索で材料に醤油を使うレシピが絞り込まれ、クリアで全件戻る', (tester) async {
    final recipes = [
      const Recipe(
        id: 'r1',
        title: '鶏の照り焼き',
        ingredients: [Ingredient(id: 'i1', name: '醤油', amount: '大さじ2')],
      ),
      const Recipe(
        id: 'r2',
        title: '塩ラーメン',
        ingredients: [Ingredient(id: 'i2', name: '塩', amount: '小さじ1')],
      ),
    ];

    await tester.pumpWidget(
      _buildHomeTestApp(stream: () => Stream.value(recipes)),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'しょうゆ');
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();

    expect(find.text('鶏の照り焼き'), findsOneWidget);
    expect(find.text('塩ラーメン'), findsNothing);

    await tester.enterText(find.byType(TextField), '存在しない食材');
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();

    expect(find.text('検索をクリア'), findsOneWidget);
    await tester.tap(find.text('検索をクリア'));
    await tester.pumpAndSettle();

    expect(find.text('鶏の照り焼き'), findsOneWidget);
    expect(find.text('塩ラーメン'), findsOneWidget);
  });

  testWidgets('長押しで複数選択モードに入り、選択したレシピを一括削除できる', (tester) async {
    List<String>? deletedIds;
    final fakeStorage = _FakeRecipeImageStorage();
    final recipes = [
      const Recipe(
        id: 'r1',
        title: 'カレーライス',
        imageStoragePath: 'users/test_uid/recipes/r1.jpg',
      ),
      const Recipe(id: 'r2', title: '親子丼'),
      const Recipe(id: 'r3', title: '肉じゃが'),
    ];

    await tester.pumpWidget(
      _buildHomeTestApp(
        stream: () => Stream.value(recipes),
        repository: _FakeRecipeRepository(
          onDeleteRecipes: (uid, recipeIds) async {
            deletedIds = recipeIds;
          },
        ),
        imageStorage: fakeStorage,
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text('カレーライス'));
    await tester.pumpAndSettle();

    expect(find.text('1件選択中'), findsOneWidget);

    await tester.tap(find.text('親子丼'));
    await tester.pumpAndSettle();

    expect(find.text('2件選択中'), findsOneWidget);

    await tester.tap(find.byTooltip('選択したレシピを削除'));
    await tester.pumpAndSettle();

    expect(find.text('2件のレシピを削除しますか？'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '削除'));
    await tester.pumpAndSettle();

    expect(deletedIds, unorderedEquals(['r1', 'r2']));
    expect(fakeStorage.deletedPaths, ['users/test_uid/recipes/r1.jpg']);
    expect(find.text('2件のレシピを削除しました。'), findsOneWidget);
    expect(find.text('Recipe Pocket'), findsOneWidget);
  });

  testWidgets('AppBarの複数選択ボタンから全選択・全解除・キャンセルできる', (tester) async {
    final recipes = [
      const Recipe(id: 'r1', title: 'カレーライス'),
      const Recipe(id: 'r2', title: '親子丼'),
    ];

    await tester.pumpWidget(
      _buildHomeTestApp(stream: () => Stream.value(recipes)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('複数選択'));
    await tester.pumpAndSettle();

    expect(find.text('0件選択中'), findsOneWidget);

    await tester.tap(find.byTooltip('すべて選択'));
    await tester.pumpAndSettle();
    expect(find.text('2件選択中'), findsOneWidget);

    await tester.tap(find.byTooltip('全解除'));
    await tester.pumpAndSettle();
    expect(find.text('0件選択中'), findsOneWidget);

    await tester.tap(find.byTooltip('選択を解除'));
    await tester.pumpAndSettle();
    expect(find.text('Recipe Pocket'), findsOneWidget);
  });

  testWidgets('確認ダイアログでキャンセルすると削除が実行されない', (tester) async {
    var called = false;
    final fakeStorage = _FakeRecipeImageStorage();
    final recipes = [
      const Recipe(
        id: 'r1',
        title: 'カレーライス',
        imageStoragePath: 'users/test_uid/recipes/r1.jpg',
      ),
    ];

    await tester.pumpWidget(
      _buildHomeTestApp(
        stream: () => Stream.value(recipes),
        repository: _FakeRecipeRepository(
          onDeleteRecipes: (_, _) async {
            called = true;
          },
        ),
        imageStorage: fakeStorage,
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text('カレーライス'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('選択したレシピを削除'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('キャンセル'));
    await tester.pumpAndSettle();

    expect(called, isFalse);
    expect(fakeStorage.deletedPaths, isEmpty);
    expect(find.text('1件選択中'), findsOneWidget);
  });

  testWidgets('deleteRecipes 失敗時は画像削除せず選択モード維持・エラーSnackBarを表示する', (
    tester,
  ) async {
    final fakeStorage = _FakeRecipeImageStorage();
    final recipes = [
      const Recipe(
        id: 'r1',
        title: 'カレーライス',
        imageStoragePath: 'users/test_uid/recipes/r1.jpg',
      ),
    ];

    await tester.pumpWidget(
      _buildHomeTestApp(
        stream: () => Stream.value(recipes),
        repository: _FakeRecipeRepository(
          onDeleteRecipes: (_, _) async => throw const RecipeFailure('削除失敗'),
        ),
        imageStorage: fakeStorage,
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text('カレーライス'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('選択したレシピを削除'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '削除'));
    await tester.pumpAndSettle();

    expect(fakeStorage.deletedPaths, isEmpty);
    expect(find.text('削除失敗'), findsOneWidget);
    expect(find.text('1件選択中'), findsOneWidget);
  });

  testWidgets('画像削除が失敗しても本体削除完了SnackBarと選択解除が行われる', (tester) async {
    final fakeStorage = _FakeRecipeImageStorage(
      errorToThrow: StateError('storage failed'),
    );
    final recipes = [
      const Recipe(
        id: 'r1',
        title: 'カレーライス',
        imageStoragePath: 'users/test_uid/recipes/r1.jpg',
      ),
    ];

    await tester.pumpWidget(
      _buildHomeTestApp(
        stream: () => Stream.value(recipes),
        repository: _FakeRecipeRepository(),
        imageStorage: fakeStorage,
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text('カレーライス'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('選択したレシピを削除'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '削除'));
    await tester.pumpAndSettle();

    expect(fakeStorage.deletedPaths, ['users/test_uid/recipes/r1.jpg']);
    expect(find.text('1件のレシピを削除しました。'), findsOneWidget);
    expect(find.text('Recipe Pocket'), findsOneWidget);
  });

  testWidgets('一括削除処理中はインジケーターを表示し二重操作を抑止する', (tester) async {
    final completer = Completer<void>();
    var deleteCallCount = 0;
    final recipes = [
      const Recipe(id: 'r1', title: 'カレーライス'),
      const Recipe(id: 'r2', title: '親子丼'),
    ];

    await tester.pumpWidget(
      _buildHomeTestApp(
        stream: () => Stream.value(recipes),
        repository: _FakeRecipeRepository(
          onDeleteRecipes: (_, _) {
            deleteCallCount++;
            return completer.future;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text('カレーライス'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('選択したレシピを削除'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '削除'));
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byTooltip('選択したレシピを削除'), findsNothing);

    // 削除中に別レシピをタップしても選択件数が変わらない
    await tester.tap(find.text('親子丼'));
    await tester.pump();
    expect(find.text('1件選択中'), findsOneWidget);

    completer.complete();
    await tester.pumpAndSettle();

    expect(deleteCallCount, 1);
    expect(find.text('1件のレシピを削除しました。'), findsOneWidget);
  });

  testWidgets('検索中に全選択すると表示中のみ選択され、検索外選択件数は確認ダイアログに明示される', (
    tester,
  ) async {
    final recipes = [
      const Recipe(id: 'r1', title: 'カレーライス'),
      const Recipe(id: 'r2', title: '親子丼'),
      const Recipe(id: 'r3', title: '肉じゃが'),
    ];

    await tester.pumpWidget(
      _buildHomeTestApp(stream: () => Stream.value(recipes)),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'カレー');
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('複数選択'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('すべて選択'));
    await tester.pumpAndSettle();

    expect(find.text('1件選択中'), findsOneWidget);

    // 検索条件を切り替えて、選択中の「カレーライス」が非表示の状態にする
    await tester.enterText(find.byType(TextField), '親子');
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('選択したレシピを削除'));
    await tester.pumpAndSettle();

    expect(find.text('1件のレシピを削除しますか？'), findsOneWidget);
    expect(find.textContaining('現在の検索結果外の1件も含まれます'), findsOneWidget);
  });

  testWidgets('別操作でレシピが削除されると選択カウントから除外される', (tester) async {
    final controller = StreamController<List<Recipe>>();
    addTearDown(controller.close);
    controller.add(const [
      Recipe(id: 'r1', title: 'カレーライス'),
      Recipe(id: 'r2', title: '親子丼'),
    ]);

    await tester.pumpWidget(
      _buildHomeTestApp(stream: () => controller.stream),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text('カレーライス'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('親子丼'));
    await tester.pumpAndSettle();
    expect(find.text('2件選択中'), findsOneWidget);

    controller.add(const [Recipe(id: 'r2', title: '親子丼')]);
    await tester.pumpAndSettle();

    expect(find.text('1件選択中'), findsOneWidget);
  });

  testWidgets('選択モード中の戻る操作（PopScope）で選択モードが解除される', (tester) async {
    final recipes = [const Recipe(id: 'r1', title: 'カレーライス')];

    await tester.pumpWidget(
      _buildHomeTestApp(stream: () => Stream.value(recipes)),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text('カレーライス'));
    await tester.pumpAndSettle();
    expect(find.text('1件選択中'), findsOneWidget);

    final popScopeFinder = find.byWidgetPredicate((widget) => widget is PopScope);
    final popScope = tester.widget<PopScope<Object?>>(popScopeFinder);
    expect(popScope.canPop, isFalse);
    popScope.onPopInvokedWithResult?.call(false, null);
    await tester.pumpAndSettle();

    expect(find.text('Recipe Pocket'), findsOneWidget);
    expect(tester.widget<PopScope<Object?>>(popScopeFinder).canPop, isTrue);
  });

  testWidgets('外部操作で全件0件になった場合は選択モードが自動解除される', (tester) async {
    final controller = StreamController<List<Recipe>>();
    addTearDown(controller.close);
    controller.add(const [Recipe(id: 'r1', title: 'カレーライス')]);

    await tester.pumpWidget(
      _buildHomeTestApp(stream: () => controller.stream),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text('カレーライス'));
    await tester.pumpAndSettle();
    expect(find.text('1件選択中'), findsOneWidget);

    controller.add(const []);
    await tester.pumpAndSettle();

    expect(find.text('Recipe Pocket'), findsOneWidget);
    expect(find.text('ようこそ、テストユーザー さん'), findsOneWidget);
  });

  testWidgets('リストから一度消えたレシピが再出現しても誤って選択状態にならない', (tester) async {
    final controller = StreamController<List<Recipe>>();
    addTearDown(controller.close);
    controller.add(const [
      Recipe(id: 'r1', title: 'カレーライス'),
      Recipe(id: 'r2', title: '親子丼'),
    ]);

    await tester.pumpWidget(
      _buildHomeTestApp(stream: () => controller.stream),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text('カレーライス'));
    await tester.pumpAndSettle();
    expect(find.text('1件選択中'), findsOneWidget);

    controller.add(const [Recipe(id: 'r2', title: '親子丼')]);
    await tester.pumpAndSettle();
    expect(find.text('0件選択中'), findsOneWidget);

    controller.add(const [
      Recipe(id: 'r1', title: 'カレーライス'),
      Recipe(id: 'r2', title: '親子丼'),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('0件選択中'), findsOneWidget);
  });

  testWidgets('検索中にリスト更新（編集・追加）された場合も検索結果へ即時反映される', (tester) async {
    final controller = StreamController<List<Recipe>>();
    addTearDown(controller.close);
    controller.add(const [
      Recipe(id: 'r1', title: 'カレーライス'),
      Recipe(id: 'r2', title: '親子丼'),
    ]);

    await tester.pumpWidget(
      _buildHomeTestApp(stream: () => controller.stream),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'カレー');
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    expect(find.text('カレーライス'), findsOneWidget);
    expect(find.text('親子丼'), findsNothing);

    controller.add(const [
      Recipe(id: 'r1', title: 'カレーライス'),
      Recipe(id: 'r2', title: 'カレーうどん'),
    ]);
    await tester.pumpAndSettle();

    expect(find.text('カレーライス'), findsOneWidget);
    expect(find.text('カレーうどん'), findsOneWidget);
  });

  testWidgets('検索結果0件で選択モード中のすべて選択ボタンは無効化される', (tester) async {
    final recipes = [const Recipe(id: 'r1', title: 'カレーライス')];

    await tester.pumpWidget(
      _buildHomeTestApp(stream: () => Stream.value(recipes)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('複数選択'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '存在しない料理');
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();

    final selectAllButton = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.select_all_rounded),
    );
    expect(selectAllButton.onPressed, isNull);
  });

  testWidgets('画像削除が未完了でも本体削除成功時点で選択解除と完了通知が行われる', (tester) async {
    final imageDeleteCompleter = Completer<void>();
    final fakeStorage = _FakeRecipeImageStorage();
    final recipes = [
      const Recipe(
        id: 'r1',
        title: 'カレーライス',
        imageStoragePath: 'users/test_uid/recipes/r1.jpg',
      ),
    ];

    await tester.pumpWidget(
      _buildHomeTestApp(
        stream: () => Stream.value(recipes),
        repository: _FakeRecipeRepository(),
        imageStorage: _DelayedFakeRecipeImageStorage(
          completer: imageDeleteCompleter,
          delegate: fakeStorage,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text('カレーライス'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('選択したレシピを削除'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '削除'));
    await tester.pumpAndSettle();

    expect(find.text('1件のレシピを削除しました。'), findsOneWidget);
    expect(find.text('Recipe Pocket'), findsOneWidget);

    imageDeleteCompleter.complete();
    await tester.pumpAndSettle();
    expect(fakeStorage.deletedPaths, ['users/test_uid/recipes/r1.jpg']);
  });
}

class _DelayedFakeRecipeImageStorage extends Fake implements RecipeImageStorage {
  _DelayedFakeRecipeImageStorage({
    required this.completer,
    required this.delegate,
  });

  final Completer<void> completer;
  final _FakeRecipeImageStorage delegate;

  @override
  Future<void> deleteByPath(String storagePath, {String? ownerUid}) async {
    await completer.future;
    await delegate.deleteByPath(storagePath, ownerUid: ownerUid);
  }
}
