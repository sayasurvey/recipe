import 'dart:convert';

import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/recipes/data/html_text_extractor.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_parser.dart';
import 'package:recipe_pocket/features/recipes/data/web_url_utils.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';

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

final RegExp _jsonLdTypeAttrRegex = RegExp(
  r'''\btype\s*=\s*(?:"application/ld\+json(?:\s*;[^"]*)?"|'application/ld\+json(?:\s*;[^']*)?'|application/ld\+json(?:\s*;[^\s>]*)?)''',
  caseSensitive: false,
);
final RegExp _whitespaceRegex = RegExp(r'\s+');
final RegExp _spaceSplitRegex = RegExp(r'^(.+?)\s+([^\s]+)$');
final RegExp _colonSplitRegex = RegExp(r'^(.+?)\s*[:：]\s*(.+)$');
final RegExp _amountHintRegex = RegExp(
  r'([0-9０-９½⅓¼⅔¾]|大さじ|小さじ|適量|少々|お好み|各|適宜|ひとつまみ|カップ|本|個|枚|片|株|丁|袋|缶|パック|束|かけ|合|滴|cc|ml|mL|g|kg|L)',
);
final RegExp _lineSplitRegex = RegExp(r'\r?\n+');
final RegExp _isoDurationRegex = RegExp(
  r'^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$',
  caseSensitive: false,
);
final RegExp _firstNumberRegex = RegExp(r'(\d+(?:\.\d+)?)');
final RegExp _fullWidthDigitRegex = RegExp(r'[０-９．]');
final RegExp _brTagRegex = RegExp(r'<br\s*/?>', caseSensitive: false);
final RegExp _htmlTagRegex = RegExp(r'<[^>]+>');

/// 破損 HTML での正規表現バックトラッキングを避けるため、線形走査で `application/ld+json` スクリプト中身を抽出する。
Iterable<String> _extractJsonLdScriptContents(String html) sync* {
  final lowerHtml = html.toLowerCase();
  final len = lowerHtml.length;
  var searchFrom = 0;

  while (searchFrom < len) {
    final scriptStart = lowerHtml.indexOf('<script', searchFrom);
    if (scriptStart == -1) {
      break;
    }
    // `<scriptfoo` のような別タグを除外
    final afterNameIndex = scriptStart + 7;
    if (afterNameIndex < len) {
      final nextCode = lowerHtml.codeUnitAt(afterNameIndex);
      final isDelimiter =
          nextCode == 0x20 ||
          nextCode == 0x09 ||
          nextCode == 0x0A ||
          nextCode == 0x0D ||
          nextCode == 0x3E ||
          nextCode == 0x2F;
      if (!isDelimiter) {
        searchFrom = afterNameIndex;
        continue;
      }
    }
    final openEnd = lowerHtml.indexOf('>', afterNameIndex);
    if (openEnd == -1) {
      break;
    }
    final closeStart = lowerHtml.indexOf('</script', openEnd + 1);
    if (closeStart == -1) {
      break;
    }
    final closeEnd = lowerHtml.indexOf('>', closeStart + 8);
    if (closeEnd == -1) {
      break;
    }
    final openTag = html.substring(scriptStart, openEnd + 1);
    if (_jsonLdTypeAttrRegex.hasMatch(openTag)) {
      yield html.substring(openEnd + 1, closeStart);
    }
    searchFrom = closeEnd + 1;
  }
}

