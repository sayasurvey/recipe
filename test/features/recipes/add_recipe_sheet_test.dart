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
    ],
  );

  return MaterialApp.router(routerConfig: router);
}

void main() {
  testWidgets('ボトムシートに3つの登録方法が表示されAI系は無効化されている', (tester) async {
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
    expect(urlTile.enabled, isFalse);
    expect(photoTile.enabled, isFalse);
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
}
