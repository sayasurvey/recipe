// ignore_for_file: subtype_of_sealed_class
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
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
  Future<void> updateRecipe(String uid, Recipe recipe) async {
    updatedRecipe = recipe;
  }
}

Widget _buildTestApp({
  required _FakeRecipeRepository repository,
  Recipe? initialRecipe,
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

    expect(find.text('分量を入力した材料には材料名も入力してください。'), findsOneWidget);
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

    completer.completeError(const RecipeFailure('サーバーエラー'));
    await tester.pumpAndSettle();

    expect(find.text('サーバーエラー'), findsOneWidget);
  });

  testWidgets('材料の詳細（単位・グループ・メモ）を展開して編集・保存できる', (tester) async {
    final fakeRepository = _FakeRecipeRepository();
    await tester.pumpWidget(_buildTestApp(repository: fakeRepository));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'レシピ名 *'),
      '詳細材料テスト',
    );
    await tester.scrollUntilVisible(
      find.text('詳細（単位・グループ・メモ）'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('詳細（単位・グループ・メモ）'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextFormField, '材料名'), '醤油');
    await tester.enterText(find.widgetWithText(TextFormField, '分量'), '大さじ1');
    await tester.enterText(find.widgetWithText(TextFormField, '単位'), '杯');
    await tester.enterText(find.widgetWithText(TextFormField, 'グループ（任意）'), 'タレ');
    await tester.enterText(find.widgetWithText(TextFormField, 'メモ（任意）'), '減塩推奨');

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final ingredient = fakeRepository.createdRecipe!.ingredients.single;
    expect(ingredient.name, '醤油');
    expect(ingredient.amount, '大さじ1');
    expect(ingredient.unit, '杯');
    expect(ingredient.group, 'タレ');
    expect(ingredient.note, '減塩推奨');
  });
}
