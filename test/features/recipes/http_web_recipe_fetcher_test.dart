import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/recipes/data/web_recipe_extractor.dart';

final Uint8List _tinyPngBytes = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

class _FakeHttpHeaders extends Fake implements HttpHeaders {
  final Map<String, String> _values = {};
  ContentType? _contentType;

  @override
  set contentType(ContentType? value) => _contentType = value;

  @override
  ContentType? get contentType => _contentType;

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _values[name.toLowerCase()] = value.toString();
  }

  @override
  String? value(String name) => _values[name.toLowerCase()];
}

class _FakeHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _FakeHttpClientResponse({
    required this.statusCode,
    List<int> bodyBytes = const [],
    String? contentType,
    String? location,
    int? contentLength,
    this.chunks,
  }) : _bodyBytes = bodyBytes,
       _contentLength = contentLength ?? bodyBytes.length,
       headers = _FakeHttpHeaders() {
    if (contentType != null) {
      headers.contentType = ContentType.parse(contentType);
    }
    if (location != null) {
      headers.set(HttpHeaders.locationHeader, location);
    }
  }

  @override
  final int statusCode;

  @override
  final _FakeHttpHeaders headers;

  final List<int> _bodyBytes;
  final List<List<int>>? chunks;
  final int _contentLength;
  bool drained = false;

  @override
  int get contentLength => _contentLength;

  @override
  bool get isRedirect =>
      statusCode == HttpStatus.movedPermanently ||
      statusCode == HttpStatus.found ||
      statusCode == HttpStatus.seeOther ||
      statusCode == HttpStatus.temporaryRedirect ||
      statusCode == HttpStatus.permanentRedirect;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final data = chunks ?? (_bodyBytes.isEmpty ? const [] : [_bodyBytes]);
    return Stream<List<int>>.fromIterable(data).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  Future<E> drain<E>([E? futureValue]) async {
    drained = true;
    return futureValue as E;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientRequest extends Fake implements HttpClientRequest {
  _FakeHttpClientRequest(this._responseFactory);

  final Future<HttpClientResponse> Function() _responseFactory;

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  bool followRedirects = true;

  @override
  Future<HttpClientResponse> close() => _responseFactory();
}

typedef _RequestHandler = Future<HttpClientResponse> Function(Uri uri);

class _FakeHttpClient extends Fake implements HttpClient {
  _FakeHttpClient(this._handler);

  final _RequestHandler _handler;
  final List<Uri> requestedUris = [];
  bool closed = false;

  @override
  bool autoUncompress = true;

  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    requestedUris.add(url);
    return _FakeHttpClientRequest(() => _handler(url));
  }

  @override
  void close({bool force = false}) {
    closed = true;
  }
}

Future<List<InternetAddress>> _publicHostLookup(String host) async => [
  InternetAddress('93.184.216.34'),
];

HttpWebRecipeFetcher _createFetcher(
  _FakeHttpClient client, {
  Future<List<InternetAddress>> Function(String host)? hostLookup,
  Duration fetchTimeout = AiConfig.webFetchTimeout,
}) {
  return HttpWebRecipeFetcher(
    httpClientFactory: () => client,
    hostLookup: hostLookup ?? _publicHostLookup,
    fetchTimeout: fetchTimeout,
  );
}

