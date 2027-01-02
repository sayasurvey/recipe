import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/recipes/data/cookpad_page_parser.dart';
import 'package:recipe_pocket/features/recipes/data/html_text_extractor.dart';
import 'package:recipe_pocket/features/recipes/data/json_ld_recipe_parser.dart';
import 'package:recipe_pocket/features/recipes/data/lemon8_page_parser.dart';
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

  static const Set<String> _supportedUtf8Charsets = {
    'utf-8',
    'utf8',
    'us-ascii',
    'ascii',
  };

  static final RegExp _metaCharsetRegex = RegExp(
    r'''<meta\b[^>]*\bcharset\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'/>;]+))''',
    caseSensitive: false,
  );

  static final RegExp _httpEquivContentTypeRegex = RegExp(
    r'''<meta\b[^>]*\bhttp-equiv\s*=\s*(?:"content-type"|'content-type'|content-type)[^>]*>''',
    caseSensitive: false,
  );

  static final RegExp _contentTypeCharsetRegex = RegExp(
    r'''\bcharset\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"';>]+))''',
    caseSensitive: false,
  );

  /// レスポンスバイト列のデコード済みデータ（文字コード検証用にヘッダー情報も保持する）。
  HttpClient _obtainClient(Duration timeout) {
    final client = _client ??= _httpClientFactory();
    // gzip / deflate 圧縮レスポンスを透過的に展開する前提。
    // 圧縮爆弾対策として、本文読み取り時に展開後サイズ（builder.length）で maxBytes を厳密に制限する。
    client.autoUncompress = true;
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
    // 同期の静的 URL 検証のみ先に行い、DNS 解決を含む検証は _getBytesWithRedirects 内に一本化する
    _assertSafeExternalUriSync(uri, isRedirect: false);

    if (site == SupportedRecipeSite.youtube) {
      return _fetchYouTubeRecipe(uri, normalizedUrl);
    }

    final fetched = await _getStringWithRedirects(
      uri,
      timeout: fetchTimeout,
      maxBytes: AiConfig.maxWebHtmlBytes,
    );
    final html = fetched.body;
    final resolvedSite = detectRecipeSite(fetched.finalUri);
    final lemon8ArticleId = resolvedSite == SupportedRecipeSite.lemon8
        ? extractLemon8ArticleId(fetched.finalUri)
        : null;

    // 巨大 HTML による UI ジャンクを防ぐため、閾値以上の場合のみバックグラウンド Isolate で解析する
    final parsed = html.length >= _isolateParseThresholdChars
        ? await Isolate.run(
            () => _parseWebHtml(
              html,
              normalizedUrl: normalizedUrl,
              site: resolvedSite,
              lemon8ArticleId: lemon8ArticleId,
            ),
          )
        : _parseWebHtml(
            html,
            normalizedUrl: normalizedUrl,
            site: resolvedSite,
            lemon8ArticleId: lemon8ArticleId,
          );
    if (parsed == null) {
      throw const WebRecipeExtractorFailure(
        'ページからテキストを取得できませんでした。別のURLをお試しください。',
        code: WebRecipeErrorCode.emptyContent,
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
        code: WebRecipeErrorCode.invalidYoutubeUrl,
      );
    }

    final canonicalWatchUri = Uri.https('www.youtube.com', '/watch', {
      'v': videoId,
      'hl': 'ja',
    });

    final fetched = await _getStringWithRedirects(
      canonicalWatchUri,
      timeout: fetchTimeout,
      maxBytes: AiConfig.maxWebHtmlBytes,
    );
    final html = fetched.body;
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
        code: WebRecipeErrorCode.youtubeEmpty,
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
      final fetched = await _getStringWithRedirects(
        oembedUri,
        timeout: AiConfig.webImageFetchTimeout,
        maxBytes: AiConfig.maxYouTubeOEmbedBytes,
      );
      final map = tryDecodeJsonWithEntities(fetched.body);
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
      final result = await _getBytesWithRedirects(
        Uri.parse(validUrl),
        timeout: AiConfig.webImageFetchTimeout,
        maxBytes: AiConfig.maxUploadImageBytes - 1,
        accept: 'image/*',
        isValidContentType: (mime) => mime.startsWith('image/'),
      );
      if (result.bytes.isEmpty) {
        return null;
      }
      final mime = detectImageMimeTypeFromBytes(result.bytes);
      if (mime == null) {
        return null;
      }
      return RecipePhotoInput(bytes: result.bytes, mimeType: mime);
    } catch (e) {
      if (kDebugMode) {
        debugPrint(
          'fetchReferenceImage skipped (${redactUrlForLog(validUrl)}): $e',
        );
      }
      return null;
    }
  }

  Future<({String body, Uri finalUri})> _getStringWithRedirects(
    Uri uri, {
    required Duration timeout,
    required int maxBytes,
  }) async {
    final result = await _getBytesWithRedirects(
      uri,
      timeout: timeout,
      maxBytes: maxBytes,
      accept: 'text/html,application/xhtml+xml,application/json;q=0.9',
      isValidContentType: _allowedHtmlMimeTypes.contains,
    );
    if (_looksLikeBinaryResponse(result.bytes)) {
      throw const WebRecipeExtractorFailure(
        '対応していないコンテンツ形式のため取得できませんでした。',
        code: WebRecipeErrorCode.unsupportedContentType,
      );
    }
    _assertSupportedCharset(
      headerCharset: result.charset,
      bytes: result.bytes,
    );
    return (
      body: utf8.decode(result.bytes, allowMalformed: true),
      finalUri: result.finalUri,
    );
  }

  /// `Content-Type` や HTML 先頭の `<meta charset>` が明示的に非 UTF-8 を指す場合はエラーとする。
  static void _assertSupportedCharset({
    required String? headerCharset,
    required Uint8List bytes,
  }) {
    final normalizedHeader = headerCharset?.trim().toLowerCase();
    if (normalizedHeader != null && normalizedHeader.isNotEmpty) {
      if (!_supportedUtf8Charsets.contains(normalizedHeader)) {
        throw WebRecipeExtractorFailure(
          'このページの文字コード（$normalizedHeader）は現在サポートされていません。別のページをお試しください。',
          code: WebRecipeErrorCode.unsupportedCharset,
        );
      }
      return;
    }

    // ヘッダーに charset がない場合は先頭 64KB（html_text_extractor と統一）から <meta charset> を確認する
    const metaScanLimit = 64 * 1024;
    final sampleLen = bytes.length < metaScanLimit
        ? bytes.length
        : metaScanLimit;
    if (sampleLen == 0) {
      return;
    }
    final headSnippet = latin1.decode(bytes.sublist(0, sampleLen));
    String? metaCharset;
    final directMatch = _metaCharsetRegex.firstMatch(headSnippet);
    if (directMatch != null) {
      metaCharset =
          directMatch.group(1) ?? directMatch.group(2) ?? directMatch.group(3);
    } else {
      final equivMatch = _httpEquivContentTypeRegex.firstMatch(headSnippet);
      if (equivMatch != null) {
        final ctMatch = _contentTypeCharsetRegex.firstMatch(
          equivMatch.group(0)!,
        );
        if (ctMatch != null) {
          metaCharset = ctMatch.group(1) ?? ctMatch.group(2) ?? ctMatch.group(3);
        }
      }
    }
    final normalizedMeta = metaCharset?.trim().toLowerCase();
    if (normalizedMeta != null &&
        normalizedMeta.isNotEmpty &&
        !_supportedUtf8Charsets.contains(normalizedMeta)) {
      throw WebRecipeExtractorFailure(
        'このページの文字コード（$normalizedMeta）は現在サポートされていません。別のページをお試しください。',
        code: WebRecipeErrorCode.unsupportedCharset,
      );
    }
  }

  /// `Content-Type` 欠落時に任意バイナリがテキスト抽出へ流入するのを防ぐ簡易判定。
  static bool _looksLikeBinaryResponse(Uint8List bytes) {
    const sampleLimit = 4096;
    final len = bytes.length < sampleLimit ? bytes.length : sampleLimit;
    if (len == 0) {
      return false;
    }
    var controlCount = 0;
    for (var i = 0; i < len; i++) {
      final b = bytes[i];
      if (b == 0x00) {
        return true;
      }
      // タブ(0x09)・改行(0x0A, 0x0D)・ISO-2022-JP エスケープ(0x1B)を除く制御文字を数える
      if ((b >= 0x01 && b <= 0x08) ||
          (b >= 0x0E && b <= 0x1A) ||
          (b >= 0x1C && b <= 0x1F)) {
        controlCount++;
      }
    }
    return controlCount * 100 > len * 15;
  }

  void _assertSafeExternalUriSync(Uri uri, {required bool isRedirect}) {
    if (uri.scheme != 'https') {
      throw WebRecipeExtractorFailure(
        isRedirect
            ? '安全でないリダイレクト先が検出されたため取得を中断しました。'
            : '安全のため https:// のURLを入力してください。',
        code: isRedirect
            ? WebRecipeErrorCode.invalidRedirect
            : WebRecipeErrorCode.insecureUrl,
      );
    }
    if (uri.hasPort && uri.port != 443) {
      throw WebRecipeExtractorFailure(
        isRedirect
            ? '安全でないリダイレクト先が検出されたため取得を中断しました。'
            : '標準ポート以外のURLにはアクセスできません。',
        code: isRedirect
            ? WebRecipeErrorCode.invalidRedirect
            : WebRecipeErrorCode.blockedPort,
      );
    }
    if (uri.host.isEmpty || uri.userInfo.isNotEmpty || isBlockedHostOrIp(uri.host)) {
      throw WebRecipeExtractorFailure(
        isRedirect
            ? '安全でないリダイレクト先が検出されたため取得を中断しました。'
            : 'このURLにはアクセスできません。公開されているWebサイトのURLを入力してください。',
        code: isRedirect
            ? WebRecipeErrorCode.invalidRedirect
            : WebRecipeErrorCode.blockedHost,
      );
    }
  }

  Future<void> _assertSafeExternalUri(
    Uri uri, {
    required bool isRedirect,
    required Duration timeout,
  }) async {
    _assertSafeExternalUriSync(uri, isRedirect: isRedirect);

    // DNS リバインディング対策: IP リテラルでない場合は解決先 IP をすべて検証する。
    // NOTE: モバイルクライアント側通信のため、検証後と HttpClient.getUrl 内部の
    // 再解決の間（TOCTOU）は TLS SNI / Host 整合性維持を優先し、リスク受容の前提とする。
    final host = normalizeHostForComparison(uri.host);
    if (InternetAddress.tryParse(host) == null) {
      final addresses = await _hostLookup(host).timeout(timeout);
      if (addresses.isEmpty || addresses.any(isBlockedIpAddress)) {
        throw WebRecipeExtractorFailure(
          isRedirect
              ? '安全でないリダイレクト先が検出されたため取得を中断しました。'
              : 'このURLにはアクセスできません。公開されているWebサイトのURLを入力してください。',
          code: isRedirect
              ? WebRecipeErrorCode.invalidRedirect
              : WebRecipeErrorCode.blockedHost,
        );
      }
    }
  }

  static Duration _remainingTimeout(Stopwatch stopwatch, Duration totalTimeout) {
    final remaining = totalTimeout - stopwatch.elapsed;
    if (remaining <= Duration.zero) {
      throw TimeoutException('Request exceeded total timeout budget');
    }
    return remaining;
  }

  /// 残り時間内にストリームを読み切る。
  ///
  /// `Stream.timeout` はチャンク間隔でリセットされるため、[Timer] で全体期限を監視し、
  /// 期限超過時は即座に購読をキャンセルして [TimeoutException] を発生させる。
  static Future<Uint8List> _readResponseBytes(
    HttpClientResponse response, {
    required int maxBytes,
    required Stopwatch stopwatch,
    required Duration totalTimeout,
  }) {
    final remaining = _remainingTimeout(stopwatch, totalTimeout);
    final completer = Completer<Uint8List>();
    final builder = BytesBuilder(copy: false);
    StreamSubscription<List<int>>? subscription;
    Timer? timer;

    void fail(Object error, StackTrace stackTrace) {
      if (completer.isCompleted) {
        return;
      }
      timer?.cancel();
      subscription?.cancel();
      completer.completeError(error, stackTrace);
    }

    timer = Timer(remaining, () {
      fail(
        TimeoutException('Response body read exceeded total timeout'),
        StackTrace.current,
      );
    });

    subscription = response.listen(
      (chunk) {
        if (completer.isCompleted) {
          return;
        }
        if (stopwatch.elapsed >= totalTimeout) {
          fail(
            TimeoutException('Response body read exceeded total timeout'),
            StackTrace.current,
          );
          return;
        }
        if (builder.length + chunk.length > maxBytes) {
          fail(
            const WebRecipeExtractorFailure(
              'ページサイズが大きすぎるため取得できませんでした。',
              code: WebRecipeErrorCode.responseTooLarge,
            ),
            StackTrace.current,
          );
          return;
        }
        builder.add(chunk);
      },
      onError: fail,
      onDone: () {
        if (completer.isCompleted) {
          return;
        }
        timer?.cancel();
        completer.complete(builder.takeBytes());
      },
      cancelOnError: true,
    );

    return completer.future;
  }

  /// エラー・サイズ超過・非対応形式のレスポンスボディを待たずに購読キャンセルで破棄する。
  static void _discardResponseBody(HttpClientResponse response) {
    final subscription = response.listen((_) {}, onError: (_) {});
    unawaited(subscription.cancel());
  }

  Future<({Uint8List bytes, String? charset, Uri finalUri})>
  _getBytesWithRedirects(
    Uri initialUri, {
    required Duration timeout,
    required int maxBytes,
    required String accept,
    required bool Function(String mimeType) isValidContentType,
  }) async {
    final stopwatch = Stopwatch()..start();
    final client = _obtainClient(timeout);
    try {
      var currentUri = initialUri;
      for (var hop = 0; hop <= AiConfig.maxWebRedirects; hop++) {
        await _assertSafeExternalUri(
          currentUri,
          isRedirect: hop > 0,
          timeout: _remainingTimeout(stopwatch, timeout),
        );

        final request = await client
            .getUrl(currentUri)
            .timeout(_remainingTimeout(stopwatch, timeout));
        request.followRedirects = false;
        request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
        request.headers.set(HttpHeaders.acceptHeader, accept);
        request.headers.set(
          HttpHeaders.acceptLanguageHeader,
          'ja,en-US;q=0.9,en;q=0.8',
        );

        final response = await request
            .close()
            .timeout(_remainingTimeout(stopwatch, timeout));

        if (response.isRedirect ||
            response.statusCode == HttpStatus.movedPermanently ||
            response.statusCode == HttpStatus.found ||
            response.statusCode == HttpStatus.seeOther ||
            response.statusCode == HttpStatus.temporaryRedirect ||
            response.statusCode == HttpStatus.permanentRedirect) {
          final location = response.headers.value(HttpHeaders.locationHeader);
          await response
              .drain<void>()
              .timeout(_remainingTimeout(stopwatch, timeout));
          if (location == null || location.isEmpty) {
            throw const WebRecipeExtractorFailure(
              'ページのリダイレクト先を確認できませんでした。',
              code: WebRecipeErrorCode.invalidRedirect,
            );
          }
          try {
            currentUri = currentUri.resolve(location);
          } on FormatException {
            throw const WebRecipeExtractorFailure(
              'ページのリダイレクト先を確認できませんでした。',
              code: WebRecipeErrorCode.invalidRedirect,
            );
          }
          continue;
        }

        if (response.statusCode < 200 || response.statusCode >= 300) {
          // エラー応答のボディを全受信（drain）すると帯域消費やタイムアウト待ちを招くため即座に破棄する
          _discardResponseBody(response);
          if (response.statusCode == 403 || response.statusCode == 429) {
            throw const WebRecipeExtractorFailure(
              'サイト側からアクセスが制限されました。時間をおくか、別の方法で登録してください。',
              code: WebRecipeErrorCode.accessDenied,
            );
          }
          if (response.statusCode == 404) {
            throw const WebRecipeExtractorFailure(
              'レシピページが見つかりませんでした（404）。URLを確認してください。',
              code: WebRecipeErrorCode.notFound,
            );
          }
          throw WebRecipeExtractorFailure(
            'ページの取得に失敗しました（HTTP ${response.statusCode}）。',
            code: WebRecipeErrorCode.httpError,
          );
        }

        final contentTypeHeader = response.headers.contentType;
        final contentType = contentTypeHeader?.mimeType.toLowerCase();
        if (contentType != null &&
            contentType.isNotEmpty &&
            !isValidContentType(contentType)) {
          _discardResponseBody(response);
          throw const WebRecipeExtractorFailure(
            '対応していないコンテンツ形式のため取得できませんでした。',
            code: WebRecipeErrorCode.unsupportedContentType,
          );
        }

        if (response.contentLength > maxBytes) {
          _discardResponseBody(response);
          throw const WebRecipeExtractorFailure(
            'ページサイズが大きすぎるため取得できませんでした。',
            code: WebRecipeErrorCode.responseTooLarge,
          );
        }

        final bytes = await _readResponseBytes(
          response,
          maxBytes: maxBytes,
          stopwatch: stopwatch,
          totalTimeout: timeout,
        );
        return (
          bytes: bytes,
          charset: contentTypeHeader?.charset,
          finalUri: currentUri,
        );
      }

      throw const WebRecipeExtractorFailure(
        'リダイレクト回数が上限を超えました。',
        code: WebRecipeErrorCode.tooManyRedirects,
      );
    } on WebRecipeExtractorFailure {
      rethrow;
    } on TimeoutException {
      throw const WebRecipeExtractorFailure(
        'ページの取得がタイムアウトしました。通信環境を確認して再試行してください。',
        code: WebRecipeErrorCode.timeout,
      );
    } on SocketException {
      throw const WebRecipeExtractorFailure(
        'ネットワークに接続できませんでした。通信環境を確認してください。',
        code: WebRecipeErrorCode.networkError,
      );
    } on HttpException catch (e) {
      throw WebRecipeExtractorFailure(
        kDebugMode
            ? '通信エラーが発生しました: ${e.message}'
            : '通信エラーが発生しました。URLを確認してください。',
        code: WebRecipeErrorCode.httpException,
      );
    }
  }
}

