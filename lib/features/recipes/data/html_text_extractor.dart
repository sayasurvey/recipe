import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_parser.dart';
import 'package:recipe_pocket/features/recipes/data/web_url_utils.dart';

/// HTML から `<title>` または `og:title` を抽出する。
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
    final valid = validateSafeImageUrl(ogImage);
    if (valid != null) {
      return valid;
    }
  }
  final twitterImage = extractMetaContent(html, propertyOrName: 'twitter:image');
  return validateSafeImageUrl(twitterImage);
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

const Set<String> _ignoredHtmlTags = {
  'script',
  'style',
  'noscript',
  'svg',
  'iframe',
  'header',
  'footer',
  'nav',
  'aside',
};

const Set<String> _blockHtmlTags = {
  'p',
  'div',
  'br',
  'li',
  'tr',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'section',
  'article',
  'dt',
  'dd',
};

/// HTML から不要タグを取り除き、Gemini 送信向けにトークン最適化した本文テキストを生成する。
///
/// ReDoS（正規表現のバックトラッキング）を回避するため、線形時間（O(n)）の単一パス走査で
/// コメント・不要要素・タグを除去する。
String extractCleanedBodyText(
  String html, {
  int maxChars = AiConfig.maxWebContentChars,
}) {
  final buffer = StringBuffer();
  final len = html.length;
  var i = 0;
  String? skippingTag;

  while (i < len) {
    final lt = html.indexOf('<', i);
    if (lt == -1) {
      if (skippingTag == null) {
        buffer.write(html.substring(i));
      }
      break;
    }

    if (skippingTag == null && lt > i) {
      buffer.write(html.substring(i, lt));
    }

    // HTML コメント <!-- ... --> をスキップ
    if (html.startsWith('<!--', lt)) {
      final commentEnd = html.indexOf('-->', lt + 4);
      i = commentEnd == -1 ? len : commentEnd + 3;
      continue;
    }

    final gt = html.indexOf('>', lt + 1);
    if (gt == -1) {
      break;
    }

    final tagContent = html.substring(lt + 1, gt).trim();
    if (tagContent.isEmpty) {
      i = gt + 1;
      continue;
    }

    final isClosing = tagContent.startsWith('/');
    final nameStart = isClosing ? 1 : 0;
    var nameEnd = nameStart;
    while (nameEnd < tagContent.length) {
      final code = tagContent.codeUnitAt(nameEnd);
      final isNameChar =
          (code >= 0x41 && code <= 0x5A) ||
          (code >= 0x61 && code <= 0x7A) ||
          (code >= 0x30 && code <= 0x39);
      if (!isNameChar) {
        break;
      }
      nameEnd++;
    }
    final tagName = tagContent.substring(nameStart, nameEnd).toLowerCase();

    if (skippingTag != null) {
      if (isClosing && tagName == skippingTag) {
        skippingTag = null;
        buffer.write('\n');
      }
      i = gt + 1;
      continue;
    }

    if (!isClosing && _ignoredHtmlTags.contains(tagName)) {
      final isSelfClosing = tagContent.endsWith('/');
      if (!isSelfClosing) {
        skippingTag = tagName;
      }
      buffer.write('\n');
    } else if (_blockHtmlTags.contains(tagName)) {
      buffer.write('\n');
    } else {
      buffer.write(' ');
    }

    i = gt + 1;
  }

  final decoded = decodeHtmlEntities(buffer.toString());
  final lines = decoded
      .split('\n')
      .map((line) => line.replaceAll(RegExp(r'[ \t\r\f\v]+'), ' ').trim())
      .where((line) => line.isNotEmpty)
      .toList(growable: false);

  return truncateText(lines.join('\n'), maxChars);
}

/// よく使用される名前付き HTML エンティティの変換テーブル。
const Map<String, String> _namedHtmlEntities = {
  'nbsp': ' ',
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'frac14': '¼',
  'frac12': '½',
  'frac34': '¾',
  'times': '×',
  'divide': '÷',
  'plusmn': '±',
  'deg': '°',
  'mdash': '—',
  'ndash': '–',
  'hellip': '…',
  'lsquo': '‘',
  'rsquo': '’',
  'ldquo': '“',
  'rdquo': '”',
  'prime': '′',
  'Prime': '″',
  'middot': '·',
  'bull': '•',
  'yen': '¥',
  'copy': '©',
  'reg': '®',
};

/// 一般的な HTML エンティティ（名前付き / 10進・16進数値参照）をデコードする。
String decodeHtmlEntities(String input) {
  if (!input.contains('&')) {
    return input;
  }
  return input.replaceAllMapped(
    RegExp(r'&(?:#(\d+)|#x([0-9a-fA-F]+)|([A-Za-z][A-Za-z0-9]*));'),
    (m) {
      final dec = m.group(1);
      if (dec != null) {
        final code = int.tryParse(dec);
        if (code == null || code <= 0 || code > 0x10FFFF) {
          return m.group(0)!;
        }
        return String.fromCharCode(code);
      }
      final hex = m.group(2);
      if (hex != null) {
        final code = int.tryParse(hex, radix: 16);
        if (code == null || code <= 0 || code > 0x10FFFF) {
          return m.group(0)!;
        }
        return String.fromCharCode(code);
      }
      final named = m.group(3);
      if (named != null) {
        final mapped = _namedHtmlEntities[named];
        if (mapped != null) {
          return mapped;
        }
      }
      return m.group(0)!;
    },
  );
}
