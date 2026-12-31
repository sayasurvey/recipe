import 'dart:convert';

import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter/foundation.dart';
// 一時デバッグ調査用: HTTP ステータスとエラー詳細 JSON を確認する。
// ignore: depend_on_referenced_packages
import 'package:http/http.dart' as http;
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';

/// AI 処理時に発生するユーザー向けエラー。
class RecipeAiFailure implements Exception {
  const RecipeAiFailure(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => message;
}

/// AI へ渡す入力画像データ。
class RecipePhotoInput {
  const RecipePhotoInput({
    required this.bytes,
    this.mimeType = 'image/jpeg',
    this.fileName,
  });

  final Uint8List bytes;
  final String mimeType;
  final String? fileName;
}

/// AI で生成されたサムネイル画像データ。
class GeneratedRecipeImage {
  const GeneratedRecipeImage({
    required this.bytes,
    required this.mimeType,
    required this.prompt,
  });

  final Uint8List bytes;
  final String mimeType;
  final String prompt;
}

/// レシピ本写真から抽出された1件分のレシピ情報。
///
/// サムネイル生成の精度を高めるため、[Recipe] に含まれない [description] や
/// [visualHint] を補助情報として保持する。
class ExtractedBookRecipe {
  const ExtractedBookRecipe({
    required this.recipe,
    this.description,
    this.visualHint,
  });

  final Recipe recipe;
  final String? description;
  final String? visualHint;
}

/// レシピ抽出・画像生成を行う AI サービスの抽象インターフェース。
///
/// テスト時はフェイク実装へ差し替えられるようインターフェースを分離する。
abstract interface class RecipeAiService {
  /// レシピ本の写真（1〜複数枚）からレシピ情報を構造化抽出する。
  ///
  /// 1ページに複数レシピが掲載されている場合はすべて配列として返す。
  Future<List<ExtractedBookRecipe>> extractRecipesFromBookPhotos(
    List<RecipePhotoInput> photos, {
    String? bookTitleHint,
    String? bookPageHint,
  });

  /// 料理名・材料・手順・参照画像からサムネイル用完成料理画像を生成する。
  Future<GeneratedRecipeImage> generateRecipeThumbnail({
    required Recipe recipe,
    List<RecipePhotoInput> referencePhotos = const [],
    String? description,
    String? visualHint,
    RecipeImageStyle style = RecipeImageStyle.naturalPhoto,
    String? customPrompt,
  });
}

/// Firebase AI Logic（Vertex AI / Agent Platform）を用いた [RecipeAiService] 実装。
class FirebaseRecipeAiService implements RecipeAiService {
  FirebaseRecipeAiService({
    this.firebaseAi,
    this.extractModelName = AiConfig.extractModelName,
    this.imageGenModelName = AiConfig.imageGenModelName,
  });

  final FirebaseAI? firebaseAi;
  final String extractModelName;
  final String imageGenModelName;

  FirebaseAI get _ai =>
      firebaseAi ?? FirebaseAI.agentPlatform(location: AiConfig.location);