/// Isolate で実行する HTML 解析トップレベル関数。
FetchedWebRecipeData? _parseWebHtml(
  String html, {
  required String normalizedUrl,
  required SupportedRecipeSite site,
  String? lemon8ArticleId,
}) {
  final metaMap = extractMetaContents(html);
  if (site == SupportedRecipeSite.lemon8) {
    final info = extractLemon8PageInfo(
      html,
      metaMap: metaMap,
      articleId: lemon8ArticleId,
    );
    final text = info.toExtractionText();
    if (text.isEmpty) {
      return null;
    }
    return FetchedWebRecipeData(
      sourceUrl: normalizedUrl,
      site: site,
      description: truncateNullableText(
        info.isStructuredBody ? info.bodyText : info.metaDescription,
        AiConfig.maxDescriptionLength,
      ),
      previewImageUrl: info.thumbnailUrl,
      cleanedText: text,
      pageTitle: info.title ?? extractHtmlTitle(html, metaMap: metaMap),
    );
  }

  final jsonLd = parseJsonLdRecipeFromHtml(html, sourceUrl: normalizedUrl);
  if (jsonLd != null) {
    // 動的 OGP 生成画像（og-image.cookpad.com 等）を除外し、料理写真のみを採用する
    final jsonLdImage = isOgpGeneratorImageUrl(jsonLd.previewImageUrl)
        ? null
        : jsonLd.previewImageUrl;
    final previewImageUrl =
        jsonLdImage ??
        (site == SupportedRecipeSite.cookpad
            ? extractCookpadMainImageUrl(html)
            : null);
    return FetchedWebRecipeData(
      sourceUrl: normalizedUrl,
      site: site,
      structuredRecipe: jsonLd.recipe,
      description: jsonLd.description,
      previewImageUrl: previewImageUrl,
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
  final pageTitle = extractHtmlTitle(html, metaMap: metaMap);

  return FetchedWebRecipeData(
    sourceUrl: normalizedUrl,
    site: site,
    description: description,
    previewImageUrl: site == SupportedRecipeSite.cookpad
        ? extractCookpadMainImageUrl(html)
        : null,
    cleanedText: cleanedText,
    pageTitle: pageTitle,
  );
}
