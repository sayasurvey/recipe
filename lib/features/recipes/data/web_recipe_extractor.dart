import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_parser.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_service.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_utils.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';

/// 対応レシピサイトの種別。
enum SupportedRecipeSite {
  cookpad('cookpad', 'クックパッド'),
  rakutenRecipe('rakuten_recipe', '楽天レシピ'),
  kurashiru('kurashiru', 'クラシル'),
  delishKitchen('delish_kitchen', 'DELISH KITCHEN'),
  nadia('nadia', 'レシピサイトNadia'),
  youtube('youtube', 'YouTube'),
  other('other', 'Webサイト');

  const SupportedRecipeSite(this.id, this.label);

  final String id;
  final String label;

  /// 主要対応サイト一覧（UI の案内表示用）。
  static const List<SupportedRecipeSite> majorSites = [
    SupportedRecipeSite.cookpad,
    SupportedRecipeSite.rakutenRecipe,
    SupportedRecipeSite.kurashiru,
    SupportedRecipeSite.delishKitchen,
    SupportedRecipeSite.nadia,
    SupportedRecipeSite.youtube,
  ];
}

/// Web URL から取得・一次解析されたレシピ情報。
///
/// JSON-LD（`schema.org/Recipe`）が取得できた場合は [structuredRecipe] が非 null となり、
/// AI テキスト抽出をスキップしてトークン消費を抑えられる。
class FetchedWebRecipeData {
  const FetchedWebRecipeData({
    required this.sourceUrl,
    required this.site,
    this.structuredRecipe,
    this.description,
    this.visualHint,
    this.previewImageUrl,
    this.cleanedText,
    this.pageTitle,
  });

  final String sourceUrl;
  final SupportedRecipeSite site;
  final Recipe? structuredRecipe;
  final String? description;
  final String? visualHint;
  final String? previewImageUrl;
  final String? cleanedText;
  final String? pageTitle;
}

/// Web レシピ取得時に発生するユーザー向けエラー。
class WebRecipeExtractorFailure implements Exception {
  const WebRecipeExtractorFailure(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => message;
}

/// Web ページ / 動画情報 / 参照画像を取得する抽象インターフェース。
abstract interface class WebRecipeFetcher {
  Future<FetchedWebRecipeData> fetchRecipePage(String rawInput);
  Future<RecipePhotoInput?> fetchReferenceImage(String imageUrl);
}

/// 貼り付けられたテキストから最初の http(s) URL を抽出して正規化する。
///
/// 共有テキストのように URL の前後にタイトル文が含まれる場合にも対応する。
String? extractFirstHttpUrl(String rawInput) {
  final trimmed = rawInput.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  final direct = Uri.tryParse(trimmed);
  if (direct != null &&
      (direct.scheme == 'http' || direct.scheme == 'https') &&
      direct.host.isNotEmpty) {
    return direct.toString();
  }
  final match = RegExp(
    r'https?://[A-Za-z0-9\-._~:/?#\[\]@!$&()*+,;=%]+',
  ).firstMatch(trimmed);
  if (match == null) {
    return null;
  }
  // 末尾の句読点・閉じ括弧などを除去する
  final candidate = match.group(0)!.replaceAll(RegExp(r'[).,;!?]+$'), '');
  final parsed = Uri.tryParse(candidate);
  if (parsed == null ||
      (parsed.scheme != 'http' && parsed.scheme != 'https') ||
      parsed.host.isEmpty) {
    return null;
  }
  return parsed.toString();
}

/// URL のホスト名から対応サイトを判定する。
SupportedRecipeSite detectRecipeSite(Uri uri) {
  final host = uri.host.toLowerCase();
  if (host == 'cookpad.com' || host.endsWith('.cookpad.com')) {
    return SupportedRecipeSite.cookpad;
  }
  if (host == 'recipe.rakuten.co.jp') {
    return SupportedRecipeSite.rakutenRecipe;
  }
  if (host == 'kurashiru.com' || host.endsWith('.kurashiru.com')) {
    return SupportedRecipeSite.kurashiru;
  }
  if (host == 'delishkitchen.tv' || host.endsWith('.delishkitchen.tv')) {
    return SupportedRecipeSite.delishKitchen;
  }
  if (host == 'oceans-nadia.com' || host.endsWith('.oceans-nadia.com')) {
    return SupportedRecipeSite.nadia;
  }
  if (host == 'youtu.be' ||
      host == 'youtube.com' ||
      host.endsWith('.youtube.com')) {
    return SupportedRecipeSite.youtube;
  }
  return SupportedRecipeSite.other;
}

/// YouTube URL から動画 ID（11文字目安）を抽出する。
String? extractYouTubeVideoId(Uri uri) {
  final host = uri.host.toLowerCase();
  if (host == 'youtu.be') {
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    return segments.isNotEmpty ? _sanitizeVideoId(segments.first) : null;
  }
  if (host == 'youtube.com' || host.endsWith('.youtube.com')) {
    final v = uri.queryParameters['v'];
    if (v != null && v.isNotEmpty) {
      return _sanitizeVideoId(v);
    }
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.length >= 2 &&
        const {'shorts', 'embed', 'live', 'v'}.contains(segments[0])) {
      return _sanitizeVideoId(segments[1]);
    }
  }
  return null;
}