void main() {
  group('HttpWebRecipeFetcher', () {
    test('301/302 相対リダイレクトを追従して HTML を取得する', () async {
      final client = _FakeHttpClient((uri) async {
        if (uri.path == '/old') {
          return _FakeHttpClientResponse(
            statusCode: HttpStatus.movedPermanently,
            location: '/new',
          );
        }
        return _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html; charset=utf-8',
          bodyBytes: utf8.encode('<html><body><h1>肉じゃが</h1><p>じゃがいも 3個</p></body></html>'),
        );
      });

      final fetcher = _createFetcher(client);
      final data = await fetcher.fetchRecipePage('https://example.com/old');

      expect(client.requestedUris, hasLength(2));
      expect(client.requestedUris.last.toString(), 'https://example.com/new');
      expect(data.cleanedText, contains('肉じゃが'));
      fetcher.close();
      expect(client.closed, isTrue);
    });

    test('リダイレクト上限超過時は too_many_redirects を投げる', () async {
      final client = _FakeHttpClient(
        (uri) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.found,
          location: '/loop',
        ),
      );
      final fetcher = _createFetcher(client);

      await expectLater(
        fetcher.fetchRecipePage('https://example.com/start'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            'too_many_redirects',
          ),
        ),
      );
      expect(client.requestedUris.length, AiConfig.maxWebRedirects + 1);
    });

    test('非 HTTPS スキームやプライベート IP への入力・リダイレクトを拒否する', () async {
      final client = _FakeHttpClient((uri) async {
        if (uri.host == 'public.example.com') {
          return _FakeHttpClientResponse(
            statusCode: HttpStatus.found,
            location: 'https://192.168.1.1/admin',
          );
        }
        return _FakeHttpClientResponse(
          statusCode: HttpStatus.found,
          location: 'http://example.com/plain',
        );
      });
      final fetcher = _createFetcher(client);

      await expectLater(
        fetcher.fetchRecipePage('http://example.com/recipe'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            'insecure_url',
          ),
        ),
      );
      await expectLater(
        fetcher.fetchRecipePage('https://localhost/secret'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            'blocked_host',
          ),
        ),
      );
      await expectLater(
        fetcher.fetchRecipePage('https://127.0.0.1/secret'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            'blocked_host',
          ),
        ),
      );
      await expectLater(
        fetcher.fetchRecipePage('https://169.254.169.254/latest/meta-data/'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            'blocked_host',
          ),
        ),
      );
      await expectLater(
        fetcher.fetchRecipePage('https://[::1]/secret'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            'blocked_host',
          ),
        ),
      );
      await expectLater(
        fetcher.fetchRecipePage('https://public.example.com/redirect'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            'invalid_redirect',
          ),
        ),
      );
      await expectLater(
        fetcher.fetchRecipePage('https://downgrade.example.com/redirect'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            'invalid_redirect',
          ),
        ),
      );
    });

    test('HTTP 403 / 429 / 404 / 500 を適切なエラーコードに変換する', () async {
      final cases = <(int, String)>[
        (403, 'access_denied'),
        (429, 'access_denied'),
        (404, 'not_found'),
        (500, 'http_error'),
      ];
      for (final (status, expectedCode) in cases) {
        final client = _FakeHttpClient(
          (_) async => _FakeHttpClientResponse(statusCode: status),
        );
        final fetcher = _createFetcher(client);
        await expectLater(
          fetcher.fetchRecipePage('https://example.com/r/$status'),
          throwsA(
            isA<WebRecipeExtractorFailure>().having(
              (e) => e.code,
              'code',
              expectedCode,
            ),
          ),
        );
      }
    });

    test('TimeoutException / SocketException / HttpException を変換する', () async {
      final cases = <(Object, String)>[
        (TimeoutException('timeout'), 'timeout'),
        (const SocketException('offline'), 'network_error'),
        (const HttpException('bad response'), 'http_exception'),
      ];
      for (final (error, expectedCode) in cases) {
        final client = _FakeHttpClient((_) async => throw error);
        final fetcher = _createFetcher(client);
        await expectLater(
          fetcher.fetchRecipePage('https://example.com/error'),
          throwsA(
            isA<WebRecipeExtractorFailure>().having(
              (e) => e.code,
              'code',
              expectedCode,
            ),
          ),
        );
      }
    });

    test('Content-Type が非対応形式の場合は早期に拒否する', () async {
      final response = _FakeHttpClientResponse(
        statusCode: HttpStatus.ok,
        contentType: 'application/pdf',
        bodyBytes: [1, 2, 3],
      );
      final client = _FakeHttpClient((_) async => response);
      final fetcher = _createFetcher(client);

      await expectLater(
        fetcher.fetchRecipePage('https://example.com/file.pdf'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            'unsupported_content_type',
          ),
        ),
      );
      expect(response.drained, isFalse);
    });

    test('Content-Length 超過時はストリームを読まず response_too_large を投げる', () async {
      final response = _FakeHttpClientResponse(
        statusCode: HttpStatus.ok,
        contentType: 'text/html',
        contentLength: AiConfig.maxWebHtmlBytes + 1,
      );
      final client = _FakeHttpClient((_) async => response);
      final fetcher = _createFetcher(client);

      await expectLater(
        fetcher.fetchRecipePage('https://example.com/huge'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            'response_too_large',
          ),
        ),
      );
      expect(response.drained, isFalse);
    });

    test('チャンク受信中に上限超過した場合も response_too_large を投げる', () async {
      final chunk = List<int>.filled((AiConfig.maxWebHtmlBytes ~/ 2) + 10, 65);
      final response = _FakeHttpClientResponse(
        statusCode: HttpStatus.ok,
        contentType: 'text/html',
        contentLength: -1,
        chunks: [chunk, chunk],
      );
      final client = _FakeHttpClient((_) async => response);
      final fetcher = _createFetcher(client);

      await expectLater(
        fetcher.fetchRecipePage('https://example.com/stream-huge'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            'response_too_large',
          ),
        ),
      );
    });

    test('fetchReferenceImage は安全な画像のみ返し、http・非画像・空・サイズ超過を null にする', () async {
      final okClient = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'image/png',
          bodyBytes: _tinyPngBytes,
        ),
      );
      final okFetcher = _createFetcher(okClient);
      final image = await okFetcher.fetchReferenceImage(
        'https://img.example.com/dish.png',
      );
      expect(image, isNotNull);
      expect(image!.mimeType, 'image/png');
      expect(image.bytes, _tinyPngBytes);

      // http は拒否
      expect(
        await okFetcher.fetchReferenceImage('http://img.example.com/dish.png'),
        isNull,
      );

      // 非画像 Content-Type は拒否
      final pdfClient = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html',
          bodyBytes: _tinyPngBytes,
        ),
      );
      expect(
        await _createFetcher(pdfClient).fetchReferenceImage(
          'https://img.example.com/not-image',
        ),
        isNull,
      );

      // マジックバイト不正は拒否
      final fakeImgClient = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'image/png',
          bodyBytes: utf8.encode('not a real image'),
        ),
      );
      expect(
        await _createFetcher(fakeImgClient).fetchReferenceImage(
          'https://img.example.com/fake.png',
        ),
        isNull,
      );

      // 空レスポンスは拒否
      final emptyClient = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'image/png',
          bodyBytes: const [],
        ),
      );
      expect(
        await _createFetcher(emptyClient).fetchReferenceImage(
          'https://img.example.com/empty.png',
        ),
        isNull,
      );

      // サイズ超過は拒否
      final tooLargeClient = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'image/png',
          contentLength: AiConfig.maxUploadImageBytes,
        ),
      );
      expect(
        await _createFetcher(tooLargeClient).fetchReferenceImage(
          'https://img.example.com/huge.png',
        ),
        isNull,
      );

      // リダイレクト先がプライベート IP の場合は拒否
      final ssrfRedirectClient = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.found,
          location: 'https://192.168.1.1/secret.png',
        ),
      );
      expect(
        await _createFetcher(ssrfRedirectClient).fetchReferenceImage(
          'https://img.example.com/redirect.png',
        ),
        isNull,
      );
    });

    test('DNS 解決でプライベート IP が返るドメインを拒否する', () async {
      final client = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html',
          bodyBytes: utf8.encode('<p>secret</p>'),
        ),
      );
      final fetcher = _createFetcher(
        client,
        hostLookup: (_) async => [InternetAddress('10.0.0.5')],
      );
      await expectLater(
        fetcher.fetchRecipePage('https://rebind.example.com/secret'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            'blocked_host',
          ),
        ),
      );
      expect(client.requestedUris, isEmpty);
    });

    test('リダイレクト応答の Location が欠損・空・不正 URI の場合は invalid_redirect を投げる', () async {
      for (final location in [null, '', 'https://[::invalid']) {
        final client = _FakeHttpClient(
          (_) async => _FakeHttpClientResponse(
            statusCode: HttpStatus.found,
            location: location,
          ),
        );
        final fetcher = _createFetcher(client);
        await expectLater(
          fetcher.fetchRecipePage('https://example.com/bad-redirect'),
          throwsA(
            isA<WebRecipeExtractorFailure>().having(
              (e) => e.code,
              'code',
              'invalid_redirect',
            ),
          ),
        );
      }
    });

    test('Content-Type ヘッダー未指定でも本文を取得できる', () async {
      final client = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          bodyBytes: utf8.encode('<html><body><p>味噌汁</p></body></html>'),
        ),
      );
      final fetcher = _createFetcher(client);
      final data = await fetcher.fetchRecipePage('https://example.com/no-ct');
      expect(data.cleanedText, contains('味噌汁'));
    });

    test('YouTube ページでタイトル欠損時に oEmbed へフォールバックする', () async {
      final client = _FakeHttpClient((uri) async {
        if (uri.path == '/oembed') {
          return _FakeHttpClientResponse(
            statusCode: HttpStatus.ok,
            contentType: 'application/json',
            bodyBytes: utf8.encode(
              jsonEncode({
                'title': 'oEmbedタイトル',
                'author_name': 'テストチャンネル',
                'thumbnail_url': 'https://i.ytimg.com/vi/AbCdEf12345/hqdefault.jpg',
              }),
            ),
          );
        }
        return _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html',
          bodyBytes: utf8.encode('<html><body></body></html>'),
        );
      });

      final fetcher = _createFetcher(client);
      final data = await fetcher.fetchRecipePage(
        'https://www.youtube.com/watch?v=AbCdEf12345',
      );
      expect(data.site, SupportedRecipeSite.youtube);
      expect(data.pageTitle, 'oEmbedタイトル');
      expect(data.cleanedText, contains('テストチャンネル'));
      expect(
        data.previewImageUrl,
        'https://i.ytimg.com/vi/AbCdEf12345/hqdefault.jpg',
      );
    });

    test('同一 HttpWebRecipeFetcher インスタンス内で HttpClient を再利用する', () async {
      var createCount = 0;
      final client = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html',
          bodyBytes: utf8.encode('<p>カレー</p>'),
        ),
      );
      final fetcher = HttpWebRecipeFetcher(
        httpClientFactory: () {
          createCount++;
          return client;
        },
        hostLookup: _publicHostLookup,
      );
      await fetcher.fetchRecipePage('https://example.com/1');
      await fetcher.fetchRecipePage('https://example.com/2');
      expect(createCount, 1);
      fetcher.close();
      expect(client.closed, isTrue);
    });

    test('32KB以上の通常HTMLおよびYouTube HTMLを Isolate.run 経路で解析できる', () async {
      final padding = '<!-- ${'a' * (34 * 1024)} -->';
      final htmlClient = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html; charset=utf-8',
          bodyBytes: utf8.encode(
            '<html><head><title>大容量テストレシピ</title></head><body>$padding<p>玉ねぎ 1個</p></body></html>',
          ),
        ),
      );
      final htmlData = await _createFetcher(htmlClient).fetchRecipePage(
        'https://example.com/large-html',
      );
      expect(htmlData.pageTitle, '大容量テストレシピ');
      expect(htmlData.cleanedText, contains('玉ねぎ 1個'));

      final ytClient = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html; charset=utf-8',
          bodyBytes: utf8.encode(
            '<html><head></head><body>$padding'
            '<script>var ytInitialPlayerResponse = {"videoDetails":{"title":"大容量YouTube料理","author":"料理人","shortDescription":"にんじん 1本"}};</script>'
            '</body></html>',
          ),
        ),
      );
      final ytData = await _createFetcher(ytClient).fetchRecipePage(
        'https://www.youtube.com/watch?v=AbCdEf12345',
      );
      expect(ytData.site, SupportedRecipeSite.youtube);
      expect(ytData.pageTitle, '大容量YouTube料理');
      expect(ytData.cleanedText, contains('にんじん 1本'));
    });

    test('303 / 307 / 308 リダイレクトを追従して取得できる', () async {
      for (final statusCode in [
        HttpStatus.seeOther,
        HttpStatus.temporaryRedirect,
        HttpStatus.permanentRedirect,
      ]) {
        final client = _FakeHttpClient((uri) async {
          if (uri.path == '/redirect') {
            return _FakeHttpClientResponse(
              statusCode: statusCode,
              location: '/target',
            );
          }
          return _FakeHttpClientResponse(
            statusCode: HttpStatus.ok,
            contentType: 'text/html; charset=utf-8',
            bodyBytes: utf8.encode('<p>status-$statusCode</p>'),
          );
        });
        final data = await _createFetcher(client).fetchRecipePage(
          'https://example.com/redirect',
        );
        expect(data.cleanedText, contains('status-$statusCode'));
      }
    });

    test('Content-Type 未指定かつ先頭に NUL バイトを含むバイナリ応答を拒否する', () async {
      final client = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          bodyBytes: [0x25, 0x50, 0x44, 0x46, 0x00, 0x01, 0x02],
        ),
      );
      await expectLater(
        _createFetcher(client).fetchRecipePage('https://example.com/binary'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            'unsupported_content_type',
          ),
        ),
      );
    });

    test('非標準ポート（:8443）へのアクセスを拒否する', () async {
      final client = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html',
          bodyBytes: utf8.encode('<p>secret</p>'),
        ),
      );
      await expectLater(
        _createFetcher(client).fetchRecipePage('https://example.com:8443/r'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            'blocked_port',
          ),
        ),
      );
      expect(client.requestedUris, isEmpty);
    });

    test('レスポンスストリーム送信中のタイムアウトを timeout エラーへ変換する', () async {
      final controller = StreamController<List<int>>();
      addTearDown(controller.close);
      final client = _FakeHttpClient(
        (_) async => _SlowHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html',
          stream: controller.stream,
        ),
      );
      final fetcher = _createFetcher(
        client,
        fetchTimeout: const Duration(milliseconds: 100),
      );
      // タイムアウト未満の間隔でチャンクを送り続けても全体タイムアウトで中断されることを確認
      final timer = Timer.periodic(const Duration(milliseconds: 30), (_) {
        if (!controller.isClosed) {
          controller.add(utf8.encode('<div>a</div>'));
        }
      });
      addTearDown(timer.cancel);
      final future = fetcher.fetchRecipePage('https://example.com/slow');
      await expectLater(
        future,
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            WebRecipeErrorCode.timeout,
          ),
        ),
      );
    });

    test('通常Webページ取得時のDNSルックアップが1回のみ実行される', () async {
      var lookupCount = 0;
      final client = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html; charset=utf-8',
          bodyBytes: utf8.encode('<p>カレー</p>'),
        ),
      );
      final fetcher = _createFetcher(
        client,
        hostLookup: (host) async {
          lookupCount++;
          return [InternetAddress('93.184.216.34')];
        },
      );
      final data = await fetcher.fetchRecipePage('https://example.com/curry');
      expect(data.cleanedText, contains('カレー'));
      expect(lookupCount, 1);
    });

    test('Content-Type または meta charset が非UTF-8の場合は unsupported_charset を返す', () async {
      final headerClient = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html; charset=shift_jis',
          bodyBytes: [0x82, 0xA0, 0x82, 0xA2],
        ),
      );
      await expectLater(
        _createFetcher(headerClient).fetchRecipePage('https://example.com/sjis'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            WebRecipeErrorCode.unsupportedCharset,
          ),
        ),
      );

      final metaClient = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html',
          bodyBytes: latin1.encode(
            '<html><head><meta charset="euc-jp"></head><body>recipe</body></html>',
          ),
        ),
      );
      await expectLater(
        _createFetcher(metaClient).fetchRecipePage('https://example.com/eucjp'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            WebRecipeErrorCode.unsupportedCharset,
          ),
        ),
      );

      final equivClient = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html',
          bodyBytes: latin1.encode(
            '<html><head><meta http-equiv="Content-Type" content="text/html; charset=Shift_JIS"></head><body>recipe</body></html>',
          ),
        ),
      );
      await expectLater(
        _createFetcher(equivClient).fetchRecipePage('https://example.com/equiv'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            WebRecipeErrorCode.unsupportedCharset,
          ),
        ),
      );
    });

    test('Content-Length が小さくても展開後サイズが上限を超える場合は response_too_large で中断する', () async {
      final oversized = List<int>.filled(AiConfig.maxWebHtmlBytes + 100, 0x61);
      final client = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html; charset=utf-8',
          contentLength: 128,
          bodyBytes: oversized,
        ),
      );
      await expectLater(
        _createFetcher(client).fetchRecipePage('https://example.com/gzip-bomb'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            WebRecipeErrorCode.responseTooLarge,
          ),
        ),
      );
    });

    test('NULバイトを含まず制御文字比率が高い応答もバイナリとして拒否する', () async {
      final body = List<int>.generate(100, (i) => i.isEven ? 0x05 : 0x41);
      final client = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          bodyBytes: body,
        ),
      );
      await expectLater(
        _createFetcher(client).fetchRecipePage('https://example.com/ctrl-bin'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            WebRecipeErrorCode.unsupportedContentType,
          ),
        ),
      );
    });

    test('YouTube oEmbed フォールバック失敗時でも取得済み情報で継続できる', () async {
      final client = _FakeHttpClient((uri) async {
        if (uri.path == '/oembed') {
          return _FakeHttpClientResponse(
            statusCode: HttpStatus.internalServerError,
          );
        }
        return _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html; charset=utf-8',
          bodyBytes: utf8.encode(
            '<html><head></head><body>'
            '<script>var ytInitialPlayerResponse = {"videoDetails":{"title":"概要欄のみレシピ","shortDescription":"玉ねぎ 1個"}};</script>'
            '</body></html>',
          ),
        );
      });
      final data = await _createFetcher(client).fetchRecipePage(
        'https://www.youtube.com/watch?v=AbCdEf12345',
      );
      expect(data.site, SupportedRecipeSite.youtube);
      expect(data.pageTitle, '概要欄のみレシピ');
      expect(data.cleanedText, contains('玉ねぎ 1個'));
    });

    test('複数ホップの累積遅延が全体タイムアウト予算を超えると timeout で打ち切る', () async {
      final client = _FakeHttpClient((uri) async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return _FakeHttpClientResponse(
          statusCode: HttpStatus.found,
          location: '/hop-${uri.path.length}',
        );
      });
      final fetcher = _createFetcher(
        client,
        fetchTimeout: const Duration(milliseconds: 90),
      );
      await expectLater(
        fetcher.fetchRecipePage('https://example.com/start'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            WebRecipeErrorCode.timeout,
          ),
        ),
      );
    });

    test('エラー・非対応形式・サイズ超過応答では drain を待たずに即座に失敗する', () async {
      for (final scenario in [
        (
          statusCode: 404,
          contentType: 'text/html',
          contentLength: 10,
          expectedCode: WebRecipeErrorCode.notFound,
        ),
        (
          statusCode: 200,
          contentType: 'video/mp4',
          contentLength: 10,
          expectedCode: WebRecipeErrorCode.unsupportedContentType,
        ),
        (
          statusCode: 200,
          contentType: 'text/html',
          contentLength: AiConfig.maxWebHtmlBytes + 1,
          expectedCode: WebRecipeErrorCode.responseTooLarge,
        ),
      ]) {
        final controller = StreamController<List<int>>();
        addTearDown(controller.close);
        final client = _FakeHttpClient((uri) async {
          return _SlowHttpClientResponse(
            statusCode: scenario.statusCode,
            contentType: scenario.contentType,
            contentLength: scenario.contentLength,
            stream: controller.stream,
          );
        });
        final fetcher = _createFetcher(
          client,
          fetchTimeout: const Duration(seconds: 5),
        );
        await expectLater(
          fetcher
              .fetchRecipePage('https://example.com/recipe')
              .timeout(const Duration(milliseconds: 500)),
          throwsA(
            isA<WebRecipeExtractorFailure>().having(
              (e) => e.code,
              'code',
              scenario.expectedCode,
            ),
          ),
        );
      }
    });

    test('application/xhtml+xml・大文字 charset=UTF-8 を受理し、4KB以降の非UTF-8 meta charset を拒否する', () async {
      final validClient = _FakeHttpClient((uri) async {
        return _FakeHttpClientResponse(
          statusCode: 200,
          contentType: 'application/xhtml+xml; charset=UTF-8',
          bodyBytes: utf8.encode('<html><body><p>美味しいカレー</p></body></html>'),
        );
      });
      final validFetcher = _createFetcher(validClient);
      final validResult = await validFetcher.fetchRecipePage(
        'https://example.com/xhtml',
      );
      expect(validResult.cleanedText, contains('美味しいカレー'));

      final lateMetaHtml =
          '<html><head><!-- ${'x' * 5000} -->'
          '<meta charset="shift_jis"></head><body>hello</body></html>';
      final invalidClient = _FakeHttpClient((uri) async {
        return _FakeHttpClientResponse(
          statusCode: 200,
          contentType: 'text/html',
          bodyBytes: latin1.encode(lateMetaHtml),
        );
      });
      final invalidFetcher = _createFetcher(invalidClient);
      await expectLater(
        invalidFetcher.fetchRecipePage('https://example.com/sjis-late'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            WebRecipeErrorCode.unsupportedCharset,
          ),
        ),
      );
    });

    test('Lemon8 短縮URLをリダイレクト追従して __remixContext から抽出できる', () async {
      final remixJson = jsonEncode({
        'state': {
          'loaderData': {
            r'routes/$user_link_name_.$article_id': {
              r'$ArticleDetail+7267100127142216197': {
                'title': '豆乳スープの冷やし担々麺',
                'author': {'nickName': 'uto’s kitchen'},
                'content': '<p>【材料】</p><p>中華麺 2玉</p><p>豆乳 300ml</p>',
                'largeImage': {
                  'url': 'https://p16-lemon8-sign-sg.tiktokcdn.com/cover.webp',
                },
              },
            },
          },
        },
      });
      final encoded = Uri.encodeComponent(remixJson);
      final client = _FakeHttpClient((uri) async {
        if (uri.host == 's.lemon8-app.com') {
          return _FakeHttpClientResponse(
            statusCode: HttpStatus.movedPermanently,
            location:
                'https://www.lemon8-app.com/utosh/7267100127142216197?region=jp',
          );
        }
        return _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html; charset=utf-8',
          bodyBytes: utf8.encode(
            '<html><head><meta property="og:description" content="Lemon8で投稿全体を表示"></head>'
            '<body><script type="application/json" data-ttark="__remixContext">$encoded</script></body></html>',
          ),
        );
      });

      final fetcher = _createFetcher(client);
      final data = await fetcher.fetchRecipePage(
        'https://s.lemon8-app.com/al/GghQkNkpFZR',
      );

      expect(client.requestedUris, hasLength(2));
      expect(client.requestedUris.last.host, 'www.lemon8-app.com');
      expect(data.site, SupportedRecipeSite.lemon8);
      expect(data.sourceUrl, 'https://s.lemon8-app.com/al/GghQkNkpFZR');
      expect(data.pageTitle, '豆乳スープの冷やし担々麺');
      expect(data.cleanedText, contains('中華麺 2玉'));
      expect(data.cleanedText, contains('豆乳 300ml'));
      expect(data.description, isNot(contains('Lemon8で投稿全体を表示')));
      expect(
        data.previewImageUrl,
        'https://p16-lemon8-sign-sg.tiktokcdn.com/cover.webp',
      );
    });

    test('別ドメインから Lemon8 へリダイレクトした場合も最終 URL で Lemon8 として解析する', () async {
      final remixJson = jsonEncode({
        'state': {
          'loaderData': {
            r'routes/$user_link_name_.$article_id': {
              r'$ArticleDetail+111111': {
                'title': '別の記事',
                'content': '<p>誤抽出</p>',
              },
              r'$ArticleDetail+7267100127142216197': {
                'title': 'リダイレクト後の記事',
                'content': '<p>にんじん 1本</p>',
              },
            },
          },
        },
      });
      final client = _FakeHttpClient((uri) async {
        if (uri.host == 'short.example.com') {
          return _FakeHttpClientResponse(
            statusCode: HttpStatus.found,
            location: 'https://www.lemon8-app.com/utosh/7267100127142216197',
          );
        }
        return _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html; charset=utf-8',
          bodyBytes: utf8.encode(
            '<html><body><script data-ttark="__remixContext">$remixJson</script></body></html>',
          ),
        );
      });

      final fetcher = _createFetcher(client);
      final data = await fetcher.fetchRecipePage(
        'https://short.example.com/abc',
      );

      expect(data.site, SupportedRecipeSite.lemon8);
      expect(data.pageTitle, 'リダイレクト後の記事');
      expect(data.cleanedText, contains('にんじん 1本'));
      expect(data.cleanedText, isNot(contains('誤抽出')));
    });

    test('Lemon8 ページからテキストが抽出できない場合は empty_content を投げる', () async {
      final client = _FakeHttpClient((_) async {
        return _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html; charset=utf-8',
          bodyBytes: utf8.encode(
            '<html><head><meta property="og:description" content="Lemon8で投稿全体を表示"></head><body></body></html>',
          ),
        );
      });

      final fetcher = _createFetcher(client);
      await expectLater(
        () => fetcher.fetchRecipePage('https://www.lemon8-app.com/u/123456'),
        throwsA(
          isA<WebRecipeExtractorFailure>().having(
            (e) => e.code,
            'code',
            WebRecipeErrorCode.emptyContent,
          ),
        ),
      );
    });

    test('Lemon8 で HTML フォールバックした際は UI ノイズを description に含めない', () async {
      final client = _FakeHttpClient((_) async {
        return _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html; charset=utf-8',
          bodyBytes: utf8.encode(
            '<html><head><meta property="og:description" content="Lemon8で投稿全体を表示"></head>'
            '<body><div>アプリを開く</div></body></html>',
          ),
        );
      });

      final fetcher = _createFetcher(client);
      final data = await fetcher.fetchRecipePage(
        'https://www.lemon8-app.com/u/123456',
      );
      expect(data.description, isNull);
    });

    test('クックパッドの JSON-LD image が og-image.cookpad.com の場合、メイン料理写真を採用する', () async {
      const html = '''
      <html>
        <head>
          <meta property="og:image" content="https://og-image.cookpad.com/global/jp/recipe/18442207?t=1">
          <script type="application/ld+json">
          {
            "@type": "Recipe",
            "name": "☆親子丼☆",
            "image": "https://og-image.cookpad.com/global/jp/recipe/18442207?t=1",
            "recipeIngredient": ["鶏もも肉 200g"],
            "recipeInstructions": ["煮る"]
          }
          </script>
        </head>
        <body>
          <div id="recipe_image" class="image">
            <img alt="☆親子丼☆-レシピのメイン写真" loading="eager" fetchpriority="high" src="https://img-global-jp.cpcdn.com/recipes/1716851/680x781cq80/photo.jpg" />
          </div>
        </body>
      </html>
      ''';
      final client = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html; charset=utf-8',
          bodyBytes: utf8.encode(html),
        ),
      );
      final fetcher = _createFetcher(client);
      final data = await fetcher.fetchRecipePage(
        'https://cookpad.com/jp/recipes/18442207',
      );
      expect(data.site, SupportedRecipeSite.cookpad);
      expect(
        data.previewImageUrl,
        'https://img-global-jp.cpcdn.com/recipes/1716851/680x781cq80/photo.jpg',
      );
    });

    test('JSON-LD を持たないクックパッド HTML でも extractCookpadMainImageUrl が使われる', () async {
      const html = '''
      <html>
        <head><title>親子丼</title></head>
        <body>
          <div id="recipe_image">
            <img src="https://img-global-jp.cpcdn.com/recipes/555/680x781cq80/photo.jpg" />
          </div>
          <p>鶏もも肉 200g を煮る</p>
        </body>
      </html>
      ''';
      final client = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html; charset=utf-8',
          bodyBytes: utf8.encode(html),
        ),
      );
      final fetcher = _createFetcher(client);
      final data = await fetcher.fetchRecipePage(
        'https://cookpad.com/jp/recipes/555',
      );
      expect(data.structuredRecipe, isNull);
      expect(
        data.previewImageUrl,
        'https://img-global-jp.cpcdn.com/recipes/555/680x781cq80/photo.jpg',
      );
    });

    test('クックパッド以外で JSON-LD image が og-image.* の場合は og:image にフォールバックせず null になる', () async {
      const html = '''
      <html>
        <head>
          <meta property="og:image" content="https://example.com/fallback-og.jpg">
          <script type="application/ld+json">
          {
            "@type": "Recipe",
            "name": "テストスープ",
            "image": "https://og-image.example.com/recipe/123",
            "recipeIngredient": ["水 500ml"],
            "recipeInstructions": ["沸かす"]
          }
          </script>
        </head>
        <body></body>
      </html>
      ''';
      final client = _FakeHttpClient(
        (_) async => _FakeHttpClientResponse(
          statusCode: HttpStatus.ok,
          contentType: 'text/html; charset=utf-8',
          bodyBytes: utf8.encode(html),
        ),
      );
      final fetcher = _createFetcher(client);
      final data = await fetcher.fetchRecipePage(
        'https://example.com/recipe/123',
      );
      expect(data.site, SupportedRecipeSite.other);
      expect(data.previewImageUrl, isNull);
    });
  });
}

class _SlowHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _SlowHttpClientResponse({
    required this.statusCode,
    required String contentType,
    required this.stream,
    this.contentLength = -1,
  }) : headers = _FakeHttpHeaders() {
    headers.contentType = ContentType.parse(contentType);
  }

  @override
  final int statusCode;

  @override
  final _FakeHttpHeaders headers;

  final Stream<List<int>> stream;

  @override
  final int contentLength;

  @override
  bool get isRedirect => false;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  Future<E> drain<E>([E? futureValue]) async => futureValue as E;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
