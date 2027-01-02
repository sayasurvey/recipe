import 'package:recipe_pocket/features/recipes/data/html_text_extractor.dart';
import 'package:recipe_pocket/features/recipes/data/web_url_utils.dart';

// 現在は src 属性のみを対象とする。遅延読み込みで data-src のみを使う構造へ
// 変わった場合は、SSRF 対策・検証方針と合わせてフォールバック追加を検討する。
final RegExp _imgSrcAttrRegex = RegExp(
  r'''\bsrc\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))''',
  caseSensitive: false,
);
final RegExp _recipeImageContainerRegex = RegExp(
  r'''(?<![\w-])id\s*=\s*(?:"recipe_image"|'recipe_image'|recipe_image)''',
  caseSensitive: false,
);
final RegExp _eagerOrHighPriorityRegex = RegExp(
  r'''\b(?:fetchpriority\s*=\s*(?:"high"|'high'|high)|loading\s*=\s*(?:"eager"|'eager'|eager))''',
  caseSensitive: false,
);

/// 動的 OGP 生成専用ホスト（例: `og-image.cookpad.com`）の画像 URL かどうかを判定する。
///
/// 判定はホスト名の先頭プレフィックス一致（`og-image.`）に依存するため、
/// 別命名（例: `ogp.example.com` や `/og-image/` パス）の OGP 画像は対象外となる。
bool isOgpGeneratorImageUrl(String? rawUrl) {
  if (rawUrl == null || rawUrl.trim().isEmpty) {
    return false;
  }
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null || uri.host.isEmpty) {
    return false;
  }
  final host = normalizeHostForComparison(uri.host);
  return host.startsWith('og-image.');
}

/// クックパッドの HTML からメイン料理写真 URL（`cpcdn.com/recipes/`）を抽出する。
///
/// JSON-LD の `image` には `og-image.cookpad.com`（横長 OGP 合成画像）が入っているため、
/// HTML コメント・`<script>`・`<style>` を除外した上で、実際のメイン写真 `<img>` 要素から
/// 安全な料理写真 URL を取り出す。
String? extractCookpadMainImageUrl(String html) {
  final sanitized = _stripCommentsAndScriptStyle(html);

  // 1. id="recipe_image" コンテナ要素の閉じタグ境界内にあるメイン <img> を優先
  final containerMatch = _recipeImageContainerRegex.firstMatch(sanitized);
  if (containerMatch != null) {
    final slice = _sliceElementByNesting(sanitized, containerMatch.start);
    final found = _findFirstCookpadRecipeImgSrc(slice);
    if (found != null) {
      return found;
    }
  }

  // 2. fetchpriority="high" または loading="eager" が付いたレシピ画像 <img>
  //    見つからない場合は最初に見つかった cpcdn.com/recipes/ 画像へフォールバックする
  String? firstFallback;
  var searchFrom = 0;
  while (searchFrom < sanitized.length) {
    final imgStart = _findNextImgTagStart(sanitized, searchFrom);
    if (imgStart == -1) {
      break;
    }
    final imgEnd = _findTagEndRespectingQuotes(sanitized, imgStart + 4);
    if (imgEnd == -1) {
      break;
    }
    final tag = sanitized.substring(imgStart, imgEnd + 1);
    searchFrom = imgEnd + 1;

    final candidate = _extractCookpadRecipeImgSrcFromTag(tag);
    if (candidate == null) {
      continue;
    }
    if (_eagerOrHighPriorityRegex.hasMatch(tag)) {
      return candidate;
    }
    firstFallback ??= candidate;
  }

  return firstFallback;
}

