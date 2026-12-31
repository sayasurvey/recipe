import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_service.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';

void main() {
  group('FirebaseRecipeAiService.parseExtractedBookRecipes', () {
    test('1ページに複数レシピが掲載されたJSONをすべて正しくパースする', () {
      const sampleJson = '''
      {
        "recipes": [
          {
            "title": "ココアマフィン",
            "description": "ほろ苦いココア生地にチョコチップ、ココアクランブルのサクサク食感をアクセントに。",
            "visualHint": "茶色いココアマフィン、表面にチョコチップとクランブル",
            "servings": 6,
            "cookingTimeMinutes": 30,
            "sourceBookPage": "44",
            "ingredients": [
              {"name": "サラダ油", "amount": "65g"},
              {"name": "【A】薄力粉", "amount": "160g"},
              {"name": "【A】ココアパウダー", "amount": "20g"},
              {"name": "【ココアクランブル】バター（食塩不使用）", "amount": "30g"}
            ],
            "steps": [
              {"instruction": "オーブンを180℃に予熱する。", "note": "下準備"},
              {"instruction": "ボウルにサラダ油、卵を入れ、よく混ぜる。", "note": null}
            ],
            "notes": "直径7cmのマフィン型6個分"
          },
          {
            "title": "コーングリッツ＆パセリマフィン",
            "description": "粒コーン、コーングリッツ、パセリを混ぜ込んだ食事系マフィン。",
            "visualHint": "淡い黄色のマフィンにパセリとコーンが混ざっている",
            "servings": 6,
            "cookingTimeMinutes": 25,
            "sourceBookPage": "44",
            "ingredients": [
              {"name": "サラダ油", "amount": "110g"},
              {"name": "粒コーン缶（正味）", "amount": "150g"}
            ],
            "steps": [
              {"instruction": "型にグラシンカップを敷く。", "note": "下準備"},
              {"instruction": "180℃に予熱したオーブンで25分焼く。", "note": null}
            ],
            "notes": "直径7cmのマフィン型6個分"
          }
        ]
      }
      ''';

      final result = FirebaseRecipeAiService.parseExtractedBookRecipes(
        sampleJson,
        bookTitleHint: '毎日のマフィン',
      );

      expect(result, hasLength(2));

      final first = result[0];
      expect(first.recipe.title, 'ココアマフィン');
      expect(first.recipe.sourceType, RecipeSourceType.book);
      expect(first.recipe.sourceBookTitle, '毎日のマフィン');
      expect(first.recipe.sourceBookPage, '44');
      expect(first.recipe.servings, 6);
      expect(first.recipe.cookingTimeMinutes, 30);
      expect(first.recipe.ingredients.length, 4);
      expect(first.recipe.ingredients[1].name, '【A】薄力粉');
      expect(first.recipe.steps[0].note, '下準備');
      expect(first.recipe.steps[0].order, 1);
      expect(first.recipe.steps[1].order, 2);
      expect(first.visualHint, contains('ココアマフィン'));

      final second = result[1];
      expect(second.recipe.title, 'コーングリッツ＆パセリマフィン');
      expect(second.recipe.cookingTimeMinutes, 25);
      expect(second.description, contains('食事系マフィン'));
    });

    test('Markdownコードフェンス付きJSONもパースでき、ページ番号ヒントが優先される', () {
      const wrappedJson = '''
      ```json
      {
        "recipes": [
          {
            "title": "プレーンマフィン",
            "sourceBookPage": "12",
            "ingredients": [{"name": "薄力粉", "amount": "150g"}],
            "steps": [{"instruction": "混ぜて焼く。"}]
          }
        ]
      }
      ```
      ''';

      final result = FirebaseRecipeAiService.parseExtractedBookRecipes(
        wrappedJson,
        bookPageHint: '15',
      );

      expect(result, hasLength(1));
      expect(result.first.recipe.sourceBookPage, '15');
      expect(result.first.recipe.servings, 2);
    });

    test('recipesが空または不正JSONの場合は RecipeAiFailure を投げる', () {
      expect(
        () => FirebaseRecipeAiService.parseExtractedBookRecipes('{"recipes": []}'),
        throwsA(isA<RecipeAiFailure>()),
      );
      expect(
        () => FirebaseRecipeAiService.parseExtractedBookRecipes('not json'),
        throwsA(isA<RecipeAiFailure>()),
      );
    });
  });

  group('FirebaseRecipeAiService.buildThumbnailPrompt', () {
    test('料理名・材料・参照画像指示・スタイル・追加指示をプロンプトに含める', () {
      const recipe = Recipe(
        id: 'r1',
        title: 'ココアマフィン',
        ingredients: [
          Ingredient(id: 'ing_1', name: '薄力粉', amount: '160g'),
          Ingredient(id: 'ing_2', name: 'ココアパウダー', amount: '20g'),
        ],
      );

      final prompt = FirebaseRecipeAiService.buildThumbnailPrompt(
        recipe: recipe,
        hasReferencePhoto: true,
        description: 'ほろ苦いココア生地',
        visualHint: 'チョコチップがのった茶色いマフィン',
        style: RecipeImageStyle.cafe,
        customPrompt: '白いお皿にのせる',
      );

      expect(prompt, contains('ココアマフィン'));
      expect(prompt, contains('薄力粉, ココアパウダー'));
      expect(prompt, contains('ほろ苦いココア生地'));
      expect(prompt, contains('チョコチップがのった茶色いマフィン'));
      expect(prompt, contains('Do NOT include any book page'));
      expect(prompt, contains(RecipeImageStyle.cafe.promptInstruction));
      expect(prompt, contains('白いお皿にのせる'));
    });
  });
}
