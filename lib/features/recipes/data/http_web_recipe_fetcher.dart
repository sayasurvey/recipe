import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/recipes/data/html_text_extractor.dart';
import 'package:recipe_pocket/features/recipes/data/json_ld_recipe_parser.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_parser.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_service.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_utils.dart';
import 'package:recipe_pocket/features/recipes/data/web_url_utils.dart';
import 'package:recipe_pocket/features/recipes/data/youtube_page_parser.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';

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

/// `dart:io` [HttpClient] を使った [WebRecipeFetcher] 実装。
///
/// コネクション再利用のため [HttpClient] インスタンスを保持する。
/// 利用終了時は [close] を呼び出してリソースを解放する。
class HttpWebRecipeFetcher implements WebRecipeFetcher {
  HttpWebRecipeFetcher({
    HttpClient Function()? httpClientFactory,
    Future<List<InternetAddress>> Function(String host)? hostLookup,
    this.fetchTimeout = AiConfig.webFetchTimeout,
  }) : _httpClientFactory = httpClientFactory ?? HttpClient.new,
       _hostLookup = hostLookup ?? InternetAddress.lookup;

  final HttpClient Function() _httpClientFactory;
  final Future<List<InternetAddress>> Function(String host) _hostLookup;
  final Duration fetchTimeout;
  HttpClient? _client;

  /// Isolate 起動オーバーヘッドを避けるため、この文字数以上の HTML のみ別 Isolate で解析する。
  static const int _isolateParseThresholdChars = 32 * 1024;

  static const String _userAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  static const Set<String> _allowedHtmlMimeTypes = {
    'text/html',
    'application/xhtml+xml',
    'application/json',
  };

  HttpClient _obtainClient(Duration timeout) {
    final client = _client ??= _httpClientFactory();
    client.connectionTimeout = timeout;
    return client;
  }

  /// 保持している [HttpClient] を閉じる。
  void close() {
    _client?.close(force: true);
    _client = null;
  }

