// ignore_for_file: subtype_of_sealed_class
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/folders/domain/folder.dart';
import 'package:recipe_pocket/features/folders/presentation/folder_providers.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_form_screen.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';

class _FakeUser extends Fake implements User {
  @override
  String get uid => 'test_uid';
}

class _FakeRecipeRepository extends Fake implements RecipeRepository {
  _FakeRecipeRepository({this.onCreate});

  final Future<String> Function(String uid, Recipe recipe)? onCreate;

  Recipe? createdRecipe;
  String? createdUid;
  Recipe? updatedRecipe;
  bool? updatedIncludeFolderIds;

  @override
  Future<String> createRecipe(String uid, Recipe recipe) async {
    createdUid = uid;
    createdRecipe = recipe;
    if (onCreate != null) {
      return onCreate!(uid, recipe);
    }
    return 'new_recipe_123';
  }

  @override
  Future<void> updateRecipe(
    String uid,
    Recipe recipe, {
    bool includeFolderIds = false,
  }) async {
    updatedRecipe = recipe;
    updatedIncludeFolderIds = includeFolderIds;
  }
}

Widget _buildTestApp({
  required _FakeRecipeRepository repository,
  Recipe? initialRecipe,
  List<RecipeFolder> folders = const [],
}) {
  final router = GoRouter(
    initialLocation: initialRecipe == null ? '/recipes/new' : '/recipes/r1',
    routes: [
      GoRoute(
        path: '/recipes/new',
        builder: (context, state) => Consumer(
          builder: (context, ref, _) {
            ref.watch(authStateChangesProvider);
            return const RecipeFormScreen();
          },
        ),
      ),
      GoRoute(
        path: '/recipes/r1',
        builder: (context, state) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => context.push('/recipes/r1/edit'),
              child: const Text('詳細画面'),
            ),
          ),
        ),
      ),
      GoRoute(
        path: '/recipes/r1/edit',
        builder: (context, state) => Consumer(
          builder: (context, ref, _) {
            ref.watch(authStateChangesProvider);
            return RecipeFormScreen(initialRecipe: initialRecipe);
          },
        ),
      ),
      GoRoute(
        path: '/recipes/:id',
        builder: (context, state) => Scaffold(
          body: Center(
            child: Text('詳細画面:${state.pathParameters['id']}'),
          ),
        ),
      ),
    ],
  );

  return ProviderScope(
    overrides: [
      authStateChangesProvider.overrideWith((ref) => Stream.value(_FakeUser())),
      foldersProvider.overrideWith((ref) => Stream.value(folders)),
      recipeRepositoryProvider.overrideWithValue(repository),
    ],
    child: MaterialApp.router(routerConfig: router),
  );
}