/// `id="recipe_image"` を含む開始タグから対応する終了タグまでの範囲を切り出す。
///
/// 固定長スライスで後続セクション（関連レシピ等）の画像を誤抽出しないようネストを追う。
String _sliceElementByNesting(String html, int attrStart) {
  final openLt = html.lastIndexOf('<', attrStart);
  if (openLt == -1) {
    return html.substring(attrStart);
  }
  final nameStart = openLt + 1;
  var nameEnd = nameStart;
  while (nameEnd < html.length && _isTagNameChar(html.codeUnitAt(nameEnd))) {
    nameEnd++;
  }
  if (nameEnd == nameStart) {
    return html.substring(attrStart);
  }
  final tagName = html.substring(nameStart, nameEnd).toLowerCase();
  final openTagEnd = _findTagEndRespectingQuotes(html, nameEnd);
  if (openTagEnd == -1) {
    return html.substring(openLt);
  }
  // 自己閉じタグ（例: <img id="recipe_image" ... />）ならそのタグ自身のみを返す
  if (_isSelfClosingAt(html, openTagEnd)) {
    return html.substring(openLt, openTagEnd + 1);
  }

  var depth = 1;
  var pos = openTagEnd + 1;
  while (pos < html.length && depth > 0) {
    final lt = html.indexOf('<', pos);
    if (lt == -1) {
      break;
    }
    if (html.startsWith('<!--', lt)) {
      final commentEnd = html.indexOf('-->', lt + 4);
      pos = commentEnd == -1 ? html.length : commentEnd + 3;
      continue;
    }
    if (lt + 1 < html.length && html.codeUnitAt(lt + 1) == 0x2F) {
      if (_matchesCloseTagName(html, lt, tagName)) {
        final closeGt = html.indexOf('>', lt + 2 + tagName.length);
        if (closeGt == -1) {
          break;
        }
        depth--;
        if (depth == 0) {
          return html.substring(openLt, closeGt + 1);
        }
        pos = closeGt + 1;
        continue;
      }
    } else if (_matchesOpenTagName(html, lt, tagName)) {
      final tagEnd = _findTagEndRespectingQuotes(html, lt + 1 + tagName.length);
      if (tagEnd == -1) {
        break;
      }
      if (!_isSelfClosingAt(html, tagEnd)) {
        depth++;
      }
      pos = tagEnd + 1;
      continue;
    }
    pos = lt + 1;
  }

  // 終了タグが欠落している破損 HTML の場合は末尾まで（安全側で返却）
  return html.substring(openLt);
}

bool _isSelfClosingAt(String html, int gtIndex) {
  var prev = gtIndex - 1;
  while (prev >= 0 && _isAsciiWhitespace(html.codeUnitAt(prev))) {
    prev--;
  }
  return prev >= 0 && html.codeUnitAt(prev) == 0x2F; // '/'
}

/// HTML コメント・`<script>`・`<style>` の中身を取り除き、誤マッチを防ぐ。
///
/// 全文 `toLowerCase()` によるコピーを避け、ASCII 大文字小文字無視の比較と
/// 属性値クォートを考慮したタグ走査を行う。
String _stripCommentsAndScriptStyle(String html) {
  final buffer = StringBuffer();
  var i = 0;
  final length = html.length;
  while (i < length) {
    final lt = html.indexOf('<', i);
    if (lt == -1) {
      buffer.write(html.substring(i));
      break;
    }
    if (lt > i) {
      buffer.write(html.substring(i, lt));
    }
    if (html.startsWith('<!--', lt)) {
      final end = html.indexOf('-->', lt + 4);
      i = end == -1 ? length : end + 3;
      continue;
    }
    if (_matchesOpenTagName(html, lt, 'script')) {
      final openEnd = _findTagEndRespectingQuotes(html, lt + 7);
      if (openEnd == -1) {
        break;
      }
      final closeStart = _findCloseTagStart(html, openEnd + 1, 'script');
      if (closeStart == -1) {
        break;
      }
      final closeGt = html.indexOf('>', closeStart + 8);
      i = closeGt == -1 ? length : closeGt + 1;
      continue;
    }
    if (_matchesOpenTagName(html, lt, 'style')) {
      final openEnd = _findTagEndRespectingQuotes(html, lt + 6);
      if (openEnd == -1) {
        break;
      }
      final closeStart = _findCloseTagStart(html, openEnd + 1, 'style');
      if (closeStart == -1) {
        break;
      }
      final closeGt = html.indexOf('>', closeStart + 7);
      i = closeGt == -1 ? length : closeGt + 1;
      continue;
    }
    // 通常の HTML タグは属性値内のクォートをスキップして丸ごとコピーする
    // （属性値内に '<script>' 等が含まれていても誤ってスキップしない）
    if (lt + 1 < length &&
        (_isAsciiAlpha(html.codeUnitAt(lt + 1)) ||
            html.codeUnitAt(lt + 1) == 0x2F ||
            html.codeUnitAt(lt + 1) == 0x21)) {
      final tagEnd = _findTagEndRespectingQuotes(html, lt + 1);
      if (tagEnd == -1) {
        buffer.write(html.substring(lt));
        break;
      }
      buffer.write(html.substring(lt, tagEnd + 1));
      i = tagEnd + 1;
      continue;
    }
    buffer.writeCharCode(0x3C); // '<'
    i = lt + 1;
  }
  return buffer.toString();
}

