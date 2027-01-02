import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_parser.dart';
import 'package:recipe_pocket/features/recipes/data/web_url_utils.dart';

final RegExp _titleTagRegex = RegExp(
  r'<title\b[^>]*>([\s\S]*?)</title>',
  caseSensitive: false,
);
final RegExp _headTagRegex = RegExp(
  r'<head\b[^>]*>([\s\S]*?)</head>',
  caseSensitive: false,
);
final RegExp _whitespaceRunRegex = RegExp(r'[ \t\r\f\v]+');
final RegExp _lineBreakRegex = RegExp(r'[\r\n]+');
final RegExp _htmlEntityRegex = RegExp(
  r'&(?:#(\d+)|#x([0-9a-fA-F]+)|([A-Za-z][A-Za-z0-9]*));',
);

/// 単一行フィールド内の改行を空白に正規化する（ラベル偽装対策）。
String collapseLineBreaks(String value) {
  return value.replaceAll(_lineBreakRegex, ' ').trim();
}

/// HTML から `<title>` または `og:title` を抽出する。
///
/// 既に [extractMetaContents] を呼び出し済みの場合は [metaMap] を渡して重複走査を避ける。
String? extractHtmlTitle(String html, {Map<String, String>? metaMap}) {
  final resolvedMeta = metaMap ?? extractMetaContents(html);
  final ogTitle = resolvedMeta['og:title'];
  if (ogTitle != null) {
    return ogTitle;
  }
  final scope = _extractHeadScope(html);
  final match = _titleTagRegex.firstMatch(scope);
  if (match == null) {
    return null;
  }
  return nullableTrimmedText(decodeHtmlEntities(match.group(1)!));
}

/// HTML からプレビュー画像 URL（`og:image` / `twitter:image`）を抽出する。
///
/// 既に [extractMetaContents] を呼び出し済みの場合は [metaMap] を渡して重複走査を避ける。
String? extractPreviewImageUrlFromHtml(
  String html, {
  Map<String, String>? metaMap,
}) {
  final resolvedMeta = metaMap ?? extractMetaContents(html);
  final ogImage = resolvedMeta['og:image'];
  if (ogImage != null) {
    final valid = validateSafeImageUrl(ogImage);
    if (valid != null) {
      return valid;
    }
  }
  final twitterImage = resolvedMeta['twitter:image'];
  return validateSafeImageUrl(twitterImage);
}

/// HTML の `<head>...</head>` 範囲を返す。巨大 HTML や未終了タグに備えて先頭 64KB を上限に走査する。
String _extractHeadScope(String html) {
  const fallbackHeadLimit = 64 * 1024;
  final searchScope = html.length <= fallbackHeadLimit
      ? html
      : html.substring(0, fallbackHeadLimit);
  final headMatch = _headTagRegex.firstMatch(searchScope);
  if (headMatch != null) {
    return headMatch.group(1)!;
  }
  return searchScope;
}

final RegExp _metaTagRegex = RegExp(r'<meta\b[^>]*>', caseSensitive: false);
final RegExp _metaAttrRegex = RegExp(
  r'''\b(property|name|content)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))''',
  caseSensitive: false,
);

/// `<head>` 範囲内の `<meta>` タグを 1 パスで走査し、小文字化した key -> content の Map を返す。
Map<String, String> extractMetaContents(String html) {
  final scope = _extractHeadScope(html);
  final result = <String, String>{};
  for (final tagMatch in _metaTagRegex.allMatches(scope)) {
    final tag = tagMatch.group(0)!;
    String? key;
    String? content;
    for (final attrMatch in _metaAttrRegex.allMatches(tag)) {
      final attrName = attrMatch.group(1)!.toLowerCase();
      final attrValue =
          attrMatch.group(2) ?? attrMatch.group(3) ?? attrMatch.group(4) ?? '';
      if (attrName == 'content') {
        content = attrValue;
      } else {
        key = attrValue.trim().toLowerCase();
      }
    }
    if (key != null &&
        key.isNotEmpty &&
        content != null &&
        !result.containsKey(key)) {
      final decoded = nullableTrimmedText(decodeHtmlEntities(content));
      if (decoded != null) {
        result[key] = decoded;
      }
    }
  }
  return result;
}

