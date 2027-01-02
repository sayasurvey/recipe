import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/folders/domain/folder.dart';
import 'package:recipe_pocket/features/folders/presentation/folder_providers.dart';
import 'package:recipe_pocket/features/home/presentation/home_screen.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_form_draft.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';

void main() {
  group('HomeSmartFilter', () {
    const existingFolderIds = {'f1', 'f2'};

    test('各スマートフィルターが期待通りにレシピを判定する', () {
      const favorite = Recipe(
        id: 'r1',
        title: 'お気に入り',
        isFavorite: true,
        rating: 3.5,
        folderIds: ['f1'],
      );
      const highRated = Recipe(
        id: 'r2',
        title: '高評価',
        rating: 4.0,
        folderIds: ['f2'],
      );
      const uncategorizedEmpty = Recipe(
        id: 'r3',
        title: '未分類（空）',
        folderIds: [],
      );
      const uncategorizedDeletedFolder = Recipe(
        id: 'r4',
        title: '未分類（削除済みフォルダのみ）',
        folderIds: ['deleted_folder'],
      );

      expect(HomeSmartFilter.all.matches(favorite, existingFolderIds), isTrue);
      expect(
        HomeSmartFilter.favorite.matches(favorite, existingFolderIds),
        isTrue,
      );
      expect(
        HomeSmartFilter.favorite.matches(highRated, existingFolderIds),
        isFalse,
      );
      expect(
        HomeSmartFilter.highRated.matches(highRated, existingFolderIds),
        isTrue,
      );
      expect(
        HomeSmartFilter.highRated.matches(favorite, existingFolderIds),
        isFalse,
      );
      expect(
        HomeSmartFilter.uncategorized.matches(
          uncategorizedEmpty,
          existingFolderIds,
        ),
        isTrue,
      );
      expect(
        HomeSmartFilter.uncategorized.matches(
          uncategorizedDeletedFolder,
          existingFolderIds,
        ),
        isTrue,
      );
      expect(
        HomeSmartFilter.uncategorized.matches(favorite, existingFolderIds),
        isFalse,
      );
    });
  });

  group('RecipeFormDraft のフォルダ操作', () {
    test('toggleFolder / addFolderId / hasFolderIdsChanged が正しく動作する', () {
      final draft = RecipeFormDraft(
        initialRecipe: const Recipe(
          id: 'r1',
          title: '親子丼',
          folderIds: ['f1'],
        ),
      );
      addTearDown(draft.dispose);

      expect(draft.hasFolderIdsChanged, isFalse);

      draft.toggleFolder('f2');
      expect(draft.folderIdsNotifier.value, ['f1', 'f2']);
      expect(draft.hasFolderIdsChanged, isTrue);
      expect(draft.isDirtyNotifier.value, isTrue);

      draft.toggleFolder('f2');
      expect(draft.folderIdsNotifier.value, ['f1']);
      expect(draft.hasFolderIdsChanged, isFalse);

      draft.addFolderId('f1');
      expect(draft.folderIdsNotifier.value, ['f1']);

      draft.addFolderId('f3');
      expect(draft.folderIdsNotifier.value, ['f1', 'f3']);
      expect(draft.hasFolderIdsChanged, isTrue);
    });

    test('上限件数（Recipe.maxFolderIds）を超えて追加できない', () {
      final initialIds = List.generate(Recipe.maxFolderIds, (i) => 'f_$i');
      final draft = RecipeFormDraft(
        initialRecipe: Recipe(
          id: 'r1',
          title: '大量フォルダ',
          folderIds: initialIds,
        ),
      );
      addTearDown(draft.dispose);

      draft.toggleFolder('overflow');
      expect(draft.folderIdsNotifier.value.length, Recipe.maxFolderIds);

      draft.addFolderId('overflow_2');
      expect(draft.folderIdsNotifier.value.length, Recipe.maxFolderIds);
    });
  });

  testWidgets('HomeScreen のスマートフィルターチップで表示レシピを絞り込める', (tester) async {
    const folders = [RecipeFolder(id: 'f1', name: '時短')];
    const recipes = [
      Recipe(
        id: 'r1',
        title: 'お気に入りレシピ',
        isFavorite: true,
        rating: 3.0,
        folderIds: ['f1'],
      ),
      Recipe(
        id: 'r2',
        title: '未分類レシピ',
        rating: 4.5,
        folderIds: [],
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          foldersProvider.overrideWith((ref) => Stream.value(folders)),
          recipesProvider.overrideWith((ref) => Stream.value(recipes)),
        ],
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('お気に入りレシピ'), findsOneWidget);
    expect(find.text('未分類レシピ'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'お気に入り'));
    await tester.pumpAndSettle();
    expect(find.text('お気に入りレシピ'), findsOneWidget);
    expect(find.text('未分類レシピ'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, '未分類'));
    await tester.pumpAndSettle();
    expect(find.text('お気に入りレシピ'), findsNothing);
    expect(find.text('未分類レシピ'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, '★4以上'));
    await tester.pumpAndSettle();
    expect(find.text('お気に入りレシピ'), findsNothing);
    expect(find.text('未分類レシピ'), findsOneWidget);
  });
}