String? _sanitizeVideoId(String raw) {
  final cleaned = raw.trim();
  if (cleaned.isEmpty || !RegExp(r'^[A-Za-z0-9_-]{6,20}$').hasMatch(cleaned)) {
    return null;
  }
  return cleaned;
}

/// JSON-LD 解析結果（レシピ本体＋補足情報）。
class JsonLdRecipeResult {
  const JsonLdRecipeResult({
    required this.recipe,
    this.description,
    this.previewImageUrl,
  });

  final Recipe recipe;
  final String? description;
  final String? previewImageUrl;
}

/// HTML 内の JSON-LD (`schema.org/Recipe`) を解析して [JsonLdRecipeResult] を返す。
JsonLdRecipeResult? parseJsonLdRecipeFromHtml(
  String html, {
  required String sourceUrl,
}) {
  final scriptRegex = RegExp(
    r'''<script\b[^>]*type\s*=\s*["']application/ld\+json["'][^>]*>([\s\S]*?)</script>''',
    caseSensitive: false,
  );

  for (final match in scriptRegex.allMatches(html)) {
    final rawContent = match.group(1)?.trim();
    if (rawContent == null || rawContent.isEmpty) {
      continue;
    }
    final decoded = _tryDecodeJson(rawContent);
    if (decoded == null) {
      continue;
    }
    final recipeMap = _findRecipeJsonLdNode(decoded);
    if (recipeMap == null) {
      continue;
    }
    final parsed = _mapJsonLdToRecipe(recipeMap, sourceUrl: sourceUrl);
    if (parsed != null) {
      return parsed;
    }
  }
  return null;
}

dynamic _tryDecodeJson(String raw) {
  try {
    return jsonDecode(raw);
  } on FormatException {
    // HTML エンティティが混在するサイトへのフォールバック
    try {
      return jsonDecode(decodeHtmlEntities(raw));
    } on FormatException {
      return null;
    }
  }
}

Map<String, dynamic>? _findRecipeJsonLdNode(dynamic node) {
  if (node is Map<String, dynamic>) {
    if (_isRecipeType(node['@type'])) {
      return node;
    }
    final graph = node['@graph'];
    if (graph != null) {
      final found = _findRecipeJsonLdNode(graph);
      if (found != null) {
        return found;
      }
    }
    for (final value in node.values) {
      if (value is List || value is Map<String, dynamic>) {
        final found = _findRecipeJsonLdNode(value);
        if (found != null) {
          return found;
        }
      }
    }
  } else if (node is List) {
    for (final item in node) {
      final found = _findRecipeJsonLdNode(item);
      if (found != null) {
        return found;
      }
    }
  }
  return null;
}

bool _isRecipeType(dynamic typeField) {
  bool matches(String value) {
    final lower = value.toLowerCase();
    return lower == 'recipe' ||
        lower.endsWith('/recipe') ||
        lower.endsWith(':recipe');
  }

  if (typeField is String) {
    return matches(typeField);
  }
  if (typeField is List) {
    return typeField.whereType<String>().any(matches);
  }
  return false;
}