void main() {
  testWidgets('レシピ名が空の場合はバリデーションエラーを表示し保存しない', (tester) async {
    final fakeRepository = _FakeRecipeRepository();
    await tester.pumpWidget(_buildTestApp(repository: fakeRepository));
    await tester.pumpAndSettle();

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('レシピ名を入力してください。'), findsOneWidget);
    expect(fakeRepository.createdRecipe, isNull);
  });

  testWidgets('レシピ名・材料・手順を入力して保存すると登録され詳細画面へ遷移する', (tester) async {
    final fakeRepository = _FakeRecipeRepository();
    await tester.pumpWidget(_buildTestApp(repository: fakeRepository));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'レシピ名 *'),
      '鶏むね肉のネギ塩だれ',
    );
    await tester.scrollUntilVisible(
      find.widgetWithText(TextFormField, '材料名'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, '材料名'),
      '鶏むね肉',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, '分量'),
      '300g',
    );
    expect(find.widgetWithText(TextFormField, '単位'), findsNothing);
    expect(find.widgetWithText(TextFormField, 'グループ（任意）'), findsNothing);
    expect(find.widgetWithText(TextFormField, 'メモ（任意）'), findsNothing);

    await tester.scrollUntilVisible(
      find.widgetWithText(TextFormField, '手順'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, '手順'),
      '鶏むね肉をそぎ切りにする。',
    );

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(fakeRepository.createdUid, 'test_uid');
    expect(fakeRepository.createdRecipe, isNotNull);
    expect(fakeRepository.createdRecipe!.title, '鶏むね肉のネギ塩だれ');
    expect(fakeRepository.createdRecipe!.ingredients.single.name, '鶏むね肉');
    expect(fakeRepository.createdRecipe!.ingredients.single.amount, '300g');
    expect(fakeRepository.createdRecipe!.steps.single.instruction, '鶏むね肉をそぎ切りにする。');
    expect(find.text('詳細画面:new_recipe_123'), findsOneWidget);
  });

  testWidgets('分量のみ入力した材料がある場合はエラーを表示して保存しない', (tester) async {
    final fakeRepository = _FakeRecipeRepository();
    await tester.pumpWidget(_buildTestApp(repository: fakeRepository));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'レシピ名 *'),
      'テスト料理',
    );
    await tester.scrollUntilVisible(
      find.widgetWithText(TextFormField, '分量'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(find.widgetWithText(TextFormField, '分量'), '100g');

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('1番目の材料：分量を入力した材料には材料名も入力してください。'), findsOneWidget);
    expect(fakeRepository.createdRecipe, isNull);
  });

  testWidgets('編集モードでは既存値を表示し、既存IDと衝突せず材料を追加・更新できる', (tester) async {
    final fakeRepository = _FakeRecipeRepository();
    const initialRecipe = Recipe(
      id: 'r1',
      title: '旧カレー',
      servings: 4,
      sourceType: RecipeSourceType.book,
      sourceBookTitle: '定番レシピ',
      sourceBookPage: 'p.10',
      ingredients: [
        Ingredient(id: 'ing_5', name: '玉ねぎ', amount: '2個'),
      ],
      steps: [
        RecipeStep(order: 1, instruction: '炒める', note: '中火'),
      ],
      rating: 4.0,
      isFavorite: true,
    );

    await tester.pumpWidget(
      _buildTestApp(repository: fakeRepository, initialRecipe: initialRecipe),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('詳細画面'));
    await tester.pumpAndSettle();

    expect(find.text('レシピを編集'), findsOneWidget);
    expect(find.text('旧カレー'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'レシピ名 *'),
      '新カレー',
    );

    await tester.scrollUntilVisible(
      find.text('行を追加'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('行を追加'));
    await tester.pumpAndSettle();

    // SliverReorderableList は遅延ビルドのため、2行目が画面内に入るよう少しスクロールする
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -180));
    await tester.pumpAndSettle();

    // 追加された2行目に入力
    final nameFields = find.widgetWithText(TextFormField, '材料名');
    expect(nameFields, findsNWidgets(2));
    await tester.enterText(nameFields.last, 'にんじん');

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(fakeRepository.updatedRecipe, isNotNull);
    expect(fakeRepository.updatedRecipe!.title, '新カレー');
    expect(fakeRepository.updatedRecipe!.ingredients.length, 2);
    expect(
      fakeRepository.updatedRecipe!.ingredients[0].id,
      isNot(equals(fakeRepository.updatedRecipe!.ingredients[1].id)),
    );
  });

  testWidgets('引用元種別切替とURLバリデーションが動作する', (tester) async {
    final fakeRepository = _FakeRecipeRepository();
    await tester.pumpWidget(_buildTestApp(repository: fakeRepository));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'レシピ名 *'),
      'URLテスト',
    );
    await tester.tap(find.text('Webサイト'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'レシピURL'),
      'invalid-url',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(
      find.text('有効なURL（http:// または https://）を入力してください。'),
      findsOneWidget,
    );
    expect(fakeRepository.createdRecipe, isNull);
  });

  testWidgets('保存失敗時に SnackBar を表示し、送信中は二重送信を防止する', (tester) async {
    final completer = Completer<String>();
    var callCount = 0;
    final fakeRepository = _FakeRecipeRepository(
      onCreate: (_, _) {
        callCount++;
        return completer.future;
      },
    );

    await tester.pumpWidget(_buildTestApp(repository: fakeRepository));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'レシピ名 *'),
      '失敗テスト',
    );
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(callCount, 1);

    // 送信中に2回目をタップしても二重送信されないことを確認
    await tester.tap(find.text('レシピを登録'), warnIfMissed: false);
    await tester.pump();
    expect(callCount, 1);

    completer.completeError(const RecipeFailure('サーバーエラー'));
    await tester.pumpAndSettle();

    expect(find.text('サーバーエラー'), findsOneWidget);
  });

  testWidgets('コツメモのみ入力した手順がある場合はエラーを表示し保存しない', (tester) async {
    final fakeRepository = _FakeRecipeRepository();
    await tester.pumpWidget(_buildTestApp(repository: fakeRepository));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'レシピ名 *'),
      '手順エラーテスト',
    );
    await tester.scrollUntilVisible(
      find.widgetWithText(TextFormField, 'コツ・補足メモ（任意）'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'コツ・補足メモ（任意）'),
      '弱火でじっくり',
    );

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('1番目の手順：コツメモを入力した手順には手順テキストも入力してください。'), findsOneWidget);
    expect(fakeRepository.createdRecipe, isNull);
  });

  testWidgets('完全に空の材料行・手順行は自動除外され、材料・手順の削除もできる', (tester) async {
    final fakeRepository = _FakeRecipeRepository();
    await tester.pumpWidget(_buildTestApp(repository: fakeRepository));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'レシピ名 *'),
      '空行除外テスト',
    );

    await tester.scrollUntilVisible(
      find.byTooltip('材料を削除'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byTooltip('材料を削除'));
    await tester.pumpAndSettle();
    expect(find.text('材料が未登録です。「行を追加」から入力できます。'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.byTooltip('手順を削除'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byTooltip('手順を削除'));
    await tester.pumpAndSettle();
    expect(find.text('手順が未登録です。「手順を追加」から入力できます。'), findsOneWidget);

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(fakeRepository.createdRecipe, isNotNull);
    expect(fakeRepository.createdRecipe!.ingredients, isEmpty);
    expect(fakeRepository.createdRecipe!.steps, isEmpty);
  });

  testWidgets('お気に入り切替・評価タップ/再タップ解除・書籍モード保存と種別切替クリアが動作する', (tester) async {
    final fakeRepository = _FakeRecipeRepository();
    await tester.pumpWidget(_buildTestApp(repository: fakeRepository));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'レシピ名 *'),
      '書籍レシピテスト',
    );
    await tester.tap(find.byTooltip('お気に入りに追加'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Webサイト'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'レシピURL'),
      'https://example.com/should-be-cleared',
    );

    await tester.tap(find.text('レシピ本'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, '書籍名'),
      '毎日の定番ごはん',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'ページ番号'),
      'p.42',
    );

    await tester.scrollUntilVisible(
      find.byTooltip('星4'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    // 星4をタップして選択後、再タップで解除し、最後に星3を選択
    await tester.tap(find.byTooltip('星4'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('星4'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('星3'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final saved = fakeRepository.createdRecipe;
    expect(saved, isNotNull);
    expect(saved!.isFavorite, isTrue);
    expect(saved.rating, 3.0);
    expect(saved.sourceType, RecipeSourceType.book);
    expect(saved.sourceUrl, isNull);
    expect(saved.sourceBookTitle, '毎日の定番ごはん');
    expect(saved.sourceBookPage, 'p.42');
  });

  testWidgets('未保存の変更がある状態で戻る操作をすると破棄確認ダイアログが表示される', (tester) async {
    final fakeRepository = _FakeRecipeRepository();
    await tester.pumpWidget(_buildTestApp(repository: fakeRepository));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'レシピ名 *'),
      '編集途中',
    );
    await tester.pump();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('入力内容を破棄しますか？'), findsOneWidget);
    await tester.tap(find.text('編集を続ける'));
    await tester.pumpAndSettle();

    expect(find.text('レシピを登録'), findsOneWidget);
    expect(find.text('編集途中'), findsOneWidget);
  });

  testWidgets('未保存の変更がある状態で「破棄して戻る」を選択すると前の画面へ戻る', (tester) async {
    final fakeRepository = _FakeRecipeRepository();
    const initialRecipe = Recipe(id: 'r1', title: '既存レシピ');
    await tester.pumpWidget(
      _buildTestApp(repository: fakeRepository, initialRecipe: initialRecipe),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('詳細画面'));
    await tester.pumpAndSettle();
    expect(find.text('レシピを編集'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'レシピ名 *'),
      '破棄予定の変更',
    );
    await tester.pump();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('入力内容を破棄しますか？'), findsOneWidget);

    await tester.tap(find.text('破棄して戻る'));
    await tester.pumpAndSettle();

    expect(find.text('詳細画面'), findsOneWidget);
    expect(find.text('レシピを編集'), findsNothing);
    expect(fakeRepository.updatedRecipe, isNull);
  });

  testWidgets('材料と手順の並び替え結果が保存データに反映される', (tester) async {
    final fakeRepository = _FakeRecipeRepository();
    const initialRecipe = Recipe(
      id: 'r1',
      title: '並び替えテスト',
      ingredients: [
        Ingredient(id: 'ing_1', name: '玉ねぎ', amount: '1個'),
        Ingredient(id: 'ing_2', name: 'にんじん', amount: '1本'),
      ],
      steps: [
        RecipeStep(order: 1, instruction: '切る'),
        RecipeStep(order: 2, instruction: '炒める'),
      ],
    );

    await tester.pumpWidget(
      _buildTestApp(repository: fakeRepository, initialRecipe: initialRecipe),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('詳細画面'));
    await tester.pumpAndSettle();

    // 材料側の SliverReorderableList を取得して1番目を2番目へ移動
    await tester.scrollUntilVisible(
      find.text('材料'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    final ingredientList = tester
        .widgetList<SliverReorderableList>(find.byType(SliverReorderableList))
        .first;
    ingredientList.onReorderItem!(0, 1);
    await tester.pumpAndSettle();

    // 調理手順セクションまでスクロールしてから手順側の SliverReorderableList を取得
    await tester.scrollUntilVisible(
      find.text('手順を追加'),
      800,
      maxScrolls: 100,
      scrollable: find.byType(Scrollable).first,
    );
    final stepList = tester
        .widgetList<SliverReorderableList>(find.byType(SliverReorderableList))
        .last;
    stepList.onReorderItem!(0, 1);
    await tester.pumpAndSettle();

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final updated = fakeRepository.updatedRecipe;
    expect(updated, isNotNull);
    expect(updated!.ingredients.map((e) => e.name).toList(), ['にんじん', '玉ねぎ']);
    expect(updated.steps.map((e) => e.instruction).toList(), ['炒める', '切る']);
    expect(updated.steps.map((e) => e.order).toList(), [1, 2]);
  });

  testWidgets('材料・手順が上限(200件)に達すると追加ボタンが無効化される', (tester) async {
    final fakeRepository = _FakeRecipeRepository();
    final initialRecipe = Recipe(
      id: 'r1',
      title: '上限テスト',
      ingredients: List.generate(
        Recipe.maxIngredients,
        (i) => Ingredient(id: 'ing_$i', name: '材料$i'),
      ),
      steps: List.generate(
        Recipe.maxSteps,
        (i) => RecipeStep(order: i + 1, instruction: '手順$i'),
      ),
    );

    await tester.pumpWidget(
      _buildTestApp(repository: fakeRepository, initialRecipe: initialRecipe),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('詳細画面'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('行を追加'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    final addIngredientButton = tester.widget<TextButton>(
      find.ancestor(
        of: find.text('行を追加'),
        matching: find.byType(TextButton),
      ),
    );
    expect(addIngredientButton.onPressed, isNull);

    await tester.scrollUntilVisible(
      find.text('手順を追加'),
      800,
      maxScrolls: 100,
      scrollable: find.byType(Scrollable).first,
    );
    final addStepButton = tester.widget<TextButton>(
      find.ancestor(
        of: find.text('手順を追加'),
        matching: find.byType(TextButton),
      ),
    );
    expect(addStepButton.onPressed, isNull);
  });

  testWidgets('基準人数・調理時間の異常値でフォームエラーを表示し保存しない', (tester) async {
    final fakeRepository = _FakeRecipeRepository();
    await tester.pumpWidget(_buildTestApp(repository: fakeRepository));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'レシピ名 *'),
      '数値エラーテスト',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, '基準人数 *'),
      '0',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, '調理時間'),
      '10081',
    );

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('0より大きく1000以下で入力'), findsOneWidget);
    expect(find.text('0〜10080分で入力'), findsOneWidget);
    expect(fakeRepository.createdRecipe, isNull);
  });

  testWidgets('編集モードで未変更のまま戻ると破棄確認ダイアログは表示されない', (tester) async {
    final fakeRepository = _FakeRecipeRepository();
    const initialRecipe = Recipe(id: 'r1', title: '既存レシピ');
    await tester.pumpWidget(
      _buildTestApp(repository: fakeRepository, initialRecipe: initialRecipe),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('詳細画面'));
    await tester.pumpAndSettle();
    expect(find.text('レシピを編集'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('入力内容を破棄しますか？'), findsNothing);
    expect(find.text('詳細画面'), findsOneWidget);
  });

  testWidgets('編集モードで保存成功すると前の画面へ戻り更新完了メッセージを表示する', (tester) async {
    final fakeRepository = _FakeRecipeRepository();
    const initialRecipe = Recipe(id: 'r1', title: '旧タイトル');
    await tester.pumpWidget(
      _buildTestApp(repository: fakeRepository, initialRecipe: initialRecipe),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('詳細画面'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'レシピ名 *'),
      '更新後タイトル',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(fakeRepository.updatedRecipe?.title, '更新後タイトル');
    expect(find.text('詳細画面'), findsOneWidget);
    expect(find.text('レシピを更新しました。'), findsOneWidget);
  });

  testWidgets('長いリストで画面外にある不完全な材料行・手順行も保存前に検証される', (tester) async {
    final fakeRepository = _FakeRecipeRepository();
    final badIngredientRecipe = Recipe(
      id: 'r1',
      title: '画面外材料エラー',
      ingredients: [
        ...List.generate(
          50,
          (i) => Ingredient(id: 'ing_$i', name: '材料$i', amount: '1個'),
        ),
        const Ingredient(id: 'ing_bad', name: '', amount: '100g'),
      ],
    );

    await tester.pumpWidget(
      _buildTestApp(
        repository: fakeRepository,
        initialRecipe: badIngredientRecipe,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('詳細画面'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('51番目の材料：分量を入力した材料には材料名も入力してください。'), findsOneWidget);
    expect(fakeRepository.updatedRecipe, isNull);
  });

  testWidgets('長いリストで画面外にある不完全な手順行も保存前に検証される', (tester) async {
    final fakeRepository = _FakeRecipeRepository();
    final badStepRecipe = Recipe(
      id: 'r1',
      title: '画面外手順エラー',
      steps: [
        ...List.generate(
          50,
          (i) => RecipeStep(order: i + 1, instruction: '手順$i'),
        ),
        const RecipeStep(order: 51, instruction: '', note: '弱火で'),
      ],
    );

    await tester.pumpWidget(
      _buildTestApp(
        repository: fakeRepository,
        initialRecipe: badStepRecipe,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('詳細画面'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('51番目の手順：コツメモを入力した手順には手順テキストも入力してください。'), findsOneWidget);
    expect(fakeRepository.updatedRecipe, isNull);
  });

  testWidgets('エラー発生時に対象行が赤枠表示され、行を削除するとエラー状態が解除される', (tester) async {
    final fakeRepository = _FakeRecipeRepository();
    await tester.pumpWidget(_buildTestApp(repository: fakeRepository));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'レシピ名 *'),
      '赤枠テスト',
    );
    await tester.scrollUntilVisible(
      find.widgetWithText(TextFormField, '分量'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(find.widgetWithText(TextFormField, '分量'), '100g');

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    // エラー枠色（colorScheme.error）が材料行コンテナに適用されていることを確認
    final errorColor = Theme.of(
      tester.element(find.byType(RecipeFormScreen)),
    ).colorScheme.error;
    final hasRedBorder = tester.widgetList<Container>(find.byType(Container)).any(
      (container) {
        final decoration = container.decoration;
        if (decoration is BoxDecoration && decoration.border is Border) {
          final border = decoration.border as Border;
          return border.top.color == errorColor && border.top.width == 1.5;
        }
        return false;
      },
    );
    expect(hasRedBorder, isTrue);

    // 該当行を削除するとエラー枠が消え、保存が成功する
    await tester.tap(find.byTooltip('材料を削除'));
    await tester.pumpAndSettle();

    final stillHasRedBorder = tester
        .widgetList<Container>(find.byType(Container))
        .any((container) {
          final decoration = container.decoration;
          if (decoration is BoxDecoration && decoration.border is Border) {
            final border = decoration.border as Border;
            return border.top.color == errorColor && border.top.width == 1.5;
          }
          return false;
        });
    expect(stillHasRedBorder, isFalse);

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(fakeRepository.createdRecipe, isNotNull);
  });

  testWidgets('引用元種別を切り替えても入力が保持され、不正URL入力後に手動入力へ戻すと保存できる', (tester) async {
    final fakeRepository = _FakeRecipeRepository();
    await tester.pumpWidget(_buildTestApp(repository: fakeRepository));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'レシピ名 *'),
      '引用元切替テスト',
    );
    await tester.tap(find.text('Webサイト'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'レシピURL'),
      'invalid-url',
    );

    // 手動入力 -> Webサイトへ戻しても入力値が保持されている
    await tester.tap(find.text('手動入力'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Webサイト'));
    await tester.pumpAndSettle();
    expect(find.text('invalid-url'), findsOneWidget);

    // 手動入力に戻すと不正 URL のままでも保存できる（sourceUrl は null）
    await tester.tap(find.text('手動入力'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(fakeRepository.createdRecipe, isNotNull);
    expect(fakeRepository.createdRecipe!.sourceType, RecipeSourceType.manual);
    expect(fakeRepository.createdRecipe!.sourceUrl, isNull);
  });

  testWidgets('編集モードで備考と味のメモを変更して保存すると更新内容に反映される', (tester) async {
    final fakeRepository = _FakeRecipeRepository();
    const initialRecipe = Recipe(
      id: 'r1',
      title: 'メモ更新テスト',
      notes: '旧備考',
      tasteMemo: '旧味のメモ',
    );

    await tester.pumpWidget(
      _buildTestApp(repository: fakeRepository, initialRecipe: initialRecipe),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('詳細画面'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.widgetWithText(TextFormField, '味のメモ・感想'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, '味のメモ・感想'),
      '新味のメモ',
    );

    await tester.scrollUntilVisible(
      find.widgetWithText(TextFormField, '備考（アレンジ・日持ちなど）'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, '備考（アレンジ・日持ちなど）'),
      '新備考',
    );

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(fakeRepository.updatedRecipe, isNotNull);
    expect(fakeRepository.updatedRecipe!.notes, '新備考');
    expect(fakeRepository.updatedRecipe!.tasteMemo, '新味のメモ');
  });

  testWidgets('編集モードでフォルダチップを変更して保存すると includeFolderIds: true で更新する', (
    tester,
  ) async {
    final fakeRepository = _FakeRecipeRepository();
    const initialRecipe = Recipe(
      id: 'r1',
      title: 'フォルダ更新テスト',
      folderIds: ['f1'],
    );
    const folders = [
      RecipeFolder(id: 'f1', name: '時短'),
      RecipeFolder(id: 'f2', name: '定番'),
    ];

    await tester.pumpWidget(
      _buildTestApp(
        repository: fakeRepository,
        initialRecipe: initialRecipe,
        folders: folders,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('詳細画面'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('定番'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('定番'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(fakeRepository.updatedIncludeFolderIds, isTrue);
    expect(fakeRepository.updatedRecipe?.folderIds, ['f1', 'f2']);
  });
}