/// `<meta property="..." content="...">` または `<meta name="..." content="...">` の content を取得する。
String? extractMetaContent(
  String html, {
  required String propertyOrName,
}) {
  return extractMetaContents(html)[propertyOrName.trim().toLowerCase()];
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
  // 不要なメモリ割り当てを避けるため、実質非空白文字数が maxChars の2倍に達した時点で打ち切る。
  // インデントや空行の多い HTML で後半の材料・手順が欠落しないよう、書き込み前に空白を簡易圧縮する。
  final softLimit = maxChars * 2;
  // 空白や改行のみで構成された極端な HTML に対するメモリ保護上限
  final hardBufferLimit = maxChars * 8;
  var nonWhitespaceCount = 0;
  var lastWasWhitespace = false;
  var i = 0;
  String? skippingTag;

  void writeCompressed(String text) {
    final textLen = text.length;
    for (var j = 0; j < textLen; j++) {
      if (nonWhitespaceCount >= softLimit ||
          buffer.length >= hardBufferLimit) {
        return;
      }
      final code = text.codeUnitAt(j);
      final isNewline = code == 0x0A || code == 0x0D;
      final isSpace =
          code == 0x20 || code == 0x09 || code == 0x0C || code == 0x0B;
      if (isNewline) {
        if (!lastWasWhitespace) {
          buffer.write('\n');
          lastWasWhitespace = true;
        }
      } else if (isSpace) {
        if (!lastWasWhitespace) {
          buffer.write(' ');
          lastWasWhitespace = true;
        }
      } else {
        buffer.writeCharCode(code);
        nonWhitespaceCount++;
        lastWasWhitespace = false;
      }
    }
  }

  void writeSeparator(String separator) {
    if (buffer.isEmpty || lastWasWhitespace) {
      return;
    }
    buffer.write(separator);
    lastWasWhitespace = true;
  }

  while (i < len) {
    if (skippingTag == null &&
        (nonWhitespaceCount >= softLimit ||
            buffer.length >= hardBufferLimit)) {
      break;
    }
    final lt = html.indexOf('<', i);
    if (lt == -1) {
      if (skippingTag == null) {
        writeCompressed(html.substring(i));
      }
      break;
    }

    if (skippingTag == null && lt > i) {
      writeCompressed(html.substring(i, lt));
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
        writeSeparator('\n');
      }
      i = gt + 1;
      continue;
    }

    if (!isClosing && _ignoredHtmlTags.contains(tagName)) {
      final isSelfClosing = tagContent.endsWith('/');
      if (!isSelfClosing) {
        skippingTag = tagName;
      }
      writeSeparator('\n');
    } else if (_blockHtmlTags.contains(tagName)) {
      writeSeparator('\n');
    } else {
      writeSeparator(' ');
    }

    i = gt + 1;
  }

  final decoded = decodeHtmlEntities(buffer.toString());
  final lines = decoded
      .split('\n')
      .map((line) => line.replaceAll(_whitespaceRunRegex, ' ').trim())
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
    _htmlEntityRegex,
    (m) {
      final dec = m.group(1);
      if (dec != null) {
        final code = int.tryParse(dec);
        if (!_isValidUnicodeScalarValue(code)) {
          return m.group(0)!;
        }
        return String.fromCharCode(code!);
      }
      final hex = m.group(2);
      if (hex != null) {
        final code = int.tryParse(hex, radix: 16);
        if (!_isValidUnicodeScalarValue(code)) {
          return m.group(0)!;
        }
        return String.fromCharCode(code!);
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

bool _isValidUnicodeScalarValue(int? code) {
  if (code == null || code <= 0 || code > 0x10FFFF) {
    return false;
  }
  // 孤立サロゲート（0xD800..0xDFFF）は除外する
  if (code >= 0xD800 && code <= 0xDFFF) {
    return false;
  }
  return true;
}