JsonLdRecipeResult? _mapJsonLdToRecipe(
  Map<String, dynamic> map, {
  required String sourceUrl,
}) {
  final rawTitle = _extractFirstString(map['name']);
  final title = _cleanJsonLdText(rawTitle);
  if (title == null) {
    return null;
  }

  final ingredients = _parseJsonLdIngredients(map['recipeIngredient']);
  final steps = _parseJsonLdInstructions(map['recipeInstructions']);
  // タイトルだけで材料・手順ともに空の場合は AI 本文抽出へフォールバックさせる
  if (ingredients.isEmpty && steps.isEmpty) {
    return null;
  }

  final description = truncateNullableText(
    _cleanJsonLdText(_extractFirstString(map['description'])),
    AiConfig.maxDescriptionLength,
  );
  final servings = parseServingsValue(map['recipeYield']);
  final cookingTimeMinutes = _extractCookingTimeMinutes(map);
  final previewImageUrl = _extractJsonLdImageUrl(map['image']);

  final recipe = Recipe(
    id: '',
    title: truncateText(title, Recipe.maxTitleLength),
    sourceType: RecipeSourceType.web,
    sourceUrl: truncateText(sourceUrl, Recipe.maxUrlLength),
    servings: servings,
    cookingTimeMinutes: cookingTimeMinutes,
    ingredients: ingredients,
    steps: steps,
  );

  return JsonLdRecipeResult(
    recipe: recipe,
    description: description,
    previewImageUrl: previewImageUrl,
  );
}

List<Ingredient> _parseJsonLdIngredients(dynamic raw) {
  if (raw is! List) {
    return const [];
  }
  final results = <Ingredient>[];
  var seq = 0;
  for (final item in raw) {
    final text = _cleanJsonLdText(item?.toString());
    if (text == null) {
      continue;
    }
    seq++;
    final split = _splitIngredientNameAndAmount(text);
    results.add(
      Ingredient(
        id: 'ing_$seq',
        name: truncateText(split.name, Recipe.maxIngredientNameLength),
        amount: truncateText(split.amount, Recipe.maxIngredientAmountLength),
      ),
    );
    if (results.length >= Recipe.maxIngredients) {
      break;
    }
  }
  return results;
}

/// `"鶏もも肉 300g"` や `"塩・こしょう 少々"` のような1行文字列を材料名と分量に緩やかに分割する。
({String name, String amount}) _splitIngredientNameAndAmount(String text) {
  final normalized = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  // 全角/半角スペースで区切られている場合は末尾トークンを分量候補として扱う
  final spaceMatch = RegExp(r'^(.+?)\s+([^\s]+)$').firstMatch(normalized);
  if (spaceMatch != null) {
    final candidateName = spaceMatch.group(1)!.trim();
    final candidateAmount = spaceMatch.group(2)!.trim();
    if (candidateName.isNotEmpty && _looksLikeAmount(candidateAmount)) {
      return (name: candidateName, amount: candidateAmount);
    }
  }
  // 「鶏肉：200g」のようなコロン区切り
  final colonMatch = RegExp(r'^(.+?)\s*[:：]\s*(.+)$').firstMatch(normalized);
  if (colonMatch != null) {
    final name = colonMatch.group(1)!.trim();
    final amount = colonMatch.group(2)!.trim();
    if (name.isNotEmpty && amount.isNotEmpty) {
      return (name: name, amount: amount);
    }
  }
  return (name: normalized, amount: '');
}

bool _looksLikeAmount(String token) {
  return RegExp(
    r'([0-9０-９½⅓¼⅔¾]|大さじ|小さじ|適量|少々|お好み|各|適宜|ひとつまみ|カップ|本|個|枚|片|株|丁|袋|缶|パック|束|かけ|合|滴|cc|ml|mL|g|kg|L)',
  ).hasMatch(token);
}