  @override
  Future<FetchedWebRecipeData> fetchRecipePage(String rawInput) async {
    final validated = validateExternalRecipeUrl(rawInput);
    if (!validated.isValid) {
      throw WebRecipeExtractorFailure(
        validated.errorMessage!,
        code: validated.errorCode,
      );
    }

    final normalizedUrl = validated.normalizedUrl!;
    final uri = validated.uri!;
    final site = validated.site!;
    await _assertSafeExternalUri(
      uri,
      isRedirect: false,
      timeout: fetchTimeout,
    );

    if (site == SupportedRecipeSite.youtube) {
      return _fetchYouTubeRecipe(uri, normalizedUrl);
    }

    final html = await _getStringWithRedirects(
      uri,
      timeout: fetchTimeout,
      maxBytes: AiConfig.maxWebHtmlBytes,
    );

    // 巨大 HTML による UI ジャンクを防ぐため、閾値以上の場合のみバックグラウンド Isolate で解析する
    final parsed = html.length >= _isolateParseThresholdChars
        ? await Isolate.run(
            () => _parseWebHtml(html, normalizedUrl: normalizedUrl, site: site),
          )
        : _parseWebHtml(html, normalizedUrl: normalizedUrl, site: site);
    if (parsed == null) {
      throw const WebRecipeExtractorFailure(
        'ページからテキストを取得できませんでした。別のURLをお試しください。',
        code: 'empty_content',
      );
    }
    return parsed;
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

    final html = await _getStringWithRedirects(
      canonicalWatchUri,
      timeout: fetchTimeout,
      maxBytes: AiConfig.maxWebHtmlBytes,
    );
    var info = html.length >= _isolateParseThresholdChars
        ? await Isolate.run(
            () => extractYouTubePageInfo(html, videoId: videoId),
          )
        : extractYouTubePageInfo(html, videoId: videoId);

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
        maxBytes: AiConfig.maxYouTubeOEmbedBytes,
      );
      final map = tryDecodeJsonWithEntities(raw);
      if (map is! Map<String, dynamic>) {
        return null;
      }
      return YouTubePageInfo(
        title: nullableTrimmedText(map['title']?.toString()),
        author: nullableTrimmedText(map['author_name']?.toString()),
        thumbnailUrl: validateSafeImageUrl(map['thumbnail_url']?.toString()),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<RecipePhotoInput?> fetchReferenceImage(String imageUrl) async {
    final validUrl = validateSafeImageUrl(imageUrl);
    if (validUrl == null) {
      return null;
    }
    try {
      final bytes = await _getBytesWithRedirects(
        Uri.parse(validUrl),
        timeout: AiConfig.webImageFetchTimeout,
        maxBytes: AiConfig.maxUploadImageBytes - 1,
        accept: 'image/*',
        isValidContentType: (mime) => mime.startsWith('image/'),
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
        debugPrint(
          'fetchReferenceImage skipped (${redactUrlForLog(validUrl)}): $e',
        );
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
      accept: 'text/html,application/xhtml+xml,application/json;q=0.9',
      isValidContentType: _allowedHtmlMimeTypes.contains,
    );
    if (_looksLikeBinaryResponse(bytes)) {
      throw const WebRecipeExtractorFailure(
        '対応していないコンテンツ形式のため取得できませんでした。',
        code: 'unsupported_content_type',
      );
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  /// `Content-Type` 欠落時に任意バイナリがテキスト抽出へ流入するのを防ぐ簡易判定。
  static bool _looksLikeBinaryResponse(Uint8List bytes) {
    const sampleLimit = 4096;
    final len = bytes.length < sampleLimit ? bytes.length : sampleLimit;
    for (var i = 0; i < len; i++) {
      if (bytes[i] == 0x00) {
        return true;
      }
    }
    return false;
  }

  Future<void> _assertSafeExternalUri(
    Uri uri, {
    required bool isRedirect,
    required Duration timeout,
  }) async {
    if (uri.scheme != 'https') {
      throw WebRecipeExtractorFailure(
        isRedirect
            ? '安全でないリダイレクト先が検出されたため取得を中断しました。'
            : '安全のため https:// のURLを入力してください。',
        code: isRedirect ? 'invalid_redirect' : 'insecure_url',
      );
    }
    if (uri.hasPort && uri.port != 443) {
      throw WebRecipeExtractorFailure(
        isRedirect
            ? '安全でないリダイレクト先が検出されたため取得を中断しました。'
            : '標準ポート以外のURLにはアクセスできません。',
        code: isRedirect ? 'invalid_redirect' : 'blocked_port',
      );
    }
    if (uri.host.isEmpty || uri.userInfo.isNotEmpty || isBlockedHostOrIp(uri.host)) {
      throw WebRecipeExtractorFailure(
        isRedirect
            ? '安全でないリダイレクト先が検出されたため取得を中断しました。'
            : 'このURLにはアクセスできません。公開されているWebサイトのURLを入力してください。',
        code: isRedirect ? 'invalid_redirect' : 'blocked_host',
      );
    }

    // DNS リバインディング対策: IP リテラルでない場合は解決先 IP をすべて検証する。
    // NOTE: モバイルクライアント側通信のため、検証後と HttpClient.getUrl 内部の
    // 再解決の間（TOCTOU）は TLS SNI / Host 整合性維持を優先し、リスク受容の前提とする。
    var host = uri.host.trim().toLowerCase();
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    if (InternetAddress.tryParse(host) == null) {
      final addresses = await _hostLookup(host).timeout(timeout);
      if (addresses.isEmpty || addresses.any(isBlockedIpAddress)) {
        throw WebRecipeExtractorFailure(
          isRedirect
              ? '安全でないリダイレクト先が検出されたため取得を中断しました。'
              : 'このURLにはアクセスできません。公開されているWebサイトのURLを入力してください。',
          code: isRedirect ? 'invalid_redirect' : 'blocked_host',
        );
      }
    }
  }

  Future<Uint8List> _getBytesWithRedirects(
    Uri initialUri, {
    required Duration timeout,
    required int maxBytes,
    required String accept,
    required bool Function(String mimeType) isValidContentType,
  }) async {
    final client = _obtainClient(timeout);
    try {
      var currentUri = initialUri;
      for (var hop = 0; hop <= AiConfig.maxWebRedirects; hop++) {
        await _assertSafeExternalUri(
          currentUri,
          isRedirect: hop > 0,
          timeout: timeout,
        );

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
          try {
            currentUri = currentUri.resolve(location);
          } on FormatException {
            throw const WebRecipeExtractorFailure(
              'ページのリダイレクト先を確認できませんでした。',
              code: 'invalid_redirect',
            );
          }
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

        final contentType = response.headers.contentType?.mimeType
            .toLowerCase();
        if (contentType != null &&
            contentType.isNotEmpty &&
            !isValidContentType(contentType)) {
          await response.drain<void>();
          throw const WebRecipeExtractorFailure(
            '対応していないコンテンツ形式のため取得できませんでした。',
            code: 'unsupported_content_type',
          );
        }

        if (response.contentLength > maxBytes) {
          await response.drain<void>();
          throw const WebRecipeExtractorFailure(
            'ページサイズが大きすぎるため取得できませんでした。',
            code: 'response_too_large',
          );
        }

        final stopwatch = Stopwatch()..start();
        final builder = BytesBuilder(copy: false);
        Duration remainingTimeout() {
          final remaining = timeout - stopwatch.elapsed;
          if (remaining <= Duration.zero) {
            throw TimeoutException('Response body read exceeded total timeout');
          }
          return remaining;
        }

        await for (final chunk in response.timeout(remainingTimeout())) {
          remainingTimeout();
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
        kDebugMode
            ? '通信エラーが発生しました: ${e.message}'
            : '通信エラーが発生しました。URLを確認してください。',
        code: 'http_exception',
      );
    }
  }
}

/// Isolate で実行する HTML 解析トップレベル関数。
FetchedWebRecipeData? _parseWebHtml(
  String html, {
  required String normalizedUrl,
  required SupportedRecipeSite site,
}) {
  final metaMap = extractMetaContents(html);
  final jsonLd = parseJsonLdRecipeFromHtml(html, sourceUrl: normalizedUrl);
  if (jsonLd != null) {
    return FetchedWebRecipeData(
      sourceUrl: normalizedUrl,
      site: site,
      structuredRecipe: jsonLd.recipe,
      description: jsonLd.description,
      previewImageUrl:
          jsonLd.previewImageUrl ??
          extractPreviewImageUrlFromHtml(html, metaMap: metaMap),
      pageTitle: extractHtmlTitle(html, metaMap: metaMap),
    );
  }

  final cleanedText = extractCleanedBodyText(html);
  if (cleanedText.isEmpty) {
    return null;
  }

  final description = truncateNullableText(
    metaMap['og:description'] ?? metaMap['description'],
    AiConfig.maxDescriptionLength,
  );
  final previewImageUrl = extractPreviewImageUrlFromHtml(
    html,
    metaMap: metaMap,
  );
  final pageTitle = extractHtmlTitle(html, metaMap: metaMap);

  return FetchedWebRecipeData(
    sourceUrl: normalizedUrl,
    site: site,
    description: description,
    previewImageUrl: previewImageUrl,
    cleanedText: cleanedText,
    pageTitle: pageTitle,
  );
}
