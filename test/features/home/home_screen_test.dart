// ignore_for_file: subtype_of_sealed_class
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/home/presentation/home_screen.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';

class _FakeUser extends Fake implements User {
  @override
  String get uid => 'test_uid';

  @override
  String? get displayName => 'テストユーザー';
}

Widget _buildHomeTestApp({required Stream<List<Recipe>> Function() stream}) {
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
}
