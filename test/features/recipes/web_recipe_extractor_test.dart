import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_service.dart';
import 'package:recipe_pocket/features/recipes/data/web_recipe_extractor.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';

void main() {
  group('extractFirstHttpUrl', () {
    test('通常の URL をそのまま返す', () {
      expect(
        extractFirstHttpUrl('  https://cookpad.com/recipe/12345  '),
        'https://cookpad.com/recipe/12345',
      );
    });

    test('共有テキスト内の URL を抽出して末尾句読点を除去する', () {
      expect(
        extractFirstHttpUrl(
          '簡単レシピ！ https://www.kurashiru.com/recipes/abc-123。試してみてね',
        ),
        'https://www.kurashiru.com/recipes/abc-123',
      );
    });

    test('無効な文字列は null を返す', () {
      expect(extractFirstHttpUrl(''), isNull);
      expect(extractFirstHttpUrl('ftp://example.com/a'), isNull);
      expect(extractFirstHttpUrl('レシピ名だけ'), isNull);
    });
  });

  group('detectRecipeSite', () {
    test('主要6サイトを正確に判定する', () {
      expect(
        detectRecipeSite(Uri.parse('https://cookpad.com/jp/recipes/123')),
        SupportedRecipeSite.cookpad,
      );
      expect(
        detectRecipeSite(
          Uri.parse('https://recipe.rakuten.co.jp/recipe/1234567890/'),
        ),
        SupportedRecipeSite.rakutenRecipe,
      );
      expect(
        detectRecipeSite(Uri.parse('https://www.kurashiru.com/recipes/xyz')),
        SupportedRecipeSite.kurashiru,
      );
      expect(
        detectRecipeSite(Uri.parse('https://delishkitchen.tv/recipes/abc')),
        SupportedRecipeSite.delishKitchen,
      );
      expect(
        detectRecipeSite(Uri.parse('https://oceans-nadia.com/user/1/recipe/2')),
        SupportedRecipeSite.nadia,
      );
      expect(
        detectRecipeSite(Uri.parse('https://www.youtube.com/watch?v=dQw4w9WgXcQ')),
        SupportedRecipeSite.youtube,
      );
      expect(
        detectRecipeSite(Uri.parse('https://youtu.be/dQw4w9WgXcQ')),
        SupportedRecipeSite.youtube,
      );
      expect(
        detectRecipeSite(Uri.parse('https://example.com/recipe')),
        SupportedRecipeSite.other,
      );
    });
  });

  group('extractYouTubeVideoId', () {
    test('watch / youtu.be / shorts / embed / live から ID を抽出する', () {
      expect(
        extractYouTubeVideoId(
          Uri.parse('https://www.youtube.com/watch?v=AbCdEf12345&t=10s'),
        ),
        'AbCdEf12345',
      );
      expect(
        extractYouTubeVideoId(Uri.parse('https://youtu.be/AbCdEf12345')),
        'AbCdEf12345',
      );
      expect(
        extractYouTubeVideoId(
          Uri.parse('https://www.youtube.com/shorts/AbCdEf12345'),
        ),
        'AbCdEf12345',
      );
      expect(
        extractYouTubeVideoId(
          Uri.parse('https://www.youtube.com/embed/AbCdEf12345'),
        ),
        'AbCdEf12345',
      );
      expect(
        extractYouTubeVideoId(
          Uri.parse('https://www.youtube.com/live/AbCdEf12345'),
        ),
        'AbCdEf12345',
      );
    });
  });

  group('parseJsonLdRecipeFromHtml', () {
    test('クックパッド形式の単一 JSON-LD Recipe をパースする', () {
      const html = '''
      <html>
        <head>
          <script type="application/ld+json">
          {
            "@context": "https://schema.org",
            "@type": "Recipe",
            "name": "鶏もも肉の照り焼き",
            "description": "甘辛ダレが絡む定番おかずです。",
            "image": ["https://img.example.com/teriyaki.jpg"],
            "recipeYield": "２人分",
            "prepTime": "PT5M",
            "cookTime": "PT15M",
            "recipeIngredient": [
              "鶏もも肉 300g",
              "醤油 大さじ2",
              "塩・こしょう 少々"
            ],
            "recipeInstructions": [
              {"@type": "HowToStep", "text": "鶏肉を食べやすい大きさに切る。"},
              {"@type": "HowToStep", "text": "フライパンで焼き、タレを絡める。"}
            ]
          }
          </script>
        </head>
      </html>
      ''';

      final result = parseJsonLdRecipeFromHtml(
        html,
        sourceUrl: 'https://cookpad.com/jp/recipes/123',
      );
      expect(result, isNotNull);
      final recipe = result!.recipe;
      expect(recipe.title, '鶏もも肉の照り焼き');
      expect(recipe.sourceType, RecipeSourceType.web);
      expect(recipe.sourceUrl, 'https://cookpad.com/jp/recipes/123');
      expect(recipe.servings, 2);
      expect(recipe.cookingTimeMinutes, 20);
      expect(recipe.ingredients.length, 3);
      expect(recipe.ingredients[0].name, '鶏もも肉');
      expect(recipe.ingredients[0].amount, '300g');
      expect(recipe.ingredients[1].name, '醤油');
      expect(recipe.ingredients[1].amount, '大さじ2');
      expect(recipe.steps.length, 2);
      expect(recipe.steps[0].instruction, '鶏肉を食べやすい大きさに切る。');
      expect(result.previewImageUrl, 'https://img.example.com/teriyaki.jpg');
      expect(result.description, '甘辛ダレが絡む定番おかずです。');
    });

    test('@graph と HowToSection を含む JSON-LD をパースする', () {
      const html = '''
      <script type="application/ld+json">
      {
        "@context": "https://schema.org",
        "@graph": [
          {"@type": "WebPage", "name": "ページ"},
          {
            "@type": ["Recipe"],
            "name": "肉じゃが",
            "totalTime": "PT1H10M",
            "recipeYield": 4,
            "image": {"@type": "ImageObject", "url": "https://img.example.com/nikujaga.jpg"},
            "recipeIngredient": ["じゃがいも：3個", "牛肉 200g"],
            "recipeInstructions": [
              {
                "@type": "HowToSection",
                "name": "下準備",
                "itemListElement": [
                  {"@type": "HowToStep", "text": "野菜を切る。"}
                ]
              },
              {
                "@type": "HowToStep",
                "text": "鍋で煮込む。"
              }
            ]
          }
        ]
      }
      </script>
      ''';

      final result = parseJsonLdRecipeFromHtml(
        html,
        sourceUrl: 'https://oceans-nadia.com/user/1/recipe/2',
      );
      expect(result, isNotNull);
      final recipe = result!.recipe;
      expect(recipe.title, '肉じゃが');
      expect(recipe.servings, 4);
      expect(recipe.cookingTimeMinutes, 70);
      expect(recipe.ingredients[0].name, 'じゃがいも');
      expect(recipe.ingredients[0].amount, '3個');
      expect(recipe.steps[0].note, '下準備');
      expect(recipe.steps[0].instruction, '野菜を切る。');
      expect(recipe.steps[1].instruction, '鍋で煮込む。');
    });

    test('材料・手順がともに空の JSON-LD は null を返す', () {
      const html = '''
      <script type="application/ld+json">
      {"@type": "Recipe", "name": "空レシピ"}
      </script>
      ''';
      expect(
        parseJsonLdRecipeFromHtml(html, sourceUrl: 'https://example.com'),
        isNull,
      );
    });
  });

  group('extractYouTubePageInfo', () {
    test('ytInitialPlayerResponse からタイトル・チャンネル・概要欄・サムネを抽出する', () {
      const html = '''
      <html>
        <head></head>
        <body>
          <script>
          var ytInitialPlayerResponse = {"videoDetails":{"title":"究極の親子丼","author":"料理チャンネル","shortDescription":"材料(2人分)\\n鶏もも肉 200g\\n卵 3個","thumbnail":{"thumbnails":[{"url":"https://i.ytimg.com/vi/abc/hqdefault.jpg"}]}}};
          </script>
        </body>
      </html>
      ''';
      final info = extractYouTubePageInfo(html, videoId: 'abc');
      expect(info.title, '究極の親子丼');
      expect(info.author, '料理チャンネル');
      expect(info.description, contains('鶏もも肉 200g'));
      expect(info.thumbnailUrl, 'https://i.ytimg.com/vi/abc/hqdefault.jpg');
      expect(info.toExtractionText(), contains('動画タイトル: 究極の親子丼'));
    });
  });

  group('extractCleanedBodyText', () {
    test('script/style/nav を除去し HTML エンティティをデコードする', () {
      const html = '''
      <html>
        <head><style>.a{color:red}</style><script>alert(1)</script></head>
        <body>
          <nav>メニュー</nav>
          <h1>トマト&amp;卵の炒め物</h1>
          <p>卵 2個<br>トマト 1個</p>
          <footer>フッター</footer>
        </body>
      </html>
      ''';
      final text = extractCleanedBodyText(html);
      expect(text, isNot(contains('alert')));
      expect(text, isNot(contains('メニュー')));
      expect(text, isNot(contains('フッター')));
      expect(text, contains('トマト&卵の炒め物'));
      expect(text, contains('卵 2個'));
    });
  });

  group('FirebaseRecipeAiService.parseExtractedWebRecipe', () {
    test('Web/YouTube JSON を RecipeSourceType.web でパースする', () {
      const rawJson = '''
      {
        "hasRecipe": true,
        "title": "ふわとろオムライス",
        "description": "簡単で美味しいオムライス",
        "visualHint": "黄金色の卵とケチャップ",
        "servings": 2,
        "cookingTimeMinutes": 15,
        "ingredients": [
          {"name": "卵", "amount": "4個"},
          {"name": "温かいご飯", "amount": "300g"}
        ],
        "steps": [
          {"instruction": "チキンライスを作る。"},
          {"instruction": "卵を半熟に焼いてのせる。", "note": "弱火でゆっくり"}
        ],
        "notes": "バターを入れるとコクが出ます"
      }
      ''';

      final extracted = FirebaseRecipeAiService.parseExtractedWebRecipe(
        rawJson,
        sourceUrl: 'https://www.youtube.com/watch?v=test123',
      );
      expect(extracted.recipe.sourceType, RecipeSourceType.web);
      expect(
        extracted.recipe.sourceUrl,
        'https://www.youtube.com/watch?v=test123',
      );
      expect(extracted.recipe.title, 'ふわとろオムライス');
      expect(extracted.recipe.ingredients.length, 2);
      expect(extracted.recipe.steps[1].note, '弱火でゆっくり');
      expect(extracted.visualHint, '黄金色の卵とケチャップ');
    });

    test('hasRecipe: false の場合は RecipeAiFailure を投げる', () {
      expect(
        () => FirebaseRecipeAiService.parseExtractedWebRecipe(
          '{"hasRecipe": false}',
          sourceUrl: 'https://www.youtube.com/watch?v=test123',
        ),
        throwsA(isA<RecipeAiFailure>()),
      );
    });
  });
}
