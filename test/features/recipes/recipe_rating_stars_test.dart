import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/recipes/presentation/widgets/recipe_rating_stars.dart';

Widget _wrap(Widget child) {
  return MaterialApp(home: Scaffold(body: child));
}

void main() {
  group('RecipeRatingStars', () {
    testWidgets('showEmptyStars=false のとき評価値分の塗りつぶし星のみ描画する', (tester) async {
      await tester.pumpWidget(
        _wrap(const RecipeRatingStars(rating: 3.4)),
      );

      expect(find.byIcon(Icons.star_rounded), findsNWidgets(3));
      expect(find.byIcon(Icons.star_border_rounded), findsNothing);
      expect(find.bySemanticsLabel('評価 3'), findsOneWidget);
    });

    testWidgets('showEmptyStars=true のとき合計5個の星を描画する', (tester) async {
      await tester.pumpWidget(
        _wrap(const RecipeRatingStars(rating: 2.6, showEmptyStars: true)),
      );

      // 2.6 は四捨五入で 3
      expect(find.byIcon(Icons.star_rounded), findsNWidgets(3));
      expect(find.byIcon(Icons.star_border_rounded), findsNWidgets(2));
      expect(find.bySemanticsLabel('評価 3'), findsOneWidget);
    });

    testWidgets('範囲外の評価値は clamp(0, 5) される', (tester) async {
      await tester.pumpWidget(
        _wrap(const RecipeRatingStars(rating: -2, showEmptyStars: true)),
      );
      expect(find.byIcon(Icons.star_rounded), findsNothing);
      expect(find.byIcon(Icons.star_border_rounded), findsNWidgets(5));
      expect(find.bySemanticsLabel('評価 0'), findsOneWidget);

      await tester.pumpWidget(
        _wrap(const RecipeRatingStars(rating: 7.5, showEmptyStars: true)),
      );
      expect(find.byIcon(Icons.star_rounded), findsNWidgets(5));
      expect(find.byIcon(Icons.star_border_rounded), findsNothing);
      expect(find.bySemanticsLabel('評価 5'), findsOneWidget);
    });
  });
}