List<RecipeStep> _parseJsonLdInstructions(dynamic raw) {
  final results = <RecipeStep>[];

  void addStep(String? rawText, {String? note}) {
    final instruction = _cleanJsonLdText(rawText);
    if (instruction == null || results.length >= Recipe.maxSteps) {
      return;
    }
    final cleanNote = _cleanJsonLdText(note);
    results.add(
      RecipeStep(
        order: results.length + 1,
        instruction: truncateText(
          instruction,
          Recipe.maxStepInstructionLength,
        ),
        note: cleanNote == null
            ? null
            : truncateText(cleanNote, Recipe.maxStepNoteLength),
      ),
    );
  }

  void visit(dynamic node, {String? sectionName}) {
    if (results.length >= Recipe.maxSteps || node == null) {
      return;
    }
    if (node is String) {
      // 改行区切りの複数ステップに対応
      final lines = node
          .split(RegExp(r'\r?\n+'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty);
      for (final line in lines) {
        addStep(line, note: sectionName);
      }
      return;
    }
    if (node is List) {
      for (final item in node) {
        visit(item, sectionName: sectionName);
      }
      return;
    }
    if (node is Map<String, dynamic>) {
      final type = node['@type']?.toString().toLowerCase() ?? '';
      if (type.contains('howtosection')) {
        final name = _cleanJsonLdText(node['name']?.toString()) ?? sectionName;
        visit(node['itemListElement'], sectionName: name);
        return;
      }
      final text = node['text']?.toString() ?? node['name']?.toString();
      if (text != null) {
        addStep(text, note: sectionName);
      }
    }
  }

  visit(raw);
  return results;
}

int? _extractCookingTimeMinutes(Map<String, dynamic> map) {
  final total = parseIso8601DurationMinutes(
    _extractFirstString(map['totalTime']),
  );
  if (total != null) {
    return total.clamp(0, Recipe.maxCookingTimeMinutes);
  }
  final prep = parseIso8601DurationMinutes(
    _extractFirstString(map['prepTime']),
  );
  final cook = parseIso8601DurationMinutes(
    _extractFirstString(map['cookTime']),
  );
  if (prep == null && cook == null) {
    return null;
  }
  return ((prep ?? 0) + (cook ?? 0)).clamp(0, Recipe.maxCookingTimeMinutes);
}

/// ISO 8601 形式の時間文字列（例: `PT15M`, `PT1H30M`, `P0DT45M`）を分に変換する。
int? parseIso8601DurationMinutes(String? raw) {
  if (raw == null || raw.trim().isEmpty) {
    return null;
  }
  final match = RegExp(
    r'^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$',
    caseSensitive: false,
  ).firstMatch(raw.trim());
  if (match == null) {
    return null;
  }
  final days = int.tryParse(match.group(1) ?? '') ?? 0;
  final hours = int.tryParse(match.group(2) ?? '') ?? 0;
  final minutes = int.tryParse(match.group(3) ?? '') ?? 0;
  final seconds = int.tryParse(match.group(4) ?? '') ?? 0;
  final totalMinutes = days * 1440 + hours * 60 + minutes + (seconds >= 30 ? 1 : 0);
  if (totalMinutes <= 0 &&
      match.group(1) == null &&
      match.group(2) == null &&
      match.group(3) == null &&
      match.group(4) == null) {
    return null;
  }
  return totalMinutes;
}

/// `recipeYield` の値（`"2人分"`, `"2〜3人前"`, `4`, `["2人分"]` など）を数値に変換する。
double parseServingsValue(dynamic rawYield) {
  String? text;
  if (rawYield is num) {
    if (rawYield.isFinite && rawYield > 0 && rawYield <= Recipe.maxServings) {
      return rawYield.toDouble();
    }
    return 2;
  }
  if (rawYield is String) {
    text = rawYield;
  } else if (rawYield is List && rawYield.isNotEmpty) {
    text = rawYield.first?.toString();
  }
  if (text == null || text.trim().isEmpty) {
    return 2;
  }
  final normalized = _normalizeFullWidthDigits(text);
  final match = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(normalized);
  if (match == null) {
    return 2;
  }
  final parsed = double.tryParse(match.group(1)!);
  if (parsed == null ||
      !parsed.isFinite ||
      parsed <= 0 ||
      parsed > Recipe.maxServings) {
    return 2;
  }
  return parsed;
}

String _normalizeFullWidthDigits(String input) {
  return input.replaceAllMapped(RegExp(r'[０-９．]'), (m) {
    final code = m.group(0)!.codeUnitAt(0);
    if (code == 0xFF0E) {
      return '.';
    }
    return String.fromCharCode(code - 0xFEE0);
  });
}

String? _extractFirstString(dynamic raw) {
  if (raw is String) {
    return raw;
  }
  if (raw is List) {
    for (final item in raw) {
      if (item is String && item.trim().isNotEmpty) {
        return item;
      }
    }
  }
  return null;
}

String? _extractJsonLdImageUrl(dynamic raw) {
  if (raw is String) {
    return _validateImageUrl(raw);
  }
  if (raw is Map<String, dynamic>) {
    final url = raw['url']?.toString() ?? raw['contentUrl']?.toString();
    return _validateImageUrl(url);
  }
  if (raw is List) {
    for (final item in raw) {
      final found = _extractJsonLdImageUrl(item);
      if (found != null) {
        return found;
      }
    }
  }
  return null;
}

String? _validateImageUrl(String? raw) {
  if (raw == null || raw.trim().isEmpty) {
    return null;
  }
  final uri = Uri.tryParse(raw.trim());
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    return null;
  }
  return uri.toString();
}

