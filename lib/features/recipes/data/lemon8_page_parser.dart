import 'dart:convert';

import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/recipes/data/html_text_extractor.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_parser.dart';
import 'package:recipe_pocket/features/recipes/data/web_url_utils.dart';

/// Lemon8 投稿ページ HTML からタイトル・投稿者名・本文・カバー画像 URL を抽出する。
class Lemon8PageInfo {
  const Lemon8PageInfo({
    this.title,
    this.author,
    this.bodyText,
    this.thumbnailUrl,
    this.metaDescription,
    this.isStructuredBody = true,
  });

  /// 単一行メタ情報（タイトル・投稿者名）の最大文字数。
  /// 長大な値で [AiConfig.maxWebContentChars] が消費され本文が欠落するのを防ぐ。
  static const int maxSingleLineFieldChars = 200;

  final String? title;
  final String? author;
  final String? bodyText;
  final String? thumbnailUrl;

  /// 汎用定型文を除外済みの `og:description` / `description`。
  final String? metaDescription;

  /// [bodyText] が `__remixContext` の構造化データ由来かどうか。
  /// `false` の場合（HTML 全文フォールバック由来）は画像生成用 description への混入を避ける。
  final bool isStructuredBody;

  String toExtractionText() {
    final buffer = StringBuffer();
    if (title != null) {
      // ラベル偽装と枠消費を防ぐため、単一行フィールド内の改行正規化と長さ制限を行う
      final normalizedTitle = truncateText(
        collapseLineBreaks(title!),
        maxSingleLineFieldChars,
      );
      if (normalizedTitle.isNotEmpty) {
        buffer.writeln('投稿タイトル: $normalizedTitle');
      }
    }
    if (author != null) {
      final normalizedAuthor = truncateText(
        collapseLineBreaks(author!),
        maxSingleLineFieldChars,
      );
      if (normalizedAuthor.isNotEmpty) {
        buffer.writeln('投稿者: $normalizedAuthor');
      }
    }
    if (bodyText != null && bodyText!.trim().isNotEmpty) {
      buffer
        ..writeln('本文:')
        ..writeln(bodyText!.trim());
    }
    return truncateText(
      buffer.toString().trim(),
      AiConfig.maxWebContentChars,
    );
  }
}

/// Lemon8 の SSR ページに埋め込まれた汎用説明文（レシピ本文として無意味なため除外する）。
const Set<String> _genericDescriptions = {
  'Lemon8で投稿全体を表示',
};

final RegExp _articleIdPattern = RegExp(r'^\d{6,30}$');
final RegExp _dataTtarkAttrRegex = RegExp(
  r'''\bdata-ttark\s*=\s*(?:"__remixContext"|'__remixContext'|__remixContext)(?=[\s/>])''',
  caseSensitive: false,
);

/// Lemon8 投稿 URL から記事 ID（パス末尾の数値 ID）を抽出する。
String? extractLemon8ArticleId(Uri uri) {
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  for (final segment in segments.reversed) {
    if (_articleIdPattern.hasMatch(segment)) {
      return segment;
    }
  }
  return null;
}

/// Lemon8 の投稿ページ HTML から [Lemon8PageInfo] を抽出する。
///
/// まず `__remixContext` の `$ArticleDetail+*` からノイズの少ない構造化データを取得し、
/// 取得できない項目は `<meta>` タグや通常 HTML 本文へフォールバックする。
/// NOTE: `data-ttark="__remixContext"` および `state.loaderData.*.$ArticleDetail+*` は
/// Lemon8 側の非公開 SSR 構造に依存するため、仕様変更時はフォールバック経路で継続する。
Lemon8PageInfo extractLemon8PageInfo(
  String html, {
  Map<String, String>? metaMap,
  String? articleId,
}) {
  String? title;
  String? author;
  String? bodyText;
  String? thumbnailUrl;
  var isStructuredBody = false;

  final articleDetail = _extractArticleDetailFromRemixContext(
    html,
    articleId: articleId,
  );
  if (articleDetail != null) {
    title = nullableTrimmedText(articleDetail['title']?.toString());

    final authorMap = articleDetail['author'];
    if (authorMap is Map<String, dynamic>) {
      author = nullableTrimmedText(authorMap['nickName']?.toString());
    }

    final rawContent = articleDetail['content']?.toString();
    if (rawContent != null && rawContent.trim().isNotEmpty) {
      final cleaned = extractCleanedBodyText(rawContent);
      if (cleaned.isNotEmpty) {
        bodyText = cleaned;
        isStructuredBody = true;
      }
    }
    if (bodyText == null) {
      final shortContent = nullableTrimmedText(
        articleDetail['shortContent']?.toString(),
      );
      if (shortContent != null) {
        bodyText = shortContent;
        isStructuredBody = true;
      }
    }

    final largeImage = articleDetail['largeImage'];
    if (largeImage is Map<String, dynamic>) {
      thumbnailUrl = validateSafeImageUrl(largeImage['url']?.toString());
    }
  }

  final resolvedMeta = metaMap ?? extractMetaContents(html);
  title ??= _cleanLemon8MetaTitle(resolvedMeta['og:title']);
  thumbnailUrl ??= extractPreviewImageUrlFromHtml(html, metaMap: resolvedMeta);

  final rawMetaDesc =
      resolvedMeta['og:description'] ?? resolvedMeta['description'];
  final metaDescription =
      rawMetaDesc != null && !_genericDescriptions.contains(rawMetaDesc.trim())
      ? nullableTrimmedText(rawMetaDesc)
      : null;

  if (bodyText == null) {
    if (articleDetail != null) {
      // __remixContext を持つ巨大 SSR HTML を全文走査するとコストが高く UI ノイズも混ざるため、
      // 構造化データが存在する場合の本文欠損は汎用でない meta description のみ採用する。
      if (metaDescription != null) {
        bodyText = metaDescription;
      }
    } else {
      final fallbackBody = extractCleanedBodyText(html);
      if (fallbackBody.isNotEmpty) {
        bodyText = fallbackBody;
      } else if (metaDescription != null) {
        bodyText = metaDescription;
      }
    }
  }

  return Lemon8PageInfo(
    title: title,
    author: author,
    bodyText: bodyText,
    thumbnailUrl: thumbnailUrl,
    metaDescription: metaDescription,
    isStructuredBody: isStructuredBody,
  );
}

