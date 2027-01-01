import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/recipes/data/html_text_extractor.dart';
import 'package:recipe_pocket/features/recipes/data/json_ld_recipe_parser.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_parser.dart';
import 'package:recipe_pocket/features/recipes/data/web_url_utils.dart';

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
      // ラベル偽装を防ぐため、単一行フィールド内の改行は空白に正規化する
      buffer.writeln('動画タイトル: ${_collapseLineBreaks(title!)}');
    }
    if (author != null) {
      buffer.writeln('チャンネル: ${_collapseLineBreaks(author!)}');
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

String _collapseLineBreaks(String value) {
  return value.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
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
            thumbnailUrl = validateSafeImageUrl(last['url']?.toString());
          }
        }
      }
    }
  }

  final metaMap = extractMetaContents(html);
  title ??= metaMap['og:title'];
  description ??= metaMap['og:description'] ?? metaMap['description'];
  thumbnailUrl ??= validateSafeImageUrl(
    metaMap['og:image'] ?? metaMap['twitter:image'],
  );
  if (thumbnailUrl == null && isValidYouTubeVideoId(videoId)) {
    final safeVideoId = videoId!.trim();
    thumbnailUrl = validateSafeImageUrl(
      'https://i.ytimg.com/vi/$safeVideoId/hqdefault.jpg',
    );
  }

  return YouTubePageInfo(
    title: title,
    author: author,
    description: description,
    thumbnailUrl: thumbnailUrl,
  );
}

/// HTML 内の `var <marker> = {...}` や `window["..."] = {...}` / `window['...'] = {...}` 形式の
/// 埋め込み JSON オブジェクトを括弧対応で抽出する。
Map<String, dynamic>? extractEmbeddedJsonObject(String html, String marker) {
  final pattern = RegExp(
    '''(?:var\\s+|window\\[["'])?${RegExp.escape(marker)}(?:["']\\])?\\s*=\\s*\\{''',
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
        final decoded = tryDecodeJsonWithEntities(rawJson);
        return decoded is Map<String, dynamic> ? decoded : null;
      }
    }
  }
  return null;
}
