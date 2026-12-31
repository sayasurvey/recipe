// ignore_for_file: subtype_of_sealed_class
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
  Recipe? createdRecipe;
  String? createdUid;

  @override
  Future<String> createRecipe(String uid, Recipe recipe) async {
    createdUid = uid;
    createdRecipe = recipe;
    return 'new_recipe_123';
  }
}

Widget _buildTestApp({
  required _FakeRecipeRepository repository,
}) {
  final router = GoRouter(
    initialLocation: '/recipes/new',
    routes: [
      GoRoute(
        path: '/recipes/new',
        builder: (context, state) => Consumer(
          builder: (context, ref, _) {
            // 実アプリでは appRouterProvider が常時購読しているため、テストでも同様の状態を再現する
            ref.watch(authStateChangesProvider);
            return const RecipeFormScreen();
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
}
