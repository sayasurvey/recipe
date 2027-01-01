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
  });

  final String? title;
  final String? author;
  final String? bodyText;
  final String? thumbnailUrl;

  String toExtractionText() {
    final buffer = StringBuffer();
    if (title != null) {
      // ラベル偽装を防ぐため、単一行フィールド内の改行は空白に正規化する
      buffer.writeln('投稿タイトル: ${_collapseLineBreaks(title!)}');
    }
    if (author != null) {
      buffer.writeln('投稿者: ${_collapseLineBreaks(author!)}');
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

final RegExp _remixContextScriptRegex = RegExp(
  r'''<script\b[^>]*data-ttark\s*=\s*(?:"__remixContext"|'__remixContext'|__remixContext)[^>]*>([\s\S]*?)</script>''',
  caseSensitive: false,
);

/// Lemon8 の SSR ページに埋め込まれた汎用説明文（レシピ本文として無意味なため除外する）。
const Set<String> _genericDescriptions = {
  'Lemon8で投稿全体を表示',
};

String _collapseLineBreaks(String value) {
  return value.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
}

/// Lemon8 の投稿ページ HTML から [Lemon8PageInfo] を抽出する。
///
/// まず `__remixContext` の `$ArticleDetail+*` からノイズの少ない構造化データを取得し、
/// 取得できない項目は `<meta>` タグや通常 HTML 本文へフォールバックする。
Lemon8PageInfo extractLemon8PageInfo(
  String html, {
  Map<String, String>? metaMap,
}) {
  String? title;
  String? author;
  String? bodyText;
  String? thumbnailUrl;

  final articleDetail = _extractArticleDetailFromRemixContext(html);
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
      }
    }
    bodyText ??= nullableTrimmedText(articleDetail['shortContent']?.toString());

    final largeImage = articleDetail['largeImage'];
    if (largeImage is Map<String, dynamic>) {
      thumbnailUrl = validateSafeImageUrl(largeImage['url']?.toString());
    }
  }

  final resolvedMeta = metaMap ?? extractMetaContents(html);
  title ??= _cleanLemon8MetaTitle(resolvedMeta['og:title']);
  thumbnailUrl ??= extractPreviewImageUrlFromHtml(html, metaMap: resolvedMeta);

  if (bodyText == null) {
    final fallbackBody = extractCleanedBodyText(html);
    if (fallbackBody.isNotEmpty) {
      bodyText = fallbackBody;
    } else {
      final metaDesc =
          resolvedMeta['og:description'] ?? resolvedMeta['description'];
      if (metaDesc != null && !_genericDescriptions.contains(metaDesc.trim())) {
        bodyText = nullableTrimmedText(metaDesc);
      }
    }
  }

  return Lemon8PageInfo(
    title: title,
    author: author,
    bodyText: bodyText,
    thumbnailUrl: thumbnailUrl,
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

Map<String, dynamic>? _extractArticleDetailFromRemixContext(String html) {
  final match = _remixContextScriptRegex.firstMatch(html);
  if (match == null) {
    return null;
  }
  final rawScript = match.group(1)?.trim();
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

  for (final routeEntry in loaderData.values) {
    if (routeEntry is! Map<String, dynamic>) {
      continue;
    }
    for (final entry in routeEntry.entries) {
      if (entry.key.startsWith(r'$ArticleDetail+') &&
          entry.value is Map<String, dynamic>) {
        return entry.value as Map<String, dynamic>;
      }
    }
  }
  return null;
}

Map<String, dynamic>? _decodeRemixContextJson(String rawScript) {
  final candidates = <String>[rawScript];
  if (rawScript.contains('%')) {
    try {
      candidates.insert(0, Uri.decodeComponent(rawScript));
    } on ArgumentError {
      // 不正な % エスケープがある場合は生文字列のまま JSON デコードを試みる
    }
  }

  for (final candidate in candidates) {
    try {
      final decoded = jsonDecode(candidate);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
    } on FormatException {
      continue;
    }
  }
  return null;
}