/// `og:title`（例: `Lemon8 · タイトル · @投稿者`）から不要な接頭・接尾辞を簡易除去する。
String? _cleanLemon8MetaTitle(String? rawTitle) {
  final trimmed = nullableTrimmedText(rawTitle);
  if (trimmed == null) {
    return null;
  }
  var result = trimmed;
  if (result.startsWith('Lemon8 · ')) {
    result = result.substring('Lemon8 · '.length);
  }
  final authorSep = result.lastIndexOf(' · @');
  if (authorSep > 0) {
    result = result.substring(0, authorSep);
  }
  return nullableTrimmedText(result);
}

/// ReDoS 回避のため線形時間の文字列検索で `<script ... data-ttark="__remixContext">` 本文を抽出する。
String? _extractRemixContextScriptBody(String html) {
  final lowerHtml = html.toLowerCase();
  var searchFrom = 0;

  while (searchFrom < lowerHtml.length) {
    final scriptStart = lowerHtml.indexOf('<script', searchFrom);
    if (scriptStart == -1) {
      return null;
    }
    final afterScript = scriptStart + 7;
    if (afterScript < lowerHtml.length) {
      final nextCode = lowerHtml.codeUnitAt(afterScript);
      // <scripting> 等の別タグを除外する
      final isBoundary =
          nextCode == 0x20 ||
          nextCode == 0x09 ||
          nextCode == 0x0A ||
          nextCode == 0x0D ||
          nextCode == 0x3E; // '>'
      if (!isBoundary) {
        searchFrom = afterScript;
        continue;
      }
    }

    final tagEnd = lowerHtml.indexOf('>', afterScript);
    if (tagEnd == -1) {
      return null;
    }

    final closeScript = lowerHtml.indexOf('</script', tagEnd + 1);
    if (closeScript == -1) {
      return null;
    }
    final closeEnd = lowerHtml.indexOf('>', closeScript + 8);
    if (closeEnd == -1) {
      return null;
    }

    final openTag = html.substring(afterScript, tagEnd + 1);
    if (_dataTtarkAttrRegex.hasMatch(openTag)) {
      return html.substring(tagEnd + 1, closeScript);
    }

    searchFrom = closeEnd + 1;
  }
  return null;
}

Map<String, dynamic>? _extractArticleDetailFromRemixContext(
  String html, {
  String? articleId,
}) {
  final rawScript = _extractRemixContextScriptBody(html)?.trim();
  if (rawScript == null || rawScript.isEmpty) {
    return null;
  }

  final decodedContext = _decodeRemixContextJson(rawScript);
  if (decodedContext == null) {
    return null;
  }

  final state = decodedContext['state'];
  if (state is! Map<String, dynamic>) {
    return null;
  }
  final loaderData = state['loaderData'];
  if (loaderData is! Map<String, dynamic>) {
    return null;
  }

  final targetKey = articleId != null ? '\$ArticleDetail+$articleId' : null;
  Map<String, dynamic>? firstFallback;

  for (final routeEntry in loaderData.values) {
    if (routeEntry is! Map<String, dynamic>) {
      continue;
    }
    if (targetKey != null) {
      final exact = routeEntry[targetKey];
      if (exact is Map<String, dynamic>) {
        return exact;
      }
    }
    if (firstFallback == null) {
      for (final entry in routeEntry.entries) {
        if (entry.key.startsWith(r'$ArticleDetail+') &&
            entry.value is Map<String, dynamic>) {
          firstFallback = entry.value as Map<String, dynamic>;
          break;
        }
      }
    }
  }
  return firstFallback;
}

Map<String, dynamic>? _decodeRemixContextJson(String rawScript) {
  // 先頭が '{' の生 JSON を先に判定し、本文中の '%' による不要な Uri.decodeComponent 実行と
  // デコード前後文字列の同時メモリ保持を避ける。
  if (rawScript.startsWith('{')) {
    return _tryDecodeJsonMap(rawScript);
  }
  if (rawScript.contains('%')) {
    try {
      final decodedScript = Uri.decodeComponent(rawScript);
      return _tryDecodeJsonMap(decodedScript);
    } on ArgumentError {
      // 不正な % エスケープがある場合は null を返す
      return null;
    }
  }
  return _tryDecodeJsonMap(rawScript);
}

Map<String, dynamic>? _tryDecodeJsonMap(String raw) {
  try {
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> ? decoded : null;
  } on FormatException {
    return null;
  }
}
