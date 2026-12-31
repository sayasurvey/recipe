// ignore_for_file: subtype_of_sealed_class
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';

class _FakeUser extends Fake implements User {
  @override
  String get uid => 'test_uid';

  @override
  String? get displayName => 'テストユーザー';
}

Future<void> _pumpEditRoute(
  WidgetTester tester,
  Stream<Recipe?> Function() stream,
) async {
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      authStateChangesProvider.overrideWith(
        (ref) => Stream.value(_FakeUser()),
      ),
      recipesProvider.overrideWith((ref) => Stream.value(const [])),
      recipeByIdProvider('r1').overrideWith((ref) => stream()),
    ],
  );
  addTearDown(container.dispose);

  final authSub = container.listen(authStateChangesProvider, (_, _) {});
  addTearDown(authSub.close);
  await container.read(authStateChangesProvider.future);

  final router = container.read(appRouterProvider);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  router.go(AppRoutes.recipeEditPath('r1'));
  await tester.pumpAndSettle();
}

void main() {
  test('recipeDetailPath と recipeEditPath は特殊文字を URL エンコードする', () {
    expect(AppRoutes.recipeDetailPath('a/b c'), '/recipes/a%2Fb%20c');
    expect(AppRoutes.recipeEditPath('a/b c'), '/recipes/a%2Fb%20c/edit');
  });

  testWidgets('編集ルートはレシピ未存在時にメッセージを表示する', (tester) async {
    await _pumpEditRoute(tester, () => Stream.value(null));
    expect(find.text('レシピが見つかりませんでした。'), findsOneWidget);
  });

  testWidgets('編集ルートはエラー時にメッセージを表示する', (tester) async {
    await _pumpEditRoute(tester, () => Stream.error(Exception('fail')));
    expect(find.text('レシピの読み込みに失敗しました。'), findsOneWidget);
  });

  testWidgets('編集ルートはデータありの場合に編集フォームを表示する', (tester) async {
    await _pumpEditRoute(
      tester,
      () => Stream.value(const Recipe(id: 'r1', title: '編集対象レシピ')),
    );
    expect(find.text('編集対象レシピ'), findsOneWidget);
    expect(find.text('レシピを編集'), findsOneWidget);
  });

  testWidgets('編集画面表示中にストリームから null が流れてもフォームが維持される', (tester) async {
    final controller = StreamController<Recipe?>();
    addTearDown(controller.close);

    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        authStateChangesProvider.overrideWith(
          (ref) => Stream.value(_FakeUser()),
        ),
        recipesProvider.overrideWith((ref) => Stream.value(const [])),
        recipeByIdProvider('r1').overrideWith((ref) => controller.stream),
      ],
    );
    addTearDown(container.dispose);

    final authSub = container.listen(authStateChangesProvider, (_, _) {});
    addTearDown(authSub.close);
    await container.read(authStateChangesProvider.future);

    final router = container.read(appRouterProvider);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    router.go(AppRoutes.recipeEditPath('r1'));
    await tester.pump();

    controller.add(const Recipe(id: 'r1', title: '編集中レシピ'));
    await tester.pumpAndSettle();
    expect(find.text('編集中レシピ'), findsOneWidget);

    // 編集中に別端末で削除されたケースを模擬
    controller.add(null);
    await tester.pumpAndSettle();

    expect(find.text('編集中レシピ'), findsOneWidget);
    expect(find.text('レシピが見つかりませんでした。'), findsNothing);
  });
}