String? _cleanJsonLdText(String? raw) {
  if (raw == null) {
    return null;
  }
  final stripped = raw
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), '');
  final decoded = decodeHtmlEntities(stripped).trim();
  return decoded.isEmpty ? null : decoded;
}

/// HTML から `<title>` を抽出する。
String? extractHtmlTitle(String html) {
  final ogTitle = extractMetaContent(html, propertyOrName: 'og:title');
  if (ogTitle != null) {
    return ogTitle;
  }
  final match = RegExp(
    r'<title\b[^>]*>([\s\S]*?)</title>',
    caseSensitive: false,
  ).firstMatch(html);
  if (match == null) {
    return null;
  }
  return nullableTrimmedText(decodeHtmlEntities(match.group(1)!));
}

/// HTML からプレビュー画像 URL（`og:image` / `twitter:image`）を抽出する。
String? extractPreviewImageUrlFromHtml(String html) {
  final ogImage = extractMetaContent(html, propertyOrName: 'og:image');
  if (ogImage != null) {
    final valid = _validateImageUrl(ogImage);
    if (valid != null) {
      return valid;
    }
  }
  final twitterImage = extractMetaContent(html, propertyOrName: 'twitter:image');
  return _validateImageUrl(twitterImage);
}

/// `<meta property="..." content="...">` または `<meta name="..." content="...">` の content を取得する。
String? extractMetaContent(
  String html, {
  required String propertyOrName,
}) {
  final escaped = RegExp.escape(propertyOrName);
  final patterns = [
    RegExp(
      '''<meta\\b[^>]*?(?:property|name)\\s*=\\s*["']$escaped["'][^>]*?content\\s*=\\s*["']([^"']*)["'][^>]*>''',
      caseSensitive: false,
    ),
    RegExp(
      '''<meta\\b[^>]*?content\\s*=\\s*["']([^"']*)["'][^>]*?(?:property|name)\\s*=\\s*["']$escaped["'][^>]*>''',
      caseSensitive: false,
    ),
  ];
  for (final pattern in patterns) {
    final match = pattern.firstMatch(html);
    if (match != null) {
      final value = nullableTrimmedText(decodeHtmlEntities(match.group(1)!));
      if (value != null) {
        return value;
      }
    }
  }
  return null;
}

/// YouTube 視聴ページ HTML からタイトル・チャンネル名・概要欄・サムネイル URL を抽出する。
class YouTubePageInfo {
  const YouTubePageInfo({
    this.title,
    this.author,
    this.description,
    this.thumbnailUrl,
  });

  final String? title;
  final String? author;
  final String? description;
  final String? thumbnailUrl;

  String toExtractionText() {
    final buffer = StringBuffer();
    if (title != null) {
      buffer.writeln('動画タイトル: $title');
    }
    if (author != null) {
      buffer.writeln('チャンネル: $author');
    }
    if (description != null) {
      buffer
        ..writeln('概要欄:')
        ..writeln(description);
    }
    return truncateText(
      buffer.toString().trim(),
      AiConfig.maxWebContentChars,
    );
  }
}

YouTubePageInfo extractYouTubePageInfo(String html, {String? videoId}) {
  String? title;
  String? author;
  String? description;
  String? thumbnailUrl;

  final playerJson = extractEmbeddedJsonObject(html, 'ytInitialPlayerResponse');
  if (playerJson != null) {
    final videoDetails = playerJson['videoDetails'];
    if (videoDetails is Map<String, dynamic>) {
      title = nullableTrimmedText(videoDetails['title']?.toString());
      author = nullableTrimmedText(videoDetails['author']?.toString());
      description = nullableTrimmedText(
        videoDetails['shortDescription']?.toString(),
      );
      final thumbObj = videoDetails['thumbnail'];
      if (thumbObj is Map<String, dynamic>) {
        final thumbs = thumbObj['thumbnails'];
        if (thumbs is List && thumbs.isNotEmpty) {
          final last = thumbs.last;
          if (last is Map<String, dynamic>) {
            thumbnailUrl = _validateImageUrl(last['url']?.toString());
          }
        }
      }
    }
  }

  title ??= extractMetaContent(html, propertyOrName: 'og:title');
  description ??=
      extractMetaContent(html, propertyOrName: 'og:description') ??
      extractMetaContent(html, propertyOrName: 'description');
  thumbnailUrl ??= extractPreviewImageUrlFromHtml(html);
  if (thumbnailUrl == null && videoId != null) {
    thumbnailUrl = 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';
  }

  return YouTubePageInfo(
    title: title,
    author: author,
    description: description,
    thumbnailUrl: thumbnailUrl,
  );
}