/// HTML 内の JSON-LD (`schema.org/Recipe`) を解析して [JsonLdRecipeResult] を返す。
JsonLdRecipeResult? parseJsonLdRecipeFromHtml(
  String html, {
  required String sourceUrl,
}) {
  for (final rawBlock in _extractJsonLdScriptContents(html)) {
    final rawContent = rawBlock.trim();
    if (rawContent.isEmpty) {
      continue;
    }
    final decoded = tryDecodeJsonWithEntities(rawContent);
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

/// JSON 文字列をデコードする。HTML エンティティが混在する場合はデコード後に再試行する。
///
/// NOTE: フォールバック経路でのみ HTML エンティティを展開するため、通常 JSON 内の `&quot;` 等は
/// 元の文字列値として保持される。また、デコード後もフィールド単位の厳格な抽出を行う。
dynamic tryDecodeJsonWithEntities(String raw) {
  try {
    return jsonDecode(raw);
  } on FormatException {
    try {
      return jsonDecode(decodeHtmlEntities(raw));
    } on FormatException {
      return null;
    }
  }
}

const int _maxJsonLdDepth = 16;

Map<String, dynamic>? _findRecipeJsonLdNode(dynamic node, {int depth = 0}) {
  if (depth > _maxJsonLdDepth) {
    return null;
  }
  if (node is Map<String, dynamic>) {
    if (_isRecipeType(node['@type'])) {
      return node;
    }
    final graph = node['@graph'];
    if (graph != null) {
      final found = _findRecipeJsonLdNode(graph, depth: depth + 1);
      if (found != null) {
        return found;
      }
    }
    for (final value in node.values) {
      if (value is List || value is Map<String, dynamic>) {
        final found = _findRecipeJsonLdNode(value, depth: depth + 1);
        if (found != null) {
          return found;
        }
      }
    }
  } else if (node is List) {
    for (final item in node) {
      final found = _findRecipeJsonLdNode(item, depth: depth + 1);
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
///
/// ヒューリスティック判定のため、[_amountHintRegex] に対象外の単位（例: `振り`, `つまみ`, `cm`, `切れ` 等）は
/// 分量分割されず材料名全体（`amount: ''`）として保持される。
({String name, String amount}) _splitIngredientNameAndAmount(String text) {
  final normalized = text.replaceAll(_whitespaceRegex, ' ').trim();
  // 全角/半角スペースで区切られている場合は末尾トークンを分量候補として扱う
  final spaceMatch = _spaceSplitRegex.firstMatch(normalized);
  if (spaceMatch != null) {
    final candidateName = spaceMatch.group(1)!.trim();
    final candidateAmount = spaceMatch.group(2)!.trim();
    if (candidateName.isNotEmpty && _looksLikeAmount(candidateAmount)) {
      return (name: candidateName, amount: candidateAmount);
    }
  }
  // 「鶏肉：200g」のようなコロン区切り
  final colonMatch = _colonSplitRegex.firstMatch(normalized);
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
  return _amountHintRegex.hasMatch(token);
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
          .split(_lineSplitRegex)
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
  final match = _isoDurationRegex.firstMatch(raw.trim());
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
    return parseValidServingsNum(rawYield);
  }
  if (rawYield is String) {
    text = rawYield;
  } else if (rawYield is List && rawYield.isNotEmpty) {
    text = rawYield.first?.toString();
  }
  if (text == null || text.trim().isEmpty) {
    return AiConfig.defaultRecipeServings;
  }
  final normalized = _normalizeFullWidthDigits(text);
  final match = _firstNumberRegex.firstMatch(normalized);
  if (match == null) {
    return AiConfig.defaultRecipeServings;
  }
  final parsed = double.tryParse(match.group(1)!);
  return parseValidServingsNum(parsed);
}

String _normalizeFullWidthDigits(String input) {
  return input.replaceAllMapped(_fullWidthDigitRegex, (m) {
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
    return validateSafeImageUrl(raw);
  }
  if (raw is Map<String, dynamic>) {
    final url = raw['url']?.toString() ?? raw['contentUrl']?.toString();
    return validateSafeImageUrl(url);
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

String? _cleanJsonLdText(String? raw) {
  if (raw == null) {
    return null;
  }
  final stripped = raw
      .replaceAll(_brTagRegex, '\n')
      .replaceAll(_htmlTagRegex, '');
  final decoded = decodeHtmlEntities(stripped).trim();
  return decoded.isEmpty ? null : decoded;
}
