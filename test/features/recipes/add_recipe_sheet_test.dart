import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/features/recipes/presentation/add_recipe_sheet.dart';

Widget _buildTestApp() {
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () => showAddRecipeSheet(context),
              child: const Text('開く'),
            ),
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.recipeCreate,
        builder: (context, state) => const Scaffold(
          body: Center(child: Text('新規登録フォーム')),
        ),
      ),
      GoRoute(
        path: AppRoutes.recipeBookImport,
        builder: (context, state) => const Scaffold(
          body: Center(child: Text('レシピ本取り込み画面')),
        ),
      ),
      GoRoute(
        path: AppRoutes.recipeUrlImport,
        builder: (context, state) => const Scaffold(
          body: Center(child: Text('URL取り込み画面')),
        ),
      ),
    ],
  );

  return MaterialApp.router(routerConfig: router);
}

void main() {
  testWidgets('ボトムシートに3つの登録方法が表示され、すべて有効化されている', (tester) async {
    await tester.pumpWidget(_buildTestApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('開く'));
    await tester.pumpAndSettle();

    expect(find.text('レシピを追加'), findsOneWidget);
    expect(find.text('手動で入力'), findsOneWidget);
    expect(find.text('URLから取り込み'), findsOneWidget);
    expect(find.text('写真・レシピ本から取り込み'), findsOneWidget);

    final manualTile = tester.widget<ListTile>(
      find.ancestor(
        of: find.text('手動で入力'),
        matching: find.byType(ListTile),
      ),
    );
    final urlTile = tester.widget<ListTile>(
      find.ancestor(
        of: find.text('URLから取り込み'),
        matching: find.byType(ListTile),
      ),
    );
    final photoTile = tester.widget<ListTile>(
      find.ancestor(
        of: find.text('写真・レシピ本から取り込み'),
        matching: find.byType(ListTile),
      ),
    );

    expect(manualTile.enabled, isTrue);
    expect(urlTile.enabled, isTrue);
    expect(photoTile.enabled, isTrue);
  });

  testWidgets('「URLから取り込み」をタップするとURL取り込み画面へ遷移する', (tester) async {
    await tester.pumpWidget(_buildTestApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('開く'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('URLから取り込み'));
    await tester.pumpAndSettle();

    expect(find.text('URL取り込み画面'), findsOneWidget);
  });

  testWidgets('「手動で入力」をタップすると新規登録画面へ遷移する', (tester) async {
    await tester.pumpWidget(_buildTestApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('開く'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('手動で入力'));
    await tester.pumpAndSettle();

    expect(find.text('新規登録フォーム'), findsOneWidget);
  });

  testWidgets('「写真・レシピ本から取り込み」をタップすると取り込み画面へ遷移する', (tester) async {
    await tester.pumpWidget(_buildTestApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('開く'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('写真・レシピ本から取り込み'));
    await tester.tap(find.text('写真・レシピ本から取り込み'));
    await tester.pumpAndSettle();

    expect(find.text('レシピ本取り込み画面'), findsOneWidget);
  });
}