/// HTML 内の `var <marker> = {...}` 形式の埋め込み JSON オブジェクトを括弧対応で抽出する。
Map<String, dynamic>? extractEmbeddedJsonObject(String html, String marker) {
  final pattern = RegExp(
    '(?:var\\s+|window\\[")?${RegExp.escape(marker)}(?:"\\])?\\s*=\\s*\\{',
  );
  final match = pattern.firstMatch(html);
  if (match == null) {
    return null;
  }
  final start = match.end - 1;
  var depth = 0;
  var inString = false;
  var escaped = false;

  for (var i = start; i < html.length; i++) {
    final ch = html.codeUnitAt(i);
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (ch == 0x5C /* \ */) {
        escaped = true;
      } else if (ch == 0x22 /* " */) {
        inString = false;
      }
      continue;
    }
    if (ch == 0x22 /* " */) {
      inString = true;
    } else if (ch == 0x7B /* { */) {
      depth++;
    } else if (ch == 0x7D /* } */) {
      depth--;
      if (depth == 0) {
        final rawJson = html.substring(start, i + 1);
        final decoded = _tryDecodeJson(rawJson);
        return decoded is Map<String, dynamic> ? decoded : null;
      }
    }
  }
  return null;
}

/// HTML から不要タグを取り除き、Gemini 送信向けにトークン最適化した本文テキストを生成する。
String extractCleanedBodyText(
  String html, {
  int maxChars = AiConfig.maxWebContentChars,
}) {
  var text = html;
  // コメント・スクリプト・ナビゲーション等を削除
  text = text.replaceAll(RegExp(r'<!--[\s\S]*?-->'), ' ');
  for (final tag in const [
    'script',
    'style',
    'noscript',
    'svg',
    'iframe',
    'header',
    'footer',
    'nav',
    'aside',
  ]) {
    text = text.replaceAll(
      RegExp('<$tag\\b[^>]*>[\\s\\S]*?</$tag>', caseSensitive: false),
      '\n',
    );
  }
  // ブロック要素の区切りを改行に置換
  text = text.replaceAll(
    RegExp(
      r'<\s*/?\s*(?:p|div|br|li|tr|h[1-6]|section|article|dt|dd)\b[^>]*>',
      caseSensitive: false,
    ),
    '\n',
  );
  // 残りのタグを除去
  text = text.replaceAll(RegExp(r'<[^>]+>'), ' ');
  text = decodeHtmlEntities(text);

  final lines = text
      .split('\n')
      .map((line) => line.replaceAll(RegExp(r'[ \t\r\f\v]+'), ' ').trim())
      .where((line) => line.isNotEmpty)
      .toList(growable: false);

  return truncateText(lines.join('\n'), maxChars);
}

/// 一般的な HTML エンティティ（名前付き / 数値）をデコードする。
String decodeHtmlEntities(String input) {
  if (!input.contains('&')) {
    return input;
  }
  return input
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
        final code = int.tryParse(m.group(1)!);
        if (code == null || code <= 0 || code > 0x10FFFF) {
          return m.group(0)!;
        }
        return String.fromCharCode(code);
      })
      .replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
        final code = int.tryParse(m.group(1)!, radix: 16);
        if (code == null || code <= 0 || code > 0x10FFFF) {
          return m.group(0)!;
        }
        return String.fromCharCode(code);
      });
}

/// `dart:io` [HttpClient] を使った [WebRecipeFetcher] 実装。
class HttpWebRecipeFetcher implements WebRecipeFetcher {
  HttpWebRecipeFetcher({HttpClient Function()? httpClientFactory})
    : _httpClientFactory = httpClientFactory ?? HttpClient.new;

  final HttpClient Function() _httpClientFactory;