  @override
  Future<List<ExtractedBookRecipe>> extractRecipesFromBookPhotos(
    List<RecipePhotoInput> photos, {
    String? bookTitleHint,
    String? bookPageHint,
  }) async {
    if (photos.isEmpty) {
      throw const RecipeAiFailure('レシピ本の写真を1枚以上選択してください。');
    }

    final schema = Schema.object(
      properties: {
        'recipes': Schema.array(
          description: '写真内に掲載されているすべてのレシピ一覧（1ページに複数ある場合は全件）',
          items: Schema.object(
            properties: {
              'title': Schema.string(
                description: 'レシピ名（日本語）。英題がある場合は日本語名のみを優先する',
              ),
              'description': Schema.string(
                description: '誌面に書かれている紹介文や料理の特徴（あれば）',
                nullable: true,
              ),
              'visualHint': Schema.string(
                description:
                    '写真内の該当料理の見た目（色・形・焼き色・トッピング・器など）。画像生成時の参考にする',
                nullable: true,
              ),
              'servings': Schema.number(
                description: '基準人数または個数（例: 6個分なら6、2人分なら2）。不明なら2',
                nullable: true,
              ),
              'cookingTimeMinutes': Schema.integer(
                description: '焼き時間や調理時間の目安（分）。不明ならnull',
                nullable: true,
              ),
              'sourceBookPage': Schema.string(
                description: '写真内に印刷されているページ番号（例: 44）。不明ならnull',
                nullable: true,
              ),
              'ingredients': Schema.array(
                description: '材料一覧。上から順に漏れなく抽出する',
                items: Schema.object(
                  properties: {
                    'name': Schema.string(
                      description:
                          '材料名。グループ見出し（例: A, ココアクランブル）がある場合は「【A】薄力粉」のように先頭に付ける。補足があれば「パセリ（粗みじん切り）」のように含める',
                    ),
                    'amount': Schema.string(
                      description: '分量と単位（例: 65g, 1/2個, 小さじ1, 適量）',
                    ),
                  },
                ),
              ),
              'steps': Schema.array(
                description: '下準備および調理手順を順序付きで抽出する',
                items: Schema.object(
                  properties: {
                    'instruction': Schema.string(
                      description: '手順本文（日本語で自然な文章に整える）',
                    ),
                    'note': Schema.string(
                      description: '下準備の場合は「下準備」、補足やコツがあれば簡潔に記載',
                      nullable: true,
                    ),
                  },
                  optionalProperties: const ['note'],
                ),
              ),
              'notes': Schema.string(
                description: '型サイズ・分量表記（例: 直径7cmのマフィン型6個分）や参照ページ等の補足メモ',
                nullable: true,
              ),
            },
            optionalProperties: const [
              'description',
              'visualHint',
              'servings',
              'cookingTimeMinutes',
              'sourceBookPage',
              'notes',
            ],
          ),
        ),
      },
    );

    final debugClient = kDebugMode ? _DebugLoggingHttpClient() : null;
    final model = _ai.generativeModel(
      model: extractModelName,
      generationConfig: GenerationConfig(
        responseMimeType: 'application/json',
        responseSchema: schema,
      ),
      httpClient: debugClient,
      systemInstruction: Content.system(
        'あなたはレシピ本OCRと構造化の専門家です。'
        '添付されたレシピ本の写真から、掲載されているすべてのレシピを漏れなくJSON形式で抽出してください。'
        '1ページに複数のレシピがある場合は、必ずすべて `recipes` 配列に含めてください。'
        '材料に括弧やグループ（例: A、ココアクランブル等）がある場合は `name` に `【A】薄力粉` のようにグループ名を付与してください。'
        '「下準備」セクションがある場合は `steps` の先頭に `note: "下準備"` として追加し、続いて「作り方」の手順を順番どおり追加してください。'
        '「直径7cmのマフィン型6個分」のような型サイズ・出来上がり表記は `notes` に残してください。'
        '写真内にその料理の完成画像が写っている場合は、`visualHint` に色・形・具材・トッピングの特徴を日本語で簡潔に記述してください。'
        '文字が読み取りにくい場合も推測で捏造せず、見える範囲で正確に書き起こしてください。',
      ),
    );

    final promptBuffer = StringBuffer(
      'このレシピ本の写真からレシピをすべて抽出し、指定のJSONスキーマで返してください。',
    );
    if (bookTitleHint != null && bookTitleHint.trim().isNotEmpty) {
      promptBuffer.write('\n書籍名のヒント: ${bookTitleHint.trim()}');
    }
    if (bookPageHint != null && bookPageHint.trim().isNotEmpty) {
      promptBuffer.write('\nページ番号のヒント: ${bookPageHint.trim()}');
    }

    final parts = <Part>[
      TextPart(promptBuffer.toString()),
      for (final photo in photos) InlineDataPart(photo.mimeType, photo.bytes),
    ];

    try {
      final response = await model.generateContent([Content.multi(parts)]);
      final responseText = response.text;
      if (responseText == null || responseText.trim().isEmpty) {
        throw const RecipeAiFailure('AIから抽出結果が返されませんでした。写真を確認して再試行してください。');
      }
      return parseExtractedBookRecipes(
        responseText,
        bookTitleHint: bookTitleHint,
        bookPageHint: bookPageHint,
      );
    } on RecipeAiFailure {
      rethrow;
    } on FirebaseAIException catch (e) {
      throw RecipeAiFailure(
        _mapFirebaseAiError(
          e,
          fallback: 'レシピの読み取りに失敗しました。',
          httpDebugDetail: debugClient?.lastErrorDetail,
        ),
        code: e.message,
      );
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('extractRecipesFromBookPhotos error: $e\n$st');
      }
      final detail = kDebugMode ? '\n\n[デバッグ詳細]\n$e' : '';
      throw RecipeAiFailure(
        'レシピの読み取りに失敗しました。通信環境を確認して再試行してください。$detail',
      );
    }
  }