int _findCloseTagStart(String html, int fromIndex, String tagName) {
  var pos = fromIndex;
  while (pos < html.length) {
    final lt = html.indexOf('</', pos);
    if (lt == -1) {
      return -1;
    }
    if (_matchesCloseTagName(html, lt, tagName)) {
      return lt;
    }
    pos = lt + 2;
  }
  return -1;
}

int _findTagEndRespectingQuotes(String html, int fromIndex) {
  var quote = 0;
  for (var i = fromIndex; i < html.length; i++) {
    final code = html.codeUnitAt(i);
    if (quote != 0) {
      if (code == quote) {
        quote = 0;
      }
      continue;
    }
    if (code == 0x22 || code == 0x27) {
      // '"' or "'"
      quote = code;
    } else if (code == 0x3E) {
      // '>'
      return i;
    }
  }
  return -1;
}

bool _matchesOpenTagName(String html, int ltIndex, String lowerTagName) {
  final start = ltIndex + 1;
  final end = start + lowerTagName.length;
  if (end >= html.length) {
    return false;
  }
  for (var i = 0; i < lowerTagName.length; i++) {
    if ((html.codeUnitAt(start + i) | 0x20) != lowerTagName.codeUnitAt(i)) {
      return false;
    }
  }
  return _isTagDelimiter(html.codeUnitAt(end));
}

bool _matchesCloseTagName(String html, int ltIndex, String lowerTagName) {
  if (ltIndex + 1 >= html.length || html.codeUnitAt(ltIndex + 1) != 0x2F) {
    return false;
  }
  final start = ltIndex + 2;
  final end = start + lowerTagName.length;
  if (end >= html.length) {
    return false;
  }
  for (var i = 0; i < lowerTagName.length; i++) {
    if ((html.codeUnitAt(start + i) | 0x20) != lowerTagName.codeUnitAt(i)) {
      return false;
    }
  }
  return _isTagDelimiter(html.codeUnitAt(end));
}

bool _isTagDelimiter(int code) {
  return _isAsciiWhitespace(code) || code == 0x3E || code == 0x2F; // '>' or '/'
}

bool _isAsciiWhitespace(int code) {
  return code == 0x20 || code == 0x09 || code == 0x0A || code == 0x0D;
}

bool _isAsciiAlpha(int code) {
  final lower = code | 0x20;
  return lower >= 0x61 && lower <= 0x7A;
}

bool _isTagNameChar(int code) {
  return _isAsciiAlpha(code) ||
      (code >= 0x30 && code <= 0x39) ||
      code == 0x2D ||
      code == 0x3A;
}

int _findNextImgTagStart(String html, int fromIndex) {
  var pos = fromIndex;
  while (pos < html.length) {
    final lt = html.indexOf('<', pos);
    if (lt == -1 || lt + 4 >= html.length) {
      return -1;
    }
    if (_matchesOpenTagName(html, lt, 'img')) {
      return lt;
    }
    pos = lt + 1;
  }
  return -1;
}

String? _findFirstCookpadRecipeImgSrc(String htmlSlice) {
  var searchFrom = 0;
  while (searchFrom < htmlSlice.length) {
    final imgStart = _findNextImgTagStart(htmlSlice, searchFrom);
    if (imgStart == -1) {
      break;
    }
    final imgEnd = _findTagEndRespectingQuotes(htmlSlice, imgStart + 4);
    if (imgEnd == -1) {
      break;
    }
    final tag = htmlSlice.substring(imgStart, imgEnd + 1);
    searchFrom = imgEnd + 1;
    final candidate = _extractCookpadRecipeImgSrcFromTag(tag);
    if (candidate != null) {
      return candidate;
    }
  }
  return null;
}

String? _extractCookpadRecipeImgSrcFromTag(String imgTag) {
  final srcMatch = _imgSrcAttrRegex.firstMatch(imgTag);
  if (srcMatch == null) {
    return null;
  }
  final rawSrc = srcMatch.group(1) ?? srcMatch.group(2) ?? srcMatch.group(3);
  if (rawSrc == null || rawSrc.trim().isEmpty) {
    return null;
  }
  final decoded = decodeHtmlEntities(rawSrc.trim());
  final uri = Uri.tryParse(decoded);
  if (uri == null) {
    return null;
  }
  final host = normalizeHostForComparison(uri.host);
  if (!(host == 'cpcdn.com' || host.endsWith('.cpcdn.com'))) {
    return null;
  }
  if (!uri.path.contains('/recipes/')) {
    return null;
  }
  return validateSafeImageUrl(decoded);
}
