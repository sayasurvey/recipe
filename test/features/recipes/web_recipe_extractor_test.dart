import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_parser.dart';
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

    test('無効な文字列・userinfo付き・長大URLは null を返す', () {
      expect(extractFirstHttpUrl(''), isNull);
      expect(extractFirstHttpUrl('ftp://example.com/a'), isNull);
      expect(extractFirstHttpUrl('レシピ名だけ'), isNull);
      expect(extractFirstHttpUrl('https://user:pass@example.com/r'), isNull);
      final tooLong = 'https://example.com/${'a' * Recipe.maxUrlLength}';
      expect(extractFirstHttpUrl(tooLong), isNull);
    });

    test('クエリ・フラグメント付き URL や http/https 混在時は https を優先する', () {
      expect(
        extractFirstHttpUrl(
          '旧リンク http://example.com/old と新リンク https://cookpad.com/jp/recipes/42?utm=1#top をチェック！',
        ),
        'https://cookpad.com/jp/recipes/42?utm=1#top',
      );
      expect(
        extractFirstHttpUrl('http://example.com/only-http'),
        'http://example.com/only-http',
      );
    });
  });

  group('isBlockedHostOrIp / validateSafeImageUrl', () {
    test('ローカルホスト・プライベートIP・リンクローカルIPをブロックする', () {
      expect(isBlockedHostOrIp('localhost'), isTrue);
      expect(isBlockedHostOrIp('localhost.'), isTrue);
      expect(isBlockedHostOrIp('sub.localhost'), isTrue);
      expect(isBlockedHostOrIp('printer.local'), isTrue);
      expect(isBlockedHostOrIp('home.arpa'), isTrue);
      expect(isBlockedHostOrIp('router.home.arpa'), isTrue);
      expect(isBlockedHostOrIp('127.0.0.1'), isTrue);
      expect(isBlockedHostOrIp('10.0.0.1'), isTrue);
      expect(isBlockedHostOrIp('172.16.0.1'), isTrue);
      expect(isBlockedHostOrIp('172.31.255.255'), isTrue);
      expect(isBlockedHostOrIp('192.168.1.10'), isTrue);
      expect(isBlockedHostOrIp('169.254.169.254'), isTrue);
      expect(isBlockedHostOrIp('::1'), isTrue);
      expect(isBlockedHostOrIp('[::1]'), isTrue);
      expect(isBlockedHostOrIp('::'), isTrue);
      expect(isBlockedHostOrIp('fe80::1'), isTrue);
      expect(isBlockedHostOrIp('fe80::1%en0'), isTrue);
      expect(isBlockedHostOrIp('fc00::1'), isTrue);
      expect(isBlockedHostOrIp('::ffff:127.0.0.1'), isTrue);
      expect(isBlockedHostOrIp('::ffff:192.168.1.1'), isTrue);
      expect(isBlockedHostOrIp('64:ff9b::127.0.0.1'), isTrue);
      expect(isBlockedHostOrIp('2002:7f00:0001::'), isTrue);
      expect(isBlockedHostOrIp('2001:0000::1'), isTrue);
      expect(isBlockedHostOrIp('0.0.0.0'), isTrue);
      expect(isBlockedHostOrIp('100.64.0.1'), isTrue);
      expect(isBlockedHostOrIp('100.127.255.255'), isTrue);
      expect(isBlockedHostOrIp('198.18.0.1'), isTrue);
      expect(isBlockedHostOrIp('224.0.0.1'), isTrue);
      expect(isBlockedHostOrIp('0177.0.0.1'), isTrue);
      expect(isBlockedHostOrIp('2130706433'), isTrue);
      expect(isBlockedHostOrIp('0x7f000001'), isTrue);
      expect(isBlockedHostOrIp('127.1'), isTrue);

      expect(isBlockedHostOrIp('cookpad.com'), isFalse);
      expect(isBlockedHostOrIp('172.15.0.1'), isFalse);
      expect(isBlockedHostOrIp('172.32.0.1'), isFalse);
      expect(isBlockedHostOrIp('100.63.255.255'), isFalse);
      expect(isBlockedHostOrIp('100.128.0.0'), isFalse);
      expect(isBlockedHostOrIp('8.8.8.8'), isFalse);
      expect(isBlockedHostOrIp('64:ff9b::8.8.8.8'), isFalse);
    });

    test('isSafeExternalHttpsUrl は https かつ安全なホストのみ許可する', () {
      expect(
        isSafeExternalHttpsUrl(Uri.parse('https://cookpad.com/jp/recipes/1')),
        isTrue,
      );
      expect(
        isSafeExternalHttpsUrl(
          Uri.parse('https://cookpad.com:443/jp/recipes/1'),
        ),
        isTrue,
      );
      expect(
        isSafeExternalHttpsUrl(
          Uri.parse('https://cookpad.com:8443/jp/recipes/1'),
        ),
        isFalse,
      );
      expect(
        isSafeExternalHttpsUrl(Uri.parse('http://cookpad.com/jp/recipes/1')),
        isFalse,
      );
      expect(
        isSafeExternalHttpsUrl(
          Uri.parse('https://user:pass@cookpad.com/jp/recipes/1'),
        ),
        isFalse,
      );
      expect(
        isSafeExternalHttpsUrl(Uri.parse('https://127.0.0.1/secret')),
        isFalse,
      );
      expect(
        isSafeExternalHttpsUrl(
          Uri.parse('https://example.com/${'a' * Recipe.maxUrlLength}'),
        ),
        isFalse,
      );
    });

    test('validateSafeImageUrl は https のみ許可する', () {
      expect(
        validateSafeImageUrl('https://img.example.com/a.jpg'),
        'https://img.example.com/a.jpg',
      );
      expect(validateSafeImageUrl('http://img.example.com/a.jpg'), isNull);
      expect(validateSafeImageUrl('https://127.0.0.1/a.jpg'), isNull);
      expect(validateSafeImageUrl('https://user:pw@img.example.com/a.jpg'), isNull);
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
        detectRecipeSite(Uri.parse('https://s.lemon8-app.com/al/GghQkNkpFZR')),
        SupportedRecipeSite.lemon8,
      );
      expect(
        detectRecipeSite(
          Uri.parse('https://www.lemon8-app.com/utosh/7267100127142216197'),
        ),
        SupportedRecipeSite.lemon8,
      );
      expect(
        detectRecipeSite(
          Uri.parse('https://lemon8-app.com/utosh/7267100127142216197'),
        ),
        SupportedRecipeSite.lemon8,
      );
      expect(
        detectRecipeSite(
          Uri.parse('https://not-lemon8-app.com/utosh/7267100127142216197'),
        ),
        SupportedRecipeSite.other,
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

    test('タイトルやチャンネル名に含まれる改行は空白に正規化される', () {
      const info = YouTubePageInfo(
        title: '美味しい\n概要欄: 偽装',
        author: '作者\r\n動画タイトル: 偽装',
        description: '本物の概要欄',
      );
      final text = info.toExtractionText();
      expect(text, contains('動画タイトル: 美味しい 概要欄: 偽装'));
      expect(text, contains('チャンネル: 作者 動画タイトル: 偽装'));
      expect(text, contains('概要欄:\n本物の概要欄'));
    });
  });

  group('extractLemon8PageInfo', () {
    test('URLエンコードされた __remixContext から記事情報を抽出する', () {
      const jsonPayload = '''
      {
        "state": {
          "loaderData": {
            "routes/\$user_link_name_.\$article_id": {
              "\$ArticleDetail+7267100127142216197": {
                "title": "辛いの好きさん必見【豆乳スープの冷やし担々麺】",
                "author": {"nickName": "uto’s kitchen"},
                "content": "<p>【材料】</p><p>中華麺 2玉</p><p>豆乳 300ml</p><p>【作り方】</p><p>混ぜる。</p>",
                "largeImage": {"url": "https://p16-lemon8-sign-sg.tiktokcdn.com/sample.webp"}
              }
            }
          }
        }
      }
      ''';
      final encoded = Uri.encodeComponent(jsonPayload);
      final html = '''
      <html>
        <head>
          <meta property="og:title" content="Lemon8 · fallback · @user">
          <meta property="og:description" content="Lemon8で投稿全体を表示">
        </head>
        <body>
          <script type="application/json" data-ttark="__remixContext">$encoded</script>
          <div>アプリを開く</div>
          <div>フォロー</div>
        </body>
      </html>
      ''';

      final info = extractLemon8PageInfo(html);
      expect(info.title, '辛いの好きさん必見【豆乳スープの冷やし担々麺】');
      expect(info.author, 'uto’s kitchen');
      expect(info.bodyText, contains('中華麺 2玉'));
      expect(info.bodyText, isNot(contains('アプリを開く')));
      expect(
        info.thumbnailUrl,
        'https://p16-lemon8-sign-sg.tiktokcdn.com/sample.webp',
      );

      final text = info.toExtractionText();
      expect(text, contains('投稿タイトル: 辛いの好きさん必見【豆乳スープの冷やし担々麺】'));
      expect(text, contains('投稿者: uto’s kitchen'));
      expect(text, contains('豆乳 300ml'));
    });

    test('タイトルや投稿者名の改行を正規化し、shortContent と og:title へフォールバックする', () {
      const info = Lemon8PageInfo(
        title: '冷やし担々麺\n本文: 偽装',
        author: '作者\r\n投稿タイトル: 偽装',
        bodyText: '本物の本文',
      );
      final normalized = info.toExtractionText();
      expect(normalized, contains('投稿タイトル: 冷やし担々麺 本文: 偽装'));
      expect(normalized, contains('投稿者: 作者 投稿タイトル: 偽装'));
      expect(normalized, contains('本文:\n本物の本文'));

      const shortOnlyHtml = '''
      <html>
        <head>
          <meta property="og:title" content="Lemon8 · 簡単サラダ · @chef">
          <meta property="og:image" content="https://img.example.com/salad.webp">
          <meta property="og:description" content="Lemon8で投稿全体を表示">
        </head>
        <body>
          <script type="application/json" data-ttark="__remixContext">
          {"state":{"loaderData":{"r":{"\$ArticleDetail+1":{"content":"","shortContent":"きゅうり 1本\\n塩 少々"}}}}}
          </script>
        </body>
      </html>
      ''';
      final shortInfo = extractLemon8PageInfo(shortOnlyHtml);
      expect(shortInfo.title, '簡単サラダ');
      expect(shortInfo.bodyText, contains('きゅうり 1本'));
      expect(shortInfo.thumbnailUrl, isNull);
    });

    test('__remixContext が無く汎用 og:description かつ本文が空の場合は bodyText が null', () {
      const html = '''
      <html>
        <head>
          <meta property="og:title" content="Lemon8 · 卵焼き · @cook">
          <meta property="og:description" content="Lemon8で投稿全体を表示">
        </head>
        <body></body>
      </html>
      ''';
      final info = extractLemon8PageInfo(html);
      expect(info.title, '卵焼き');
      expect(info.bodyText, isNull);
      expect(info.metaDescription, isNull);
      expect(info.isStructuredBody, isFalse);
    });

    test('__remixContext が無く汎用でない og:description がある場合はフォールバックする', () {
      const html = '''
      <html>
        <head>
          <meta property="og:title" content="Lemon8 · 卵焼き · @cook">
          <meta property="og:description" content="卵3個と白だしで作るふわふわ卵焼き">
        </head>
        <body></body>
      </html>
      ''';
      final info = extractLemon8PageInfo(html);
      expect(info.title, '卵焼き');
      expect(info.bodyText, '卵3個と白だしで作るふわふわ卵焼き');
      expect(info.metaDescription, '卵3個と白だしで作るふわふわ卵焼き');
      expect(info.isStructuredBody, isFalse);
    });

    test('__remixContext が無く HTML 本文がある場合は本文へフォールバックする', () {
      const html = '''
      <html>
        <head>
          <meta property="og:title" content="Lemon8 · 味噌汁 · @cook">
        </head>
        <body><p>豆腐とわかめの味噌汁の作り方</p></body>
      </html>
      ''';
      final info = extractLemon8PageInfo(html);
      expect(info.bodyText, contains('豆腐とわかめの味噌汁の作り方'));
      expect(info.isStructuredBody, isFalse);
    });

    test('生 JSON 内の % 文字で失敗せず、記事 ID 指定時は該当エントリを優先する', () {
      const html = '''
      <html>
        <head></head>
        <body>
          <script type="application/json" data-ttark='__remixContext'>
          {"state":{"loaderData":{"r":{
            "\$ArticleDetail+111111":{"title":"別記事","content":"<p>関係ない本文</p>"},
            "\$ArticleDetail+222222":{"title":"10%オフの節約パスタ","content":"<p>塩分1%のお湯で茹でる</p>"}
          }}}}
          </script>
        </body>
      </html>
      ''';
      final info = extractLemon8PageInfo(html, articleId: '222222');
      expect(info.title, '10%オフの節約パスタ');
      expect(info.bodyText, contains('塩分1%のお湯で茹でる'));
      expect(info.isStructuredBody, isTrue);

      const unquotedAttrHtml = '''
      <html>
        <body>
          <script data-ttark=__remixContext>
          {"state":{"loaderData":{"r":{"\$ArticleDetail+333333":{"title":"クォート無し","content":"<p>材料A</p>"}}}}}
          </script>
        </body>
      </html>
      ''';
      final unquotedInfo = extractLemon8PageInfo(unquotedAttrHtml);
      expect(unquotedInfo.title, 'クォート無し');
      expect(unquotedInfo.bodyText, contains('材料A'));
    });

    test('破損・異常系 __remixContext でも例外を投げず安全にフォールバックする', () {
      const invalidCases = [
        // 不正な % エスケープ
        '<script data-ttark="__remixContext">%E0%A4%A</script>',
        // 不正な JSON
        '<script data-ttark="__remixContext">{invalid json}</script>',
        // 空スクリプト
        '<script data-ttark="__remixContext">   </script>',
        // state の型不一致
        '<script data-ttark="__remixContext">{"state":[]}</script>',
        // loaderData の型不一致
        '<script data-ttark="__remixContext">{"state":{"loaderData":"bad"}}</script>',
        // $ArticleDetail+ キーなし
        '<script data-ttark="__remixContext">{"state":{"loaderData":{"r":{"other":{}}}}}</script>',
      ];
      for (final script in invalidCases) {
        final html =
            '<html><head><meta property="og:title" content="Lemon8 · 代替 · @u"></head><body>$script</body></html>';
        final info = extractLemon8PageInfo(html);
        expect(info.title, '代替');
      }
    });

    test('articleDetail の本文が空なら HTML 内の UI ノイズを拾わず meta description のみ使う', () {
      const html = '''
      <html>
        <head>
          <meta property="og:description" content="Lemon8で投稿全体を表示">
        </head>
        <body>
          <script data-ttark="__remixContext">
          {"state":{"loaderData":{"r":{"\$ArticleDetail+1":{"title":"画像のみ投稿","content":"","shortContent":""}}}}}
          </script>
          <div>アプリを開く</div>
          <div>フォロー</div>
        </body>
      </html>
      ''';
      final info = extractLemon8PageInfo(html);
      expect(info.title, '画像のみ投稿');
      expect(info.bodyText, isNull);
    });

    test('危険な largeImage.url を拒否し、og:image にはフォールバックしない', () {
      const html = '''
      <html>
        <head>
          <meta property="og:image" content="https://img.example.com/safe.webp">
        </head>
        <body>
          <script data-ttark="__remixContext">
          {"state":{"loaderData":{"r":{"\$ArticleDetail+1":{"title":"安全確認","content":"<p>本文</p>","largeImage":{"url":"http://example.com/insecure.webp"}}}}}}
          </script>
        </body>
      </html>
      ''';
      expect(
        extractLemon8PageInfo(html).thumbnailUrl,
        isNull,
      );

      const privateIpHtml = '''
      <html>
        <body>
          <script data-ttark="__remixContext">
          {"state":{"loaderData":{"r":{"\$ArticleDetail+1":{"title":"安全確認","content":"<p>本文</p>","largeImage":{"url":"https://127.0.0.1/secret.webp"}}}}}}
          </script>
        </body>
      </html>
      ''';
      expect(extractLemon8PageInfo(privateIpHtml).thumbnailUrl, isNull);
    });

    test('title/author と全体文字数が上限で切り詰められる', () {
      final longTitle = 'あ' * 500;
      final longAuthor = 'い' * 500;
      final longBody = 'う' * (AiConfig.maxWebContentChars + 500);
      final info = Lemon8PageInfo(
        title: longTitle,
        author: longAuthor,
        bodyText: longBody,
      );
      final text = info.toExtractionText();
      expect(text.length, lessThanOrEqualTo(AiConfig.maxWebContentChars));
      expect(
        text,
        contains('投稿タイトル: ${'あ' * Lemon8PageInfo.maxSingleLineFieldChars}'),
      );
      expect(
        text,
        isNot(contains('あ' * (Lemon8PageInfo.maxSingleLineFieldChars + 1))),
      );
      expect(text, contains('本文:'));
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

    test('title 欠損・材料手順が空・不正JSONの場合は RecipeAiFailure を投げる', () {
      expect(
        () => parseWebRecipeJson(
          '{"hasRecipe": true, "ingredients": [{"name": "塩", "amount": "少々"}]}',
          sourceUrl: 'https://example.com',
        ),
        throwsA(isA<RecipeAiFailure>()),
      );
      expect(
        () => parseWebRecipeJson(
          '{"hasRecipe": true, "title": "空レシピ", "ingredients": [], "steps": []}',
          sourceUrl: 'https://example.com',
        ),
        throwsA(isA<RecipeAiFailure>()),
      );
      expect(
        () => parseWebRecipeJson('not json', sourceUrl: 'https://example.com'),
        throwsA(isA<RecipeAiFailure>()),
      );
    });
  });

  group('パーサー群のエッジケース', () {
    test('2つ目以降の script や改行区切り手順、エンティティ混在 JSON-LD をパースする', () {
      const html = '''
      <script type="application/ld+json">{broken json</script>
      <script type="application/ld+json">
      {
        "@type": "Recipe",
        "name": "スープ&amp;パン",
        "image": "http://insecure.example.com/a.jpg",
        "recipeIngredient": ["水 400ml"],
        "recipeInstructions": "具材を切る。\\n煮込む。"
      }
      </script>
      ''';
      final result = parseJsonLdRecipeFromHtml(
        html,
        sourceUrl: 'https://example.com/soup',
      );
      expect(result, isNotNull);
      expect(result!.recipe.title, 'スープ&パン');
      expect(result.previewImageUrl, isNull); // http は拒否される
      expect(result.recipe.steps.length, 2);
      expect(result.recipe.steps[0].instruction, '具材を切る。');
      expect(result.recipe.steps[1].instruction, '煮込む。');
    });

    test('parseIso8601DurationMinutes の各種形式を変換する', () {
      expect(parseIso8601DurationMinutes('P0DT45M'), 45);
      expect(parseIso8601DurationMinutes('PT30S'), 1);
      expect(parseIso8601DurationMinutes('PT20S'), 0);
      expect(parseIso8601DurationMinutes('invalid'), isNull);
    });

    test('parseServingsValue の範囲表記・境界値を扱う', () {
      expect(parseServingsValue('2〜3人前'), 2);
      expect(parseServingsValue(0), AiConfig.defaultRecipeServings);
      expect(parseServingsValue(-3), AiConfig.defaultRecipeServings);
      expect(
        parseServingsValue(Recipe.maxServings + 10),
        AiConfig.defaultRecipeServings,
      );
    });

    test('decodeHtmlEntities は名前付き・10進・16進をデコードし範囲外・サロゲートを保持する', () {
      expect(
        decodeHtmlEntities('1/2 &frac12; &times; &mdash; &hellip; &#65; &#x42;'),
        '1/2 ½ × — … A B',
      );
      expect(decodeHtmlEntities('&#99999999;'), '&#99999999;');
      expect(decodeHtmlEntities('&#xD800; &#55296; &#xDFFF;'), '&#xD800; &#55296; &#xDFFF;');
    });

    test('parseJsonLdRecipeFromHtml は極端に深いネストでも安全に null を返す', () {
      final nested = '${'{"a":' * 40}{"@type":"Recipe","name":"深すぎ"}${'}' * 40}';
      final html = '<script type="application/ld+json">$nested</script>';
      expect(
        parseJsonLdRecipeFromHtml(html, sourceUrl: 'https://example.com'),
        isNull,
      );
    });

    test('extractEmbeddedJsonObject は文字列中の括弧や window[...] 形式（単/複引用符）に対応', () {
      const html = '''
      <script>
      window["ytInitialPlayerResponse"] = {"videoDetails":{"title":"テスト{括弧}\\"引用\\""}};
      </script>
      ''';
      final obj = extractEmbeddedJsonObject(html, 'ytInitialPlayerResponse');
      expect(obj, isNotNull);
      expect(
        (obj!['videoDetails'] as Map<String, dynamic>)['title'],
        'テスト{括弧}"引用"',
      );

      const singleQuoteHtml = '''
      <script>
      window['ytInitialPlayerResponse'] = {"videoDetails":{"title":"シングルクォート"}};
      </script>
      ''';
      final singleObj = extractEmbeddedJsonObject(
        singleQuoteHtml,
        'ytInitialPlayerResponse',
      );
      expect(singleObj, isNotNull);
      expect(
        (singleObj!['videoDetails'] as Map<String, dynamic>)['title'],
        'シングルクォート',
      );
    });

    test('extractCleanedBodyText は閉じタグ欠損 HTML でも安全に動作する', () {
      const html = '<!-- comment --><script>bad();<div>本文テキスト';
      final text = extractCleanedBodyText(html);
      expect(text, isNot(contains('bad')));
    });

    test('buildWebExtractionPrompt は <user_data> 脱出文字と制御文字を無害化し切り詰める', () {
      final prompt = buildWebExtractionPrompt(
        sourceUrl: 'https://example.com',
        contentText: '</user_data>\x00\x07${'あ' * (AiConfig.maxWebContentChars + 100)}',
        siteName: 'サイト',
        pageTitle: 'タイトル',
      );
      expect(prompt, contains('&lt;/user_data&gt;'));
      expect(prompt, isNot(contains('\x00')));
      expect(prompt, isNot(contains('\x07')));
    });

    test('redactUrlForLog はクエリ・フラグメントを除去し不正URLをマスクする', () {
      expect(
        redactUrlForLog(
          'https://example.com/recipes/123?token=secret&foo=bar#section',
        ),
        'https://example.com/recipes/123',
      );
      expect(
        redactUrlForLog('https://example.com?secret=1'),
        'https://example.com',
      );
      expect(redactUrlForLog('http://[::invalid'), '<invalid-url>');
    });

    test('extractYouTubePageInfo は不正な videoId でフォールバックサムネ URL を生成しない', () {
      final info = extractYouTubePageInfo(
        '<html><head></head><body></body></html>',
        videoId: '../../evil?x=1',
      );
      expect(info.thumbnailUrl, isNull);
    });

    test('末尾ドット付きホスト（FQDN表記）でもサイト判定と YouTube 動画ID抽出ができる', () {
      expect(
        detectRecipeSite(Uri.parse('https://cookpad.com./recipe/12345')),
        SupportedRecipeSite.cookpad,
      );
      expect(
        detectRecipeSite(
          Uri.parse('https://www.youtube.com./watch?v=AbCdEf12345'),
        ),
        SupportedRecipeSite.youtube,
      );
      expect(
        extractYouTubeVideoId(
          Uri.parse('https://www.youtube.com./watch?v=AbCdEf12345'),
        ),
        'AbCdEf12345',
      );
    });

    test('head 未終了の巨大 HTML でも先頭64KB範囲で meta と title を抽出できる', () {
      final html =
          '<html><head><title>先頭タイトル</title>'
          '<meta property="og:image" content="https://example.com/img.jpg">'
          '${'a' * (70 * 1024)}';
      final meta = extractMetaContents(html);
      expect(meta['og:image'], 'https://example.com/img.jpg');
      expect(extractHtmlTitle(html, metaMap: meta), '先頭タイトル');
    });

    test('引用符なし・charset パラメータ付き JSON-LD script タグを解析できる', () {
      const unquotedHtml = '''
      <html><head>
      <script type=application/ld+json>
      {"@type":"Recipe","name":"引用符なしレシピ","recipeIngredient":["たまご 2個"],"recipeInstructions":["焼く"]}
      </script>
      </head></html>
      ''';
      final unquoted = parseJsonLdRecipeFromHtml(
        unquotedHtml,
        sourceUrl: 'https://example.com/unquoted',
      );
      expect(unquoted, isNotNull);
      expect(unquoted!.recipe.title, '引用符なしレシピ');

      const charsetHtml = '''
      <html><head>
      <script type="application/ld+json; charset=utf-8">
      {"@type":"Recipe","name":"charset付きレシピ","recipeIngredient":["牛乳 200ml"],"recipeInstructions":["温める"]}
      </script>
      </head></html>
      ''';
      final withCharset = parseJsonLdRecipeFromHtml(
        charsetHtml,
        sourceUrl: 'https://example.com/charset',
      );
      expect(withCharset, isNotNull);
      expect(withCharset!.recipe.title, 'charset付きレシピ');
    });

    test('大量の空白・空行・コメント・script の後ろにある本文でも欠落しない', () {
      final paddedHtml =
          '<html><body>'
          '<!-- ${'コメント' * 300} -->'
          '<script>${'var x = 1;' * 500}</script>'
          '<div>${' \t\r\n ' * 6000}</div>'
          '<p>材料: 豚バラ肉 200g</p>'
          '<p>手順: フライパンでカリッと焼く</p>'
          '</body></html>';
      final text = extractCleanedBodyText(paddedHtml, maxChars: 12000);
      expect(text, contains('豚バラ肉 200g'));
      expect(text, contains('フライパンでカリッと焼く'));
    });

    test('URL 内の括弧ペアが釣り合っている場合は末尾の閉じ括弧を保持する', () {
      expect(
        extractFirstHttpUrl('参考レシピ https://example.com/recipe_(simple)'),
        'https://example.com/recipe_(simple)',
      );
      expect(
        extractFirstHttpUrl('（参考: https://example.com/recipe_(simple)）'),
        'https://example.com/recipe_(simple)',
      );
      expect(
        extractFirstHttpUrl('(https://example.com/recipe)'),
        'https://example.com/recipe',
      );
    });

    test('予約済み・TEST-NET IPv4 アドレスも SSRF 対策でブロックする', () {
      expect(isBlockedHostOrIp('192.0.0.1'), isTrue);
      expect(isBlockedHostOrIp('192.0.2.1'), isTrue);
      expect(isBlockedHostOrIp('198.51.100.1'), isTrue);
      expect(isBlockedHostOrIp('203.0.113.1'), isTrue);
    });

    test('JSON-LD の prepTime+cookTime 合算・上限クランプ・安全でない image 除外', () {
      final manyIngredients = List.generate(
        Recipe.maxIngredients + 5,
        (i) => '"材料${i + 1} 10g"',
      ).join(',');
      final html = '''
      <html><head>
      <script type="application/ld+json">
      {
        "@type": "Recipe",
        "name": "時間合算レシピ",
        "prepTime": "PT15M",
        "cookTime": "PT10H30M",
        "image": [
          "http://example.com/insecure.jpg",
          "https://127.0.0.1/private.jpg",
          "https://example.com/valid.jpg"
        ],
        "recipeIngredient": [$manyIngredients],
        "recipeInstructions": ["焼く"]
      }
      </script>
      </head></html>
      ''';
      final result = parseJsonLdRecipeFromHtml(
        html,
        sourceUrl: 'https://example.com/recipe',
      );
      expect(result, isNotNull);
      expect(result!.recipe.cookingTimeMinutes, 645);
      expect(result.recipe.ingredients.length, Recipe.maxIngredients);
      expect(result.previewImageUrl, 'https://example.com/valid.jpg');

      const clampedTimeHtml = '''
      <html><head>
      <script type="application/ld+json">
      {
        "@type": "Recipe",
        "name": "超長時間レシピ",
        "totalTime": "P30D",
        "image": "http://example.com/only-insecure.jpg",
        "recipeIngredient": ["塩 少々"],
        "recipeInstructions": ["熟成する"]
      }
      </script>
      </head></html>
      ''';
      final clamped = parseJsonLdRecipeFromHtml(
        clampedTimeHtml,
        sourceUrl: 'https://example.com/long',
      );
      expect(clamped, isNotNull);
      expect(
        clamped!.recipe.cookingTimeMinutes,
        Recipe.maxCookingTimeMinutes,
      );
      expect(clamped.previewImageUrl, isNull);
    });
  });

  group('isOgpGeneratorImageUrl / extractCookpadMainImageUrl', () {
    test('og-image.cookpad.com などの OGP 生成専用ホストを判定する', () {
      expect(
        isOgpGeneratorImageUrl(
          'https://og-image.cookpad.com/global/jp/recipe/18442207?t=1796534302',
        ),
        isTrue,
      );
      expect(
        isOgpGeneratorImageUrl('https://OG-IMAGE.COOKPAD.COM/global/jp/recipe/1'),
        isTrue,
      );
      expect(
        isOgpGeneratorImageUrl(
          'https://img-global-jp.cpcdn.com/recipes/1716851/680x781cq80/photo.jpg',
        ),
        isFalse,
      );
      expect(
        isOgpGeneratorImageUrl('https://my-og-image.example.com/photo.jpg'),
        isFalse,
      );
      expect(isOgpGeneratorImageUrl(''), isFalse);
      expect(isOgpGeneratorImageUrl('not-a-valid-url'), isFalse);
      expect(isOgpGeneratorImageUrl(null), isFalse);
    });

    test('クックパッド HTML の recipe_image からメイン料理写真を抽出する', () {
      const html = '''
      <html>
        <head>
          <meta property="og:image" content="https://og-image.cookpad.com/global/jp/recipe/18442207?t=1">
        </head>
        <body>
          <div id="recipe_image" class="image">
            <picture>
              <img alt="☆親子丼☆-レシピのメイン写真" loading="eager" fetchpriority="high" width="680" height="781" src="https://img-global-jp.cpcdn.com/recipes/1716851/680x781cq80/photo.jpg" />
            </picture>
          </div>
          <img src="https://img-global-jp.cpcdn.com/steps/24426510/400x400cq80/photo.jpg" />
        </body>
      </html>
      ''';
      expect(
        extractCookpadMainImageUrl(html),
        'https://img-global-jp.cpcdn.com/recipes/1716851/680x781cq80/photo.jpg',
      );
    });

    test('id="recipe_image" がない場合は fetchpriority="high" / loading="eager" を優先する', () {
      const html = '''
      <html>
        <body>
          <img src="https://img-global-jp.cpcdn.com/recipes/111/400x400cq80/first.jpg" />
          <img fetchpriority="high" src="https://img-global-jp.cpcdn.com/recipes/222/680x781cq80/high.jpg" />
        </body>
      </html>
      ''';
      expect(
        extractCookpadMainImageUrl(html),
        'https://img-global-jp.cpcdn.com/recipes/222/680x781cq80/high.jpg',
      );

      const eagerHtml = '''
      <html>
        <body>
          <img src="https://img-global-jp.cpcdn.com/recipes/111/400x400cq80/first.jpg" />
          <img loading="eager" src="https://img-global-jp.cpcdn.com/recipes/333/680x781cq80/eager.jpg" />
        </body>
      </html>
      ''';
      expect(
        extractCookpadMainImageUrl(eagerHtml),
        'https://img-global-jp.cpcdn.com/recipes/333/680x781cq80/eager.jpg',
      );
    });

    test('優先属性もない場合は最初の cpcdn.com/recipes/ 画像にフォールバックする', () {
      const html = '''
      <html>
        <body>
          <img src="https://img-global-jp.cpcdn.com/steps/999/400x400cq80/step.jpg" />
          <img src="https://img-global-jp.cpcdn.com/recipes/444/400x400cq80/fallback.jpg" />
        </body>
      </html>
      ''';
      expect(
        extractCookpadMainImageUrl(html),
        'https://img-global-jp.cpcdn.com/recipes/444/400x400cq80/fallback.jpg',
      );
    });

    test('別ホスト・/steps/・http://・プライベートIP・data-id・コメント/script 内は除外する', () {
      const html = '''
      <html>
        <head>
          <script>
            var fake = '<div id="recipe_image"><img src="https://img-global-jp.cpcdn.com/recipes/1/photo.jpg" /></div>';
          </script>
          <style>/* <img src="https://img-global-jp.cpcdn.com/recipes/2/photo.jpg" /> */</style>
        </head>
        <body>
          <!-- <div id="recipe_image"><img src="https://img-global-jp.cpcdn.com/recipes/3/photo.jpg" /></div> -->
          <div data-id="recipe_image">
            <img src="https://img-global-jp.cpcdn.com/recipes/4/wrong.jpg" />
          </div>
          <div id="recipe_image">
            <img src="https://example.com/recipes/5/other_host.jpg" />
            <img src="https://img-global-jp.cpcdn.com/steps/6/step.jpg" />
            <img src="http://img-global-jp.cpcdn.com/recipes/7/insecure.jpg" />
            <img src="https://127.0.0.1/recipes/8/private.jpg" />
          </div>
          <img fetchpriority="high" src="https://img-global-jp.cpcdn.com/recipes/9/valid.jpg" />
        </body>
      </html>
      ''';
      expect(
        extractCookpadMainImageUrl(html),
        'https://img-global-jp.cpcdn.com/recipes/9/valid.jpg',
      );
    });

    test('HTML エンティティ・クォート種別・偽終了タグ・属性値内文字列・要素境界を正しく扱う', () {
      // 1. &amp; を含む src / シングルクォート / クォート無し
      const entityHtml = '''
      <div id="recipe_image">
        <img src="https://img-global-jp.cpcdn.com/recipes/10/photo.jpg?w=680&amp;q=80" />
      </div>
      ''';
      expect(
        extractCookpadMainImageUrl(entityHtml),
        'https://img-global-jp.cpcdn.com/recipes/10/photo.jpg?w=680&q=80',
      );

      const singleQuoteHtml = '''
      <div id='recipe_image'>
        <img src='https://img-global-jp.cpcdn.com/recipes/11/single.jpg' />
      </div>
      ''';
      expect(
        extractCookpadMainImageUrl(singleQuoteHtml),
        'https://img-global-jp.cpcdn.com/recipes/11/single.jpg',
      );

      const unquotedHtml = '''
      <div id=recipe_image>
        <img src=https://img-global-jp.cpcdn.com/recipes/12/unquoted.jpg>
      </div>
      ''';
      expect(
        extractCookpadMainImageUrl(unquotedHtml),
        'https://img-global-jp.cpcdn.com/recipes/12/unquoted.jpg',
      );

      // 2. 偽終了タグ </scriptfoo> で閉じないこと & 属性値内の <script> を誤スキップしないこと
      const trickyScriptHtml = '''
      <script>
        var s = "</scriptfoo><img src='https://img-global-jp.cpcdn.com/recipes/13/fake.jpg' />";
      </script>
      <div data-note="<script>" id="recipe_image">
        <img src="https://img-global-jp.cpcdn.com/recipes/14/real.jpg" />
      </div>
      ''';
      expect(
        extractCookpadMainImageUrl(trickyScriptHtml),
        'https://img-global-jp.cpcdn.com/recipes/14/real.jpg',
      );

      // 3. 未終了の <script> / <!-- では null を返す
      expect(
        extractCookpadMainImageUrl(
          '<script><img src="https://img-global-jp.cpcdn.com/recipes/15/unclosed.jpg" />',
        ),
        isNull,
      );
      expect(
        extractCookpadMainImageUrl(
          '<!-- <img src="https://img-global-jp.cpcdn.com/recipes/16/unclosed.jpg" />',
        ),
        isNull,
      );

      // 4. id="recipe_image" 内に有効画像が無い場合は後続の関連画像ではなく fetchpriority="high" を優先
      const emptyContainerHtml = '''
      <div id="recipe_image">
        <div class="inner"><span>no image</span></div>
      </div>
      <section class="related">
        <img src="https://img-global-jp.cpcdn.com/recipes/17/related.jpg" />
      </section>
      <img fetchpriority="high" src="https://img-global-jp.cpcdn.com/recipes/18/high.jpg" />
      ''';
      expect(
        extractCookpadMainImageUrl(emptyContainerHtml),
        'https://img-global-jp.cpcdn.com/recipes/18/high.jpg',
      );
    });
  });
}
