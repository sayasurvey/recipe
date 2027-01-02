import 'package:recipe_pocket/features/recipes/data/html_text_extractor.dart';
import 'package:recipe_pocket/features/recipes/data/web_url_utils.dart';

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
  final host = uri.host.toLowerCase();
  return host.startsWith('og-image.');
}

/// クックパッドの HTML からメイン料理写真 URL（`cpcdn.com/recipes/`）を抽出する。
///
/// JSON-LD の `image` には `og-image.cookpad.com`（横長 OGP 合成画像）が入っているため、
/// HTML コメント・`<script>`・`<style>` を除外した上で、実際のメイン写真 `<img>` 要素から
/// 安全な料理写真 URL を取り出す。
String? extractCookpadMainImageUrl(String html) {
  final sanitized = _stripCommentsAndScriptStyle(html);

  // 1. id="recipe_image" コンテナ配下のメイン <img> を優先
  final containerMatch = _recipeImageContainerRegex.firstMatch(sanitized);
  if (containerMatch != null) {
    final start = containerMatch.start;
    final end = (start + 4000).clamp(0, sanitized.length);
    final slice = sanitized.substring(start, end);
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
    final imgEnd = sanitized.indexOf('>', imgStart + 4);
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

/// HTML コメント・`<script>`・`<style>` の中身を取り除き、誤マッチを防ぐ。
String _stripCommentsAndScriptStyle(String html) {
  final lower = html.toLowerCase();
  final buffer = StringBuffer();
  var i = 0;
  while (i < html.length) {
    final lt = html.indexOf('<', i);
    if (lt == -1) {
      buffer.write(html.substring(i));
      break;
    }
    if (lt > i) {
      buffer.write(html.substring(i, lt));
    }
    if (lower.startsWith('<!--', lt)) {
      final end = lower.indexOf('-->', lt + 4);
      i = end == -1 ? html.length : end + 3;
      continue;
    }
    if (_matchesOpenTagName(lower, lt, 'script')) {
      final end = lower.indexOf('</script', lt + 7);
      if (end == -1) {
        break;
      }
      final closeGt = lower.indexOf('>', end + 8);
      i = closeGt == -1 ? html.length : closeGt + 1;
      continue;
    }
    if (_matchesOpenTagName(lower, lt, 'style')) {
      final end = lower.indexOf('</style', lt + 6);
      if (end == -1) {
        break;
      }
      final closeGt = lower.indexOf('>', end + 7);
      i = closeGt == -1 ? html.length : closeGt + 1;
      continue;
    }
    buffer.writeCharCode(0x3C); // '<'
    i = lt + 1;
  }
  return buffer.toString();
}

bool _matchesOpenTagName(String lowerHtml, int ltIndex, String tagName) {
  final start = ltIndex + 1;
  if (!lowerHtml.startsWith(tagName, start)) {
    return false;
  }
  final afterIndex = start + tagName.length;
  if (afterIndex >= lowerHtml.length) {
    return false;
  }
  final code = lowerHtml.codeUnitAt(afterIndex);
  return code == 0x20 ||
      code == 0x09 ||
      code == 0x0A ||
      code == 0x0D ||
      code == 0x3E || // '>'
      code == 0x2F; // '/'
}

int _findNextImgTagStart(String html, int fromIndex) {
  var pos = fromIndex;
  while (pos < html.length) {
    final lt = html.indexOf('<', pos);
    if (lt == -1 || lt + 4 >= html.length) {
      return -1;
    }
    final c1 = html.codeUnitAt(lt + 1) | 0x20; // toLower
    final c2 = html.codeUnitAt(lt + 2) | 0x20;
    final c3 = html.codeUnitAt(lt + 3) | 0x20;
    final c4 = html.codeUnitAt(lt + 4);
    if (c1 == 0x69 && // 'i'
        c2 == 0x6D && // 'm'
        c3 == 0x67 && // 'g'
        (c4 == 0x20 ||
            c4 == 0x09 ||
            c4 == 0x0A ||
            c4 == 0x0D ||
            c4 == 0x2F ||
            c4 == 0x3E)) {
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
    final imgEnd = htmlSlice.indexOf('>', imgStart + 4);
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
  final host = uri.host.toLowerCase();
  if (!(host == 'cpcdn.com' || host.endsWith('.cpcdn.com'))) {
    return null;
  }
  if (!uri.path.contains('/recipes/')) {
    return null;
  }
  return validateSafeImageUrl(decoded);
}