  static const String _userAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  @override
  Future<FetchedWebRecipeData> fetchRecipePage(String rawInput) async {
    final normalizedUrl = extractFirstHttpUrl(rawInput);
    if (normalizedUrl == null) {
      throw const WebRecipeExtractorFailure(
        '有効なURL（http:// または https://）を入力してください。',
        code: 'invalid_url',
      );
    }

    final uri = Uri.parse(normalizedUrl);
    final site = detectRecipeSite(uri);

    if (site == SupportedRecipeSite.youtube) {
      return _fetchYouTubeRecipe(uri, normalizedUrl);
    }

    final html = await _getStringWithRedirects(
      uri,
      timeout: AiConfig.webFetchTimeout,
      maxBytes: AiConfig.maxWebHtmlBytes,
    );

    final jsonLd = parseJsonLdRecipeFromHtml(html, sourceUrl: normalizedUrl);
    if (jsonLd != null) {
      return FetchedWebRecipeData(
        sourceUrl: normalizedUrl,
        site: site,
        structuredRecipe: jsonLd.recipe,
        description: jsonLd.description,
        previewImageUrl:
            jsonLd.previewImageUrl ?? extractPreviewImageUrlFromHtml(html),
        pageTitle: extractHtmlTitle(html),
      );
    }

    final cleanedText = extractCleanedBodyText(html);
    if (cleanedText.isEmpty) {
      throw const WebRecipeExtractorFailure(
        'ページからテキストを取得できませんでした。別のURLをお試しください。',
        code: 'empty_content',
      );
    }

    return FetchedWebRecipeData(
      sourceUrl: normalizedUrl,
      site: site,
      description: truncateNullableText(
        extractMetaContent(html, propertyOrName: 'og:description') ??
            extractMetaContent(html, propertyOrName: 'description'),
        AiConfig.maxDescriptionLength,
      ),
      previewImageUrl: extractPreviewImageUrlFromHtml(html),
      cleanedText: cleanedText,
      pageTitle: extractHtmlTitle(html),
    );
  }

  Future<FetchedWebRecipeData> _fetchYouTubeRecipe(
    Uri uri,
    String normalizedUrl,
  ) async {
    final videoId = extractYouTubeVideoId(uri);
    if (videoId == null) {
      throw const WebRecipeExtractorFailure(
        'YouTubeの動画URLを確認できませんでした（watch / youtu.be / shorts 形式に対応）。',
        code: 'invalid_youtube_url',
      );
    }

    final canonicalWatchUri = Uri.https('www.youtube.com', '/watch', {
      'v': videoId,
      'hl': 'ja',
    });

    YouTubePageInfo info;
    try {
      final html = await _getStringWithRedirects(
        canonicalWatchUri,
        timeout: AiConfig.webFetchTimeout,
        maxBytes: AiConfig.maxWebHtmlBytes,
      );
      info = extractYouTubePageInfo(html, videoId: videoId);
    } on WebRecipeExtractorFailure {
      rethrow;
    }

    // 概要欄やタイトルが取得できなかった場合は oEmbed で補完する
    if (info.title == null || info.author == null) {
      final oembed = await _tryFetchYouTubeOEmbed(videoId);
      if (oembed != null) {
        info = YouTubePageInfo(
          title: info.title ?? oembed.title,
          author: info.author ?? oembed.author,
          description: info.description,
          thumbnailUrl: info.thumbnailUrl ?? oembed.thumbnailUrl,
        );
      }
    }

    final text = info.toExtractionText();
    if (text.isEmpty) {
      throw const WebRecipeExtractorFailure(
        'YouTube動画の情報を取得できませんでした。概要欄にレシピが記載された動画でお試しください。',
        code: 'youtube_empty',
      );
    }

    return FetchedWebRecipeData(
      sourceUrl: normalizedUrl,
      site: SupportedRecipeSite.youtube,
      description: truncateNullableText(
        info.description,
        AiConfig.maxDescriptionLength,
      ),
      previewImageUrl: info.thumbnailUrl,
      cleanedText: text,
      pageTitle: info.title,
    );
  }

