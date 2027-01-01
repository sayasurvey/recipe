import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe_search.dart';

void main() {
  final sampleRecipes = [
    const Recipe(
      id: 'r1',
      title: '鶏の照り焼き',
      ingredients: [
        Ingredient(id: 'i1', name: '鶏もも肉', amount: '300g'),
        Ingredient(id: 'i2', name: '醤油', amount: '大さじ2'),
        Ingredient(id: 'i3', name: 'みりん', amount: '大さじ2'),
      ],
      notes: 'お弁当にもおすすめ',
    ),
    const Recipe(
      id: 'r2',
      title: 'しょうゆラーメン',
      ingredients: [
        Ingredient(id: 'i1', name: '中華麺', amount: '1玉'),
        Ingredient(id: 'i2', name: '長ねぎ', amount: '1/2本'),
        Ingredient(id: 'i3', name: '生姜', amount: '1片'),
      ],
      tasteMemo: 'ニンニクを少し足すと風味アップ',
    ),
    const Recipe(
      id: 'r3',
      title: 'なすとトマトのパスタ',
      ingredients: [
        Ingredient(id: 'i1', name: '茄子', amount: '2本'),
        Ingredient(id: 'i2', name: 'ミニトマト', amount: '6個'),
        Ingredient(id: 'i3', name: 'オリーブオイル', amount: '大さじ1'),
      ],
    ),
    const Recipe(
      id: 'r4',
      title: '親子丼',
      ingredients: [
        Ingredient(id: 'i1', name: '鶏肉', amount: '200g'),
        Ingredient(id: 'i2', name: '玉葱', amount: '1/2個'),
        Ingredient(id: 'i3', name: '卵', amount: '2個'),
        Ingredient(id: 'i4', name: 'お酢', amount: '少々'),
      ],
    ),
    const Recipe(
      id: 'r5',
      title: 'Curry Rice',
      ingredients: [
        Ingredient(id: 'i1', name: '豚肉', amount: '200g'),
        Ingredient(id: 'i2', name: '馬鈴薯', amount: '2個'),
      ],
    ),
  ];

  group('RecipeSearch', () {
    test('醤油の表記ブレ（醤油 / しょうゆ / ショウユ / ｼｮｳﾕ / 正油）で同じ結果が返る', () {
      for (final query in ['醤油', 'しょうゆ', 'ショウユ', 'ｼｮｳﾕ', '正油', 'しょう油']) {
        final result = RecipeSearch.filter(sampleRecipes, query);
        expect(
          result.map((r) => r.id).toList(),
          ['r1', 'r2'],
          reason: 'query="$query"',
        );
      }
    });

    test('材料の漢字・ひらがな・カタカナ表記ブレを吸収する', () {
      expect(
        RecipeSearch.filter(sampleRecipes, 'たまねぎ').map((r) => r.id),
        ['r4'],
      );
      expect(
        RecipeSearch.filter(sampleRecipes, '玉子').map((r) => r.id),
        ['r4'],
      );
      expect(
        RecipeSearch.filter(sampleRecipes, 'たまご').map((r) => r.id),
        ['r4'],
      );
      expect(
        RecipeSearch.filter(sampleRecipes, 'しょうが').map((r) => r.id),
        ['r2'],
      );
      expect(
        RecipeSearch.filter(sampleRecipes, 'じゃがいも').map((r) => r.id),
        ['r5'],
      );
      expect(
        RecipeSearch.filter(sampleRecipes, 'なす').map((r) => r.id),
        ['r3'],
      );
      expect(
        RecipeSearch.filter(sampleRecipes, 'プチトマト').map((r) => r.id),
        ['r3'],
      );
      expect(
        RecipeSearch.filter(sampleRecipes, 'チキン').map((r) => r.id),
        ['r4'],
      );
    });

    test('備考・味のメモも検索対象に含まれる', () {
      expect(
        RecipeSearch.filter(sampleRecipes, 'お弁当').map((r) => r.id),
        ['r1'],
      );
      expect(
        RecipeSearch.filter(sampleRecipes, 'にんにく').map((r) => r.id),
        ['r2'],
      );
      expect(
        RecipeSearch.filter(sampleRecipes, '大蒜').map((r) => r.id),
        ['r2'],
      );
    });

    test('半角・全角スペース区切りでAND検索できる', () {
      expect(
        RecipeSearch.filter(sampleRecipes, 'しょうゆ しょうが').map((r) => r.id),
        ['r2'],
      );
      expect(
        RecipeSearch.filter(sampleRecipes, 'たまねぎ　たまご').map((r) => r.id),
        ['r4'],
      );
    });

    test('お酢検索でおすすめ・なす・パスタに誤爆しない', () {
      expect(
        RecipeSearch.filter(sampleRecipes, 'お酢').map((r) => r.id),
        ['r4'],
      );
      expect(
        RecipeSearch.filter(sampleRecipes, '酢').map((r) => r.id),
        ['r4'],
      );
    });

    test('全角英数・大文字小文字の揺れを吸収する', () {
      expect(
        RecipeSearch.filter(sampleRecipes, 'ｃｕｒｒｙ').map((r) => r.id),
        ['r5'],
      );
      expect(
        RecipeSearch.filter(sampleRecipes, 'curry rice').map((r) => r.id),
        ['r5'],
      );
    });

    test('空クエリまたは空白のみの場合は全件をそのまま返す', () {
      expect(RecipeSearch.filter(sampleRecipes, ''), sampleRecipes);
      expect(RecipeSearch.filter(sampleRecipes, '   　  '), sampleRecipes);
    });

    test('半角カタカナの半濁点・濁点を正しく合成して検索できる', () {
      expect(
        RecipeSearch.normalize('ﾊﾟｽﾀ'),
        'ぱすた',
      );
      expect(
        RecipeSearch.normalize('ｶﾞｰﾘｯｸ'),
        'がーりっく',
      );
      expect(
        RecipeSearch.filter(sampleRecipes, 'ﾊﾟｽﾀ').map((r) => r.id),
        ['r3'],
      );
      expect(
        RecipeSearch.filter(sampleRecipes, 'ｼｮｳｶﾞ').map((r) => r.id),
        ['r2'],
      );
    });

    test('連続空白・タブ・改行を含むクエリでAND検索できる', () {
      expect(
        RecipeSearch.filter(sampleRecipes, '  しょうゆ\t\n  しょうが  ').map((r) => r.id),
        ['r2'],
      );
    });

    test('複合語が短い語より優先置換される（長ねぎ・ごま油）', () {
      expect(RecipeSearch.normalize('長ねぎ'), 'ながねぎ');
      expect(RecipeSearch.normalize('ごま油'), 'ごまあぶら');
      expect(RecipeSearch.normalize('胡麻油'), 'ごまあぶら');
      expect(RecipeSearch.normalize('胡麻'), 'ごま');
      expect(
        RecipeSearch.filter(sampleRecipes, '白葱').map((r) => r.id),
        ['r2'],
      );
    });

    test('長文クエリは maxQueryLength で切り詰められて安全に処理される', () {
      final longQuery = 'しょうゆ${' ' * (RecipeSearch.maxQueryLength * 2)}';
      expect(
        RecipeSearch.filter(sampleRecipes, longQuery).map((r) => r.id),
        ['r1', 'r2'],
      );
      final paddedQuery = '${'a' * RecipeSearch.maxQueryLength}しょうゆ';
      expect(RecipeSearch.tokenizeQuery(paddedQuery), ['a' * RecipeSearch.maxQueryLength]);
    });

    test('RecipeSearchIndex でも通常フィルタと同じ結果が返る', () {
      final index = RecipeSearchIndex.fromRecipes(sampleRecipes);
      expect(index.filter('').length, sampleRecipes.length);
      expect(index.filter('しょうゆ しょうが').map((r) => r.id), ['r2']);
      expect(index.filter('ﾊﾟｽﾀ ﾌﾟﾁﾄﾏﾄ').map((r) => r.id), ['r3']);
      expect(index.filter('存在しない'), isEmpty);
    });

    test('正規表現メタ文字や絵文字を含むクエリで例外が発生しない', () {
      const specialQuery = r'.*+?()[]\^$ 🍳🔥';
      expect(() => RecipeSearch.filter(sampleRecipes, specialQuery), returnsNormally);
      expect(RecipeSearch.filter(sampleRecipes, specialQuery), isEmpty);
    });

    test('サロゲートペア境界で切り詰めても孤立サロゲートが発生しない', () {
      final queryWithEmojiAtBoundary = '${'a' * (RecipeSearch.maxQueryLength - 1)}🍳';
      final tokens = RecipeSearch.tokenizeQuery(queryWithEmojiAtBoundary);
      expect(tokens, ['a' * (RecipeSearch.maxQueryLength - 1)]);
      final exactBoundary = 'a' * RecipeSearch.maxQueryLength;
      expect(RecipeSearch.tokenizeQuery(exactBoundary), [exactBoundary]);
    });

    test('ひらがな登録データを漢字クエリで逆方向検索できる', () {
      expect(
        RecipeSearch.filter(sampleRecipes, '茄子').map((r) => r.id),
        ['r3'],
      );
      expect(
        RecipeSearch.filter(sampleRecipes, '醤油').map((r) => r.id),
        ['r1', 'r2'],
      );
    });

    test('「湿地」が「しめじ」に誤一致しない', () {
      const shimejiRecipes = [
        Recipe(
          id: 's1',
          title: 'しめじのソテー',
          ingredients: [Ingredient(id: 'i1', name: 'しめじ')],
        ),
      ];
      expect(RecipeSearch.filter(shimejiRecipes, '湿地'), isEmpty);
      expect(
        RecipeSearch.filter(shimejiRecipes, 'しめじ').map((r) => r.id),
        ['s1'],
      );
    });
  });
}
