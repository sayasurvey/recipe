// ignore_for_file: subtype_of_sealed_class
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/folders/data/folder_repository.dart';
import 'package:recipe_pocket/features/folders/domain/folder.dart';
import 'package:recipe_pocket/features/folders/presentation/folder_providers.dart';
import 'package:recipe_pocket/features/folders/presentation/folder_recipes_screen.dart';
import 'package:recipe_pocket/features/folders/presentation/folders_screen.dart';
import 'package:recipe_pocket/features/folders/presentation/widgets/folder_assign_sheet.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';

class _FakeUser extends Fake implements User {
  @override
  String get uid => 'test_uid';
}

class _FakeFolderRepository extends Fake implements FolderRepository {
  _FakeFolderRepository({
    this.onDeleteFolder,
  });

  final Future<void> Function(String uid, String folderId)? onDeleteFolder;

  @override
  Future<void> deleteFolder(String uid, String folderId) async {
    if (onDeleteFolder != null) {
      await onDeleteFolder!(uid, folderId);
    }
  }
}

class _FakeRecipeRepository extends Fake implements RecipeRepository {
  _FakeRecipeRepository({this.onUpdateRecipeFolders});

  final Future<void> Function(
    String uid, {
    required String recipeId,
    required List<String> folderIds,
  })? onUpdateRecipeFolders;

  @override
  Future<void> updateRecipeFolders(
    String uid, {
    required String recipeId,
    required List<String> folderIds,
  }) async {
    if (onUpdateRecipeFolders != null) {
      await onUpdateRecipeFolders!(
        uid,
        recipeId: recipeId,
        folderIds: folderIds,
      );
    }
  }
}

Widget _buildTestApp({
  required List<RecipeFolder> folders,
  required List<Recipe> recipes,
  FolderRepository? folderRepository,
  RecipeRepository? recipeRepository,
  String initialLocation = AppRoutes.folders,
}) {
  final router = GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(
        path: AppRoutes.folders,
        builder: (context, state) => const FoldersScreen(),
      ),
      GoRoute(
        path: AppRoutes.folderRecipes,
        builder: (context, state) => FolderRecipesScreen(
          folderId: state.pathParameters['id'] ?? '',
        ),
      ),
      GoRoute(
        path: AppRoutes.recipeDetail,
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
      foldersProvider.overrideWith((ref) => Stream.value(folders)),
      for (final folder in folders)
        folderByIdProvider(folder.id).overrideWith(
          (ref) => Stream.value(folder),
        ),
      recipesProvider.overrideWith((ref) => Stream.value(recipes)),
      if (folderRepository != null)
        folderRepositoryProvider.overrideWithValue(folderRepository),
      if (recipeRepository != null)
        recipeRepositoryProvider.overrideWithValue(recipeRepository),
    ],
    child: Consumer(
      builder: (context, ref, _) {
        // 実際のアプリと同様に authStateChangesProvider を購読状態に保つ
        ref.watch(authStateChangesProvider);
        return MaterialApp.router(routerConfig: router);
      },
    ),
  );
}

void main() {
  testWidgets('フォルダが0件の場合は空状態メッセージを表示する', (tester) async {
    await tester.pumpWidget(
      _buildTestApp(folders: const [], recipes: const []),
    );
    await tester.pumpAndSettle();

    expect(find.text('まだフォルダがありません'), findsOneWidget);
    expect(find.text('最初のフォルダを作成'), findsOneWidget);
  });

  testWidgets('フォルダ一覧に件数が表示され、タップでフォルダ内レシピ一覧へ遷移する', (tester) async {
    const folder = RecipeFolder(
      id: 'f1',
      name: '平日15分レシピ',
      iconName: 'timer',
      colorHex: '#FF7043',
      sortOrder: 0,
    );
    const recipes = [
      Recipe(id: 'r1', title: '親子丼', folderIds: ['f1']),
      Recipe(id: 'r2', title: 'カレー', folderIds: []),
    ];

    await tester.pumpWidget(
      _buildTestApp(folders: const [folder], recipes: recipes),
    );
    await tester.pumpAndSettle();

    expect(find.text('平日15分レシピ'), findsOneWidget);
    expect(find.text('1件のレシピ'), findsOneWidget);

    await tester.tap(find.text('平日15分レシピ'));
    await tester.pumpAndSettle();

    expect(find.text('親子丼'), findsOneWidget);
    expect(find.text('カレー'), findsNothing);
  });

  testWidgets('フォルダの安全削除確認ダイアログでレシピが削除されない旨を表示し削除を実行する', (tester) async {
    String? deletedFolderId;
    const folder = RecipeFolder(id: 'f1', name: '鶏肉料理');
    const recipes = [
      Recipe(id: 'r1', title: '唐揚げ', folderIds: ['f1']),
    ];

    await tester.pumpWidget(
      _buildTestApp(
        folders: const [folder],
        recipes: recipes,
        folderRepository: _FakeFolderRepository(
          onDeleteFolder: (_, folderId) async {
            deletedFolderId = folderId;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('フォルダ操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('削除'));
    await tester.pumpAndSettle();

    expect(find.text('フォルダを削除しますか？'), findsOneWidget);
    expect(find.textContaining('中の1件のレシピは削除されず'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '削除'));
    await tester.pumpAndSettle();

    expect(deletedFolderId, 'f1');
  });

  testWidgets('FolderAssignSheet で複数フォルダを選択して保存できる', (tester) async {
    List<String>? savedFolderIds;
    const folders = [
      RecipeFolder(id: 'f1', name: '時短'),
      RecipeFolder(id: 'f2', name: '鶏肉'),
    ];
    const recipe = Recipe(id: 'r1', title: 'ネギ塩チキン', folderIds: ['f1']);

    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          foldersProvider.overrideWith((ref) => Stream.value(folders)),
          recipeRepositoryProvider.overrideWithValue(
            _FakeRecipeRepository(
              onUpdateRecipeFolders: (_, {
                required recipeId,
                required folderIds,
              }) async {
                savedFolderIds = folderIds;
              },
            ),
          ),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            // 実際のアプリと同様に authStateChangesProvider を購読状態に保つ
            ref.watch(authStateChangesProvider);
            return MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) => ElevatedButton(
                    onPressed: () =>
                        showFolderAssignSheet(context, recipe: recipe),
                    child: const Text('開く'),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('開く'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('鶏肉'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(savedFolderIds, unorderedEquals(['f1', 'f2']));
  });
}