  Future<YouTubePageInfo?> _tryFetchYouTubeOEmbed(String videoId) async {
    try {
      final watchUrl = 'https://www.youtube.com/watch?v=$videoId';
      final oembedUri = Uri.https('www.youtube.com', '/oembed', {
        'url': watchUrl,
        'format': 'json',
      });
      final raw = await _getStringWithRedirects(
        oembedUri,
        timeout: AiConfig.webImageFetchTimeout,
        maxBytes: 128 * 1024,
      );
      final map = _tryDecodeJson(raw);
      if (map is! Map<String, dynamic>) {
        return null;
      }
      return YouTubePageInfo(
        title: nullableTrimmedText(map['title']?.toString()),
        author: nullableTrimmedText(map['author_name']?.toString()),
        thumbnailUrl: _validateImageUrl(map['thumbnail_url']?.toString()),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<RecipePhotoInput?> fetchReferenceImage(String imageUrl) async {
    final validUrl = _validateImageUrl(imageUrl);
    if (validUrl == null) {
      return null;
    }
    try {
      final bytes = await _getBytesWithRedirects(
        Uri.parse(validUrl),
        timeout: AiConfig.webImageFetchTimeout,
        maxBytes: AiConfig.maxUploadImageBytes - 1,
        accept: 'image/*',
      );
      if (bytes.isEmpty) {
        return null;
      }
      final mime = detectImageMimeTypeFromBytes(bytes);
      if (mime == null) {
        return null;
      }
      return RecipePhotoInput(bytes: bytes, mimeType: mime);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('fetchReferenceImage skipped ($validUrl): $e');
      }
      return null;
    }
  }

  Future<String> _getStringWithRedirects(
    Uri uri, {
    required Duration timeout,
    required int maxBytes,
  }) async {
    final bytes = await _getBytesWithRedirects(
      uri,
      timeout: timeout,
      maxBytes: maxBytes,
      accept: 'text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8',
    );
    return utf8.decode(bytes, allowMalformed: true);
  }

  Future<Uint8List> _getBytesWithRedirects(
    Uri initialUri, {
    required Duration timeout,
    required int maxBytes,
    required String accept,
  }) async {
    final client = _httpClientFactory();
    client.connectionTimeout = timeout;
    try {
      var currentUri = initialUri;
      for (var hop = 0; hop <= AiConfig.maxWebRedirects; hop++) {
        if (currentUri.scheme != 'http' && currentUri.scheme != 'https') {
          throw const WebRecipeExtractorFailure(
            '安全でないリダイレクト先が検出されたため取得を中断しました。',
            code: 'invalid_redirect',
          );
        }

        final request = await client.getUrl(currentUri).timeout(timeout);
        request.followRedirects = false;
        request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
        request.headers.set(HttpHeaders.acceptHeader, accept);
        request.headers.set(
          HttpHeaders.acceptLanguageHeader,
          'ja,en-US;q=0.9,en;q=0.8',
        );

        final response = await request.close().timeout(timeout);

        if (response.isRedirect ||
            response.statusCode == HttpStatus.movedPermanently ||
            response.statusCode == HttpStatus.found ||
            response.statusCode == HttpStatus.seeOther ||
            response.statusCode == HttpStatus.temporaryRedirect ||
            response.statusCode == HttpStatus.permanentRedirect) {
          final location = response.headers.value(HttpHeaders.locationHeader);
          await response.drain<void>();
          if (location == null || location.isEmpty) {
            throw const WebRecipeExtractorFailure(
              'ページのリダイレクト先を確認できませんでした。',
              code: 'invalid_redirect',
            );
          }
          currentUri = currentUri.resolve(location);
          continue;
        }

        if (response.statusCode < 200 || response.statusCode >= 300) {
          await response.drain<void>();
          if (response.statusCode == 403 || response.statusCode == 429) {
            throw const WebRecipeExtractorFailure(
              'サイト側からアクセスが制限されました。時間をおくか、別の方法で登録してください。',
              code: 'access_denied',
            );
          }
          if (response.statusCode == 404) {
            throw const WebRecipeExtractorFailure(
              'レシピページが見つかりませんでした（404）。URLを確認してください。',
              code: 'not_found',
            );
          }
          throw WebRecipeExtractorFailure(
            'ページの取得に失敗しました（HTTP ${response.statusCode}）。',
            code: 'http_error',
          );
        }

        final builder = BytesBuilder(copy: false);
        await for (final chunk in response.timeout(timeout)) {
          if (builder.length + chunk.length > maxBytes) {
            throw const WebRecipeExtractorFailure(
              'ページサイズが大きすぎるため取得できませんでした。',
              code: 'response_too_large',
            );
          }
          builder.add(chunk);
        }
        return builder.takeBytes();
      }

      throw const WebRecipeExtractorFailure(
        'リダイレクト回数が上限を超えました。',
        code: 'too_many_redirects',
      );
    } on WebRecipeExtractorFailure {
      rethrow;
    } on TimeoutException {
      throw const WebRecipeExtractorFailure(
        'ページの取得がタイムアウトしました。通信環境を確認して再試行してください。',
        code: 'timeout',
      );
    } on SocketException {
      throw const WebRecipeExtractorFailure(
        'ネットワークに接続できませんでした。通信環境を確認してください。',
        code: 'network_error',
      );
    } on HttpException catch (e) {
      throw WebRecipeExtractorFailure(
        kDebugMode ? '通信エラーが発生しました: ${e.message}' : '通信エラーが発生しました。URLを確認してください。',
        code: 'http_exception',
      );
    } finally {
      client.close(force: true);
    }
  }
}
