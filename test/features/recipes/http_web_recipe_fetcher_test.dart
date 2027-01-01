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
}) {
  return HttpWebRecipeFetcher(
    httpClientFactory: () => client,
    hostLookup: hostLookup ?? _publicHostLookup,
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
      expect(response.drained, isTrue);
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
      expect(response.drained, isTrue);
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
  });
}
