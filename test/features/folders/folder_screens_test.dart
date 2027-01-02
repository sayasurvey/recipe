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
import 'package:recipe_pocket/features/folders/presentation/widgets/folder_action_menu.dart';
import 'package:recipe_pocket/features/folders/presentation/widgets/folder_assign_sheet.dart';
import 'package:recipe_pocket/features/folders/presentation/widgets/folder_form_sheet.dart';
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
    this.onCreateFolder,
    this.onUpdateFolder,
    this.onReorderFolders,
  });

  final Future<void> Function(String uid, String folderId)? onDeleteFolder;
  final Future<String> Function(String uid, RecipeFolder folder)?
  onCreateFolder;
  final Future<void> Function(String uid, RecipeFolder folder)? onUpdateFolder;
  final Future<void> Function(String uid, List<String> orderedIds)?
  onReorderFolders;

  @override
  Future<String> createFolder(String uid, RecipeFolder folder) async {
    if (onCreateFolder != null) {
      return onCreateFolder!(uid, folder);
    }
    return 'created_id';
  }

  @override
  Future<void> updateFolder(String uid, RecipeFolder folder) async {
    if (onUpdateFolder != null) {
      await onUpdateFolder!(uid, folder);
    }
  }

  @override
  Future<void> reorderFolders(String uid, List<String> orderedFolderIds) async {
    if (onReorderFolders != null) {
      await onReorderFolders!(uid, orderedFolderIds);
    }
  }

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

  testWidgets('FoldersScreen で並び替えモードの開始とキャンセルができる', (tester) async {
    const folders = [
      RecipeFolder(id: 'f1', name: '時短', sortOrder: 0),
      RecipeFolder(id: 'f2', name: '定番', sortOrder: 1),
    ];

    await tester.pumpWidget(
      _buildTestApp(folders: folders, recipes: const []),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('並び替え'));
    await tester.pumpAndSettle();

    expect(find.text('並び替え'), findsOneWidget);
    expect(find.text('保存'), findsOneWidget);

    await tester.tap(find.byTooltip('キャンセル'));
    await tester.pumpAndSettle();

    expect(find.text('フォルダ'), findsOneWidget);
  });

  testWidgets('FolderRecipesScreen で検索と不存在表示が機能する', (tester) async {
    const folder = RecipeFolder(id: 'f1', name: '平日15分');
    const recipes = [
      Recipe(id: 'r1', title: '親子丼', folderIds: ['f1']),
      Recipe(id: 'r2', title: '豚汁', folderIds: ['f1']),
    ];

    await tester.pumpWidget(
      _buildTestApp(
        folders: const [folder],
        recipes: recipes,
        initialLocation: AppRoutes.folderRecipesPath('f1'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('親子丼'), findsOneWidget);
    expect(find.text('豚汁'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'おやこ');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();

    expect(find.text('親子丼'), findsOneWidget);
    expect(find.text('豚汁'), findsNothing);
  });

  testWidgets('FolderAssignSheet は foldersProvider 未ロード時に保存ボタンを無効化する', (
    tester,
  ) async {
    const recipe = Recipe(id: 'r1', title: 'ネギ塩チキン', folderIds: ['f1']);

    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          foldersProvider.overrideWith((ref) => const Stream.empty()),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            ref.watch(authStateChangesProvider);
            ref.watch(foldersProvider);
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
    await tester.pump();

    await tester.tap(find.text('開く'));
    await tester.pump();

    final saveButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '保存'),
    );
    expect(saveButton.onPressed, isNull);
  });

  testWidgets('FoldersScreen の並び替えモードで保存を実行できる', (tester) async {
    List<String>? savedOrder;
    const folders = [
      RecipeFolder(id: 'f1', name: '時短', sortOrder: 0),
      RecipeFolder(id: 'f2', name: '定番', sortOrder: 1),
    ];

    await tester.pumpWidget(
      _buildTestApp(
        folders: folders,
        recipes: const [],
        folderRepository: _FakeFolderRepository(
          onReorderFolders: (_, orderedIds) async {
            savedOrder = orderedIds;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('並び替え'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(TextButton, '保存'));
    await tester.pumpAndSettle();

    expect(savedOrder, ['f1', 'f2']);
    expect(find.text('フォルダの並び順を保存しました。'), findsOneWidget);
  });

  testWidgets('FolderFormSheet でバリデーションと新規作成・編集ができる', (tester) async {
    RecipeFolder? created;
    RecipeFolder? updated;

    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          foldersProvider.overrideWith((ref) => Stream.value(const [])),
          folderRepositoryProvider.overrideWithValue(
            _FakeFolderRepository(
              onCreateFolder: (_, folder) async {
                created = folder;
                return 'new_f1';
              },
              onUpdateFolder: (_, folder) async {
                updated = folder;
              },
            ),
          ),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            ref.watch(authStateChangesProvider);
            ref.watch(foldersProvider);
            return MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) => Column(
                    children: [
                      ElevatedButton(
                        onPressed: () => showFolderFormSheet(context),
                        child: const Text('新規'),
                      ),
                      ElevatedButton(
                        onPressed: () => showFolderFormSheet(
                          context,
                          initialFolder: const RecipeFolder(
                            id: 'f1',
                            name: '旧名',
                          ),
                        ),
                        child: const Text('編集'),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 新規作成（空文字バリデーション→有効値送信）
    await tester.tap(find.text('新規'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'フォルダを作成'));
    await tester.pumpAndSettle();
    expect(find.text('フォルダ名を入力してください。'), findsOneWidget);
    expect(created, isNull);

    await tester.enterText(find.byType(TextFormField), '作り置き');
    await tester.tap(find.widgetWithText(FilledButton, 'フォルダを作成'));
    await tester.pumpAndSettle();
    expect(created?.name, '作り置き');

    // 編集送信
    await tester.tap(find.text('編集'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField), '新名');
    await tester.tap(find.widgetWithText(FilledButton, '変更を保存'));
    await tester.pumpAndSettle();
    expect(updated?.id, 'f1');
    expect(updated?.name, '新名');
  });

  testWidgets('FoldersScreen でエラー表示と再読み込みボタンが機能する', (tester) async {
    var shouldFail = true;
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          foldersProvider.overrideWith((ref) {
            if (shouldFail) {
              return Stream.error(Exception('load error'));
            }
            return Stream.value(const [RecipeFolder(id: 'f1', name: '回復後')]);
          }),
          recipesProvider.overrideWith((ref) => Stream.value(const [])),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            ref.watch(authStateChangesProvider);
            return const MaterialApp(home: FoldersScreen());
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('フォルダ一覧の読み込みに失敗しました。'), findsOneWidget);
    shouldFail = false;
    await tester.tap(find.widgetWithText(FilledButton, '再読み込み'));
    await tester.pumpAndSettle();

    expect(find.text('回復後'), findsOneWidget);
  });

  testWidgets('FolderRecipesScreen でフォルダ不存在を表示する', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          folderByIdProvider('missing').overrideWith(
            (ref) => Stream.value(null),
          ),
          recipesProvider.overrideWith((ref) => Stream.value(const [])),
        ],
        child: const MaterialApp(
          home: FolderRecipesScreen(folderId: 'missing'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('フォルダが見つかりませんでした。'), findsOneWidget);
  });

  testWidgets('FolderRecipesScreen でレシピ0件の空表示ができる', (tester) async {
    await tester.pumpWidget(
      _buildTestApp(
        folders: const [RecipeFolder(id: 'empty', name: '空フォルダ')],
        recipes: const [],
        initialLocation: AppRoutes.folderRecipesPath('empty'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('このフォルダにはまだレシピがありません'), findsOneWidget);
  });

  testWidgets('FolderRecipesScreen でエラー表示と再読み込みが機能する', (tester) async {
    var shouldFail = true;
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          folderByIdProvider('f_err').overrideWith((ref) {
            if (shouldFail) {
              return Stream.error(Exception('folder error'));
            }
            return Stream.value(
              const RecipeFolder(id: 'f_err', name: '復旧フォルダ'),
            );
          }),
          recipesProvider.overrideWith((ref) => Stream.value(const [])),
        ],
        child: const MaterialApp(
          home: FolderRecipesScreen(folderId: 'f_err'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('フォルダの読み込みに失敗しました。'), findsOneWidget);

    shouldFail = false;
    await tester.tap(find.widgetWithText(FilledButton, '再読み込み'));
    await tester.pumpAndSettle();
    expect(find.text('復旧フォルダ'), findsOneWidget);
  });

  testWidgets('FolderRecipesScreen で削除実行後に一覧へ戻る', (tester) async {
    String? deletedId;
    const folder = RecipeFolder(id: 'f1', name: '削除するフォルダ');

    await tester.pumpWidget(
      _buildTestApp(
        folders: const [folder],
        recipes: const [],
        initialLocation: AppRoutes.folderRecipesPath('f1'),
        folderRepository: _FakeFolderRepository(
          onDeleteFolder: (_, id) async {
            deletedId = id;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(PopupMenuButton<FolderAction>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('フォルダを削除'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '削除'));
    await tester.pumpAndSettle();

    expect(deletedId, 'f1');
    expect(find.text('フォルダ'), findsOneWidget);
  });
}