  @override
  Future<GeneratedRecipeImage> generateRecipeThumbnail({
    required Recipe recipe,
    List<RecipePhotoInput> referencePhotos = const [],
    String? description,
    String? visualHint,
    RecipeImageStyle style = RecipeImageStyle.naturalPhoto,
    String? customPrompt,
  }) async {
    final prompt = buildThumbnailPrompt(
      recipe: recipe,
      hasReferencePhoto: referencePhotos.isNotEmpty,
      description: description,
      visualHint: visualHint,
      style: style,
      customPrompt: customPrompt,
    );

    final model = _ai.generativeModel(
      model: imageGenModelName,
      generationConfig: GenerationConfig(
        responseModalities: const [
          ResponseModalities.text,
          ResponseModalities.image,
        ],
      ),
    );

    final parts = <Part>[
      TextPart(prompt),
      for (final photo in referencePhotos.take(2))
        InlineDataPart(photo.mimeType, photo.bytes),
    ];

    try {
      final response = await model.generateContent([Content.multi(parts)]);
      for (final candidate in response.candidates) {
        for (final part in candidate.content.parts) {
          if (part is InlineDataPart && part.bytes.isNotEmpty) {
            return GeneratedRecipeImage(
              bytes: part.bytes,
              mimeType: part.mimeType.isNotEmpty ? part.mimeType : 'image/png',
              prompt: prompt,
            );
          }
        }
      }
      throw const RecipeAiFailure('画像を生成できませんでした。表現を変えて再試行してください。');
    } on RecipeAiFailure {
      rethrow;
    } on FirebaseAIException catch (e) {
      throw RecipeAiFailure(
        _mapFirebaseAiError(e, fallback: 'サムネイル画像の生成に失敗しました。'),
        code: e.message,
      );
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('generateRecipeThumbnail error: $e\n$st');
      }
      final detail = kDebugMode ? '\n\n[デバッグ詳細]\n$e' : '';
      throw RecipeAiFailure(
        'サムネイル画像の生成に失敗しました。通信環境を確認して再試行してください。$detail',
      );
    }
  }

  /// レシピ情報からサムネイル画像生成プロンプトを組み立てる（テスト容易性のため公開）。
  static String buildThumbnailPrompt({
    required Recipe recipe,
    bool hasReferencePhoto = false,
    String? description,
    String? visualHint,
    RecipeImageStyle style = RecipeImageStyle.naturalPhoto,
    String? customPrompt,
  }) {
    final ingredientNames = recipe.ingredients
        .map((e) => e.name.trim())
        .where((name) => name.isNotEmpty)
        .take(12)
        .join(', ');

    final buffer = StringBuffer()
      ..writeln('Create a single square (1:1) thumbnail photo of the finished dish below.')
      ..writeln('Dish name: ${recipe.title.trim()}');

    if (ingredientNames.isNotEmpty) {
      buffer.writeln('Main ingredients: $ingredientNames');
    }
    if (description != null && description.trim().isNotEmpty) {
      buffer.writeln('Description: ${description.trim()}');
    }
    if (visualHint != null && visualHint.trim().isNotEmpty) {
      buffer.writeln('Visual appearance hint: ${visualHint.trim()}');
    }
    if (hasReferencePhoto) {
      buffer.writeln(
        'A reference photo of the recipe book page or dish is attached. '
        'Use only the visual look of the dish "${recipe.title.trim()}" '
        '(its shape, color, texture, crust, toppings, and fillings) as inspiration. '
        'Do NOT include any book page, printed text, captions, spoons from side diagrams, '
        'labels, watermarks, or other recipes from the page.',
      );
    }
    buffer
      ..writeln('Style: ${style.promptInstruction}')
      ..writeln(
        'Composition: Centered hero shot suitable for a recipe app card thumbnail. '
        'No text, no logo, no watermark, no collage, no split screen.',
      );

    if (customPrompt != null && customPrompt.trim().isNotEmpty) {
      buffer.writeln('Additional user request: ${customPrompt.trim()}');
    }

    return buffer.toString().trim();
  }

  /// Gemini の JSON 文字列を [ExtractedBookRecipe] のリストへパースする。
  static List<ExtractedBookRecipe> parseExtractedBookRecipes(
    String rawJson, {
    String? bookTitleHint,
    String? bookPageHint,
  }) {
    final decoded = _decodeJsonMap(rawJson);
    final rawRecipes = decoded['recipes'];
    if (rawRecipes is! List || rawRecipes.isEmpty) {
      throw const RecipeAiFailure('写真からレシピを読み取れませんでした。文字がはっきり写る写真でお試しください。');
    }

    final normalizedBookTitle = _nullableTrimmed(bookTitleHint);
    final normalizedPageHint = _nullableTrimmed(bookPageHint);

    final results = <ExtractedBookRecipe>[];
    for (final rawItem in rawRecipes) {
      if (rawItem is! Map<String, dynamic>) {
        continue;
      }

      final title = _nullableTrimmed(rawItem['title']?.toString());
      if (title == null) {
        continue;
      }

      final rawIngredients = rawItem['ingredients'] as List<dynamic>? ?? const [];
      final ingredients = <Ingredient>[];
      var ingSeq = 0;
      for (final rawIng in rawIngredients) {
        if (rawIng is! Map<String, dynamic>) {
          continue;
        }
        final name = _nullableTrimmed(rawIng['name']?.toString());
        if (name == null) {
          continue;
        }
        ingSeq++;
        final amount = (rawIng['amount']?.toString() ?? '').trim();
        ingredients.add(
          Ingredient(
            id: 'ing_$ingSeq',
            name: _truncate(name, Recipe.maxIngredientNameLength),
            amount: _truncate(amount, Recipe.maxIngredientAmountLength),
          ),
        );
        if (ingredients.length >= Recipe.maxIngredients) {
          break;
        }
      }

      final rawSteps = rawItem['steps'] as List<dynamic>? ?? const [];
      final steps = <RecipeStep>[];
      for (final rawStep in rawSteps) {
        if (rawStep is! Map<String, dynamic>) {
          continue;
        }
        final instruction = _nullableTrimmed(rawStep['instruction']?.toString());
        if (instruction == null) {
          continue;
        }
        final note = _nullableTrimmed(rawStep['note']?.toString());
        steps.add(
          RecipeStep(
            order: steps.length + 1,
            instruction: _truncate(instruction, Recipe.maxStepInstructionLength),
            note: note == null
                ? null
                : _truncate(note, Recipe.maxStepNoteLength),
          ),
        );
        if (steps.length >= Recipe.maxSteps) {
          break;
        }
      }

      final rawServings = rawItem['servings'];
      double servings = 2;
      if (rawServings is num &&
          rawServings.isFinite &&
          rawServings > 0 &&
          rawServings <= Recipe.maxServings) {
        servings = rawServings.toDouble();
      }

      final rawCookingTime = rawItem['cookingTimeMinutes'];
      int? cookingTimeMinutes;
      if (rawCookingTime is num &&
          rawCookingTime >= 0 &&
          rawCookingTime <= Recipe.maxCookingTimeMinutes) {
        cookingTimeMinutes = rawCookingTime.toInt();
      }

      final extractedPage = _nullableTrimmed(
        rawItem['sourceBookPage']?.toString(),
      );
      final sourceBookPage = normalizedPageHint ?? extractedPage;
      final notes = _nullableTrimmed(rawItem['notes']?.toString());

      results.add(
        ExtractedBookRecipe(
          recipe: Recipe(
            id: '',
            title: _truncate(title, Recipe.maxTitleLength),
            sourceType: RecipeSourceType.book,
            sourceBookTitle: normalizedBookTitle == null
                ? null
                : _truncate(normalizedBookTitle, Recipe.maxBookTitleLength),
            sourceBookPage: sourceBookPage == null
                ? null
                : _truncate(sourceBookPage, Recipe.maxBookPageLength),
            servings: servings,
            cookingTimeMinutes: cookingTimeMinutes,
            ingredients: ingredients,
            steps: steps,
            notes: notes == null ? null : _truncate(notes, Recipe.maxNotesLength),
          ),
          description: _nullableTrimmed(rawItem['description']?.toString()),
          visualHint: _nullableTrimmed(rawItem['visualHint']?.toString()),
        ),
      );
    }

    if (results.isEmpty) {
      throw const RecipeAiFailure('写真から有効なレシピを読み取れませんでした。別の写真でお試しください。');
    }

    return results;
  }

  static Map<String, dynamic> _decodeJsonMap(String rawJson) {
    var cleaned = rawJson.trim();
    if (cleaned.startsWith('```')) {
      cleaned = cleaned
          .replaceFirst(RegExp(r'^```(?:json)?\s*'), '')
          .replaceFirst(RegExp(r'\s*```$'), '')
          .trim();
    }
    try {
      final parsed = jsonDecode(cleaned);
      if (parsed is Map<String, dynamic>) {
        return parsed;
      }
      throw const RecipeAiFailure('AIの応答形式が不正でした。再試行してください。');
    } on FormatException {
      throw const RecipeAiFailure('AIの応答を読み取れませんでした。再試行してください。');
    }
  }

  static String _mapFirebaseAiError(
    FirebaseAIException error, {
    required String fallback,
    String? httpDebugDetail,
  }) {
    if (kDebugMode) {
      debugPrint('FirebaseAIException: ${error.message}');
    }
    final detailParts = <String>[
      if (error.message.trim().isNotEmpty) error.message.trim(),
      if (httpDebugDetail != null && httpDebugDetail.trim().isNotEmpty)
        httpDebugDetail.trim(),
    ];
    final detail = kDebugMode && detailParts.isNotEmpty
        ? '\n\n[デバッグ詳細]\n${detailParts.join('\n')}'
        : '';
    final msg = error.message.toLowerCase();
    if (msg.contains('quota') || msg.contains('resource_exhausted')) {
      return 'AIの利用上限に達しています。しばらく待ってから再試行してください。$detail';
    }
    if (msg.contains('permission') || msg.contains('app check')) {
      return 'AIサービスへのアクセス権限が確認できませんでした。Firebase設定を確認してください。$detail';
    }
    if (msg.contains('not found') || msg.contains('model')) {
      return '指定されたAIモデルが利用できませんでした。設定を確認してください。$detail';
    }
    return '$fallback$detail';
  }

  static String? _nullableTrimmed(String? value) {
    if (value == null) {
      return null;
    }
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static String _truncate(String value, int maxLength) {
    if (value.length <= maxLength) {
      return value;
    }
    return value.substring(0, maxLength);
  }
}

/// デバッグ時に Firebase AI の HTTP ステータスとエラー JSON 本文を記録するクライアント。
///
/// API キーやトークン値などの機密情報はログに出力しない。
class _DebugLoggingHttpClient extends http.BaseClient {
  _DebugLoggingHttpClient() : _inner = http.Client();

  final http.Client _inner;
  String? lastErrorDetail;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final sanitizedUrl = request.url.replace(queryParameters: const {});
    final hasAppCheck = request.headers.keys.any(
      (k) => k.toLowerCase() == 'x-firebase-appcheck',
    );
    final hasAuth = request.headers.keys.any(
      (k) => k.toLowerCase() == 'authorization',
    );
    final hasApiKey = request.headers.keys.any(
      (k) => k.toLowerCase() == 'x-goog-api-key',
    );
    debugPrint(
      '[AI-HTTP] ${request.method} $sanitizedUrl '
      '(appCheck=$hasAppCheck, auth=$hasAuth, apiKey=$hasApiKey)',
    );

    final response = await _inner.send(request);
    final bytes = await response.stream.toBytes();
    debugPrint('[AI-HTTP] status=${response.statusCode}');

    if (response.statusCode >= 400) {
      final body = utf8.decode(bytes, allowMalformed: true);
      debugPrint('[AI-HTTP] errorBody=$body');
      lastErrorDetail = 'HTTP ${response.statusCode}\n$body';
    }

    return http.StreamedResponse(
      Stream.value(bytes),
      response.statusCode,
      contentLength: bytes.length,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }

  @override
  void close() {
    _inner.close();
  }
}
