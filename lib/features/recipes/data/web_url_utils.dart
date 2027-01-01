import 'dart:io';

import 'package:recipe_pocket/features/recipes/data/recipe_image_utils.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';

/// Web レシピ取得・検証時のエラーコード定数。
abstract final class WebRecipeErrorCode {
  static const String invalidUrl = 'invalid_url';
  static const String insecureUrl = 'insecure_url';
  static const String blockedPort = 'blocked_port';
  static const String blockedHost = 'blocked_host';
  static const String invalidRedirect = 'invalid_redirect';
  static const String tooManyRedirects = 'too_many_redirects';
  static const String accessDenied = 'access_denied';
  static const String notFound = 'not_found';
  static const String httpError = 'http_error';
  static const String unsupportedContentType = 'unsupported_content_type';
  static const String unsupportedCharset = 'unsupported_charset';
  static const String responseTooLarge = 'response_too_large';
  static const String timeout = 'timeout';
  static const String networkError = 'network_error';
  static const String httpException = 'http_exception';
  static const String emptyContent = 'empty_content';
  static const String invalidYoutubeUrl = 'invalid_youtube_url';
  static const String youtubeEmpty = 'youtube_empty';
}

/// ホスト名を比較・判定用に正規化する（小文字化・前後空白/角括弧/末尾ドット除去）。
String normalizeHostForComparison(String rawHost) {
  var host = rawHost.trim().toLowerCase();
  if (host.startsWith('[') && host.endsWith(']')) {
    host = host.substring(1, host.length - 1);
  }
  // 末尾ドット（FQDN 表記の localhost. / www.youtube.com. など）を除去
  while (host.endsWith('.')) {
    host = host.substring(0, host.length - 1);
  }
  return host;
}

/// 対応レシピサイトの種別。
enum SupportedRecipeSite {
  cookpad('cookpad', 'クックパッド'),
  rakutenRecipe('rakuten_recipe', '楽天レシピ'),
  kurashiru('kurashiru', 'クラシル'),
  delishKitchen('delish_kitchen', 'DELISH KITCHEN'),
  nadia('nadia', 'レシピサイトNadia'),
  youtube('youtube', 'YouTube'),
  lemon8('lemon8', 'Lemon8'),
  other('other', 'Webサイト');

  const SupportedRecipeSite(this.id, this.label);

  final String id;
  final String label;

  /// 主要対応サイト一覧（UI の案内表示用）。
  static const List<SupportedRecipeSite> majorSites = [
    SupportedRecipeSite.cookpad,
    SupportedRecipeSite.rakutenRecipe,
    SupportedRecipeSite.kurashiru,
    SupportedRecipeSite.delishKitchen,
    SupportedRecipeSite.nadia,
    SupportedRecipeSite.youtube,
    SupportedRecipeSite.lemon8,
  ];
}

/// 貼り付けられたテキストから安全な http(s) URL を抽出して正規化する。
///
/// 共有テキストのように URL の前後にタイトル文が含まれる場合にも対応する。
/// `http://` と `https://` が混在する場合は `https://` を優先する。
/// `insecure_url` エラーを適切に通知するため、この関数では `http://` も抽出対象とし、
/// 実際のスキーム許可（`https://` 限定）は [validateExternalRecipeUrl] で行う二段構成とする。
/// userinfo（`user:pass@`）を含む URL や [Recipe.maxUrlLength] を超える URL は拒否する。
String? extractFirstHttpUrl(String rawInput) {
  final trimmed = rawInput.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  final direct = Uri.tryParse(trimmed);
  if (direct != null && _isValidExtractedUri(direct, trimmed)) {
    return direct.toString();
  }
  final matches = RegExp(
    r'https?://[A-Za-z0-9\-._~:/?#\[\]@!$&()*+,;=%]+',
  ).allMatches(trimmed);
  String? firstHttp;
  for (final match in matches) {
    // 末尾の句読点・閉じ括弧などを除去する（ただし URL 内で括弧が釣り合っている ')' は残す）
    final candidate = _trimTrailingPunctuation(match.group(0)!);
    final parsed = Uri.tryParse(candidate);
    if (parsed == null || !_isValidExtractedUri(parsed, candidate)) {
      continue;
    }
    if (parsed.scheme == 'https') {
      return parsed.toString();
    }
    firstHttp ??= parsed.toString();
  }
  return firstHttp;
}

String _trimTrailingPunctuation(String raw) {
  var result = raw;
  while (result.isNotEmpty) {
    final last = result[result.length - 1];
    if (last == '.' ||
        last == ',' ||
        last == ';' ||
        last == '!' ||
        last == '?') {
      result = result.substring(0, result.length - 1);
      continue;
    }
    if (last == ')') {
      final openCount = '('.allMatches(result).length;
      final closeCount = ')'.allMatches(result).length;
      if (closeCount > openCount) {
        result = result.substring(0, result.length - 1);
        continue;
      }
    }
    break;
  }
  return result;
}

/// 外部レシピ URL のバリデーション結果。
class ValidatedExternalUrl {
  const ValidatedExternalUrl.success({
    required this.normalizedUrl,
    required this.uri,
    required this.site,
  }) : errorMessage = null,
       errorCode = null;

  const ValidatedExternalUrl.failure({
    required this.errorMessage,
    required this.errorCode,
  }) : normalizedUrl = null,
       uri = null,
       site = null;

  final String? normalizedUrl;
  final Uri? uri;
  final SupportedRecipeSite? site;
  final String? errorMessage;
  final String? errorCode;

  bool get isValid => normalizedUrl != null && uri != null && site != null;
}

/// 入力文字列から URL を抽出し、`https://` スキームであることを検証する共通関数。
ValidatedExternalUrl validateExternalRecipeUrl(String rawInput) {
  final normalizedUrl = extractFirstHttpUrl(rawInput);
  if (normalizedUrl == null) {
    return const ValidatedExternalUrl.failure(
      errorMessage: '有効なURL（https://）を入力してください。',
      errorCode: WebRecipeErrorCode.invalidUrl,
    );
  }
  final uri = Uri.parse(normalizedUrl);
  if (uri.scheme != 'https') {
    return const ValidatedExternalUrl.failure(
      errorMessage: '安全のため https:// のURLを入力してください。',
      errorCode: WebRecipeErrorCode.insecureUrl,
    );
  }
  return ValidatedExternalUrl.success(
    normalizedUrl: normalizedUrl,
    uri: uri,
    site: detectRecipeSite(uri),
  );
}

bool _isValidExtractedUri(Uri uri, String raw) {
  if (raw.length > Recipe.maxUrlLength) {
    return false;
  }
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    return false;
  }
  if (uri.host.isEmpty || uri.userInfo.isNotEmpty) {
    return false;
  }
  return true;
}

/// ゾーン ID を含まない IPv4 / IPv6 アドレスをブロック対象か判定する。
bool isBlockedIpAddress(InternetAddress ip) {
  if (ip.type == InternetAddressType.IPv4) {
    return _isBlockedIpv4(ip.rawAddress);
  }
  if (ip.type == InternetAddressType.IPv6) {
    return _isBlockedIpv6(ip.rawAddress);
  }
  return true;
}

/// SSRF 対策として、ローカルホスト・プライベート IP・リンクローカル IP 等を拒否する。
bool isBlockedHostOrIp(String rawHost) {
  final host = normalizeHostForComparison(rawHost);
  if (host.isEmpty) {
    return true;
  }

  // ゾーン ID 付き IPv6（例: fe80::1%en0）は安全のため無条件で拒否する
  if (host.contains('%')) {
    return true;
  }

  if (host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.endsWith('.internal') ||
      host == 'home.arpa' ||
      host.endsWith('.home.arpa')) {
    return true;
  }

  final ip = InternetAddress.tryParse(host);
  if (ip != null) {
    return isBlockedIpAddress(ip);
  }

  // 0177.0.0.1 / 0x7f000001 / 2130706433 / 127.1 等の非標準数値 IPv4 表記を拒否する
  if (_looksLikeNonStandardNumericIpv4(host)) {
    return true;
  }

  return false;
}

bool _looksLikeNonStandardNumericIpv4(String host) {
  final parts = host.split('.');
  if (parts.isEmpty || parts.length > 4) {
    return false;
  }
  final numericPattern = RegExp(r'^(?:0x[0-9a-f]+|0[0-7]*|[1-9][0-9]*)$');
  return parts.every((part) => numericPattern.hasMatch(part));
}

bool _isBlockedIpv4(List<int> bytes) {
  if (bytes.length != 4) {
    return true;
  }
  final b0 = bytes[0];
  final b1 = bytes[1];
  final b2 = bytes[2];
  // 0.0.0.0/8 (未指定)
  if (b0 == 0) return true;
  // 10.0.0.0/8 (プライベート)
  if (b0 == 10) return true;
  // 100.64.0.0/10 (キャリアグレード NAT)
  if (b0 == 100 && b1 >= 64 && b1 <= 127) return true;
  // 127.0.0.0/8 (ループバック)
  if (b0 == 127) return true;
  // 169.254.0.0/16 (リンクローカル / クラウドメタデータ)
  if (b0 == 169 && b1 == 254) return true;
  // 172.16.0.0/12 (プライベート)
  if (b0 == 172 && b1 >= 16 && b1 <= 31) return true;
  // 192.0.0.0/24 (IETF Protocol Assignments)
  if (b0 == 192 && b1 == 0 && b2 == 0) return true;
  // 192.0.2.0/24 (TEST-NET-1)
  if (b0 == 192 && b1 == 0 && b2 == 2) return true;
  // 192.168.0.0/16 (プライベート)
  if (b0 == 192 && b1 == 168) return true;
  // 198.18.0.0/15 (ベンチマーク)
  if (b0 == 198 && (b1 == 18 || b1 == 19)) return true;
  // 198.51.100.0/24 (TEST-NET-2)
  if (b0 == 198 && b1 == 51 && b2 == 100) return true;
  // 203.0.113.0/24 (TEST-NET-3)
  if (b0 == 203 && b1 == 0 && b2 == 113) return true;
  // 224.0.0.0/4 以降 (マルチキャスト・予約)
  if (b0 >= 224) return true;
  return false;
}

bool _isBlockedIpv6(List<int> bytes) {
  if (bytes.length != 16) {
    return true;
  }
  final allZero = bytes.every((b) => b == 0);
  if (allZero) return true;

  // ::1 (ループバック)
  final isLoopback =
      bytes.sublist(0, 15).every((b) => b == 0) && bytes[15] == 1;
  if (isLoopback) return true;

  // IPv4-mapped IPv6 (::ffff:a.b.c.d)
  final isIpv4Mapped =
      bytes.sublist(0, 10).every((b) => b == 0) &&
      bytes[10] == 0xFF &&
      bytes[11] == 0xFF;
  if (isIpv4Mapped) {
    return _isBlockedIpv4(bytes.sublist(12, 16));
  }

  // NAT64 (64:ff9b::/96)
  final isNat64 =
      bytes[0] == 0x00 &&
      bytes[1] == 0x64 &&
      bytes[2] == 0xFF &&
      bytes[3] == 0x9B &&
      bytes.sublist(4, 12).every((b) => b == 0);
  if (isNat64) {
    return _isBlockedIpv4(bytes.sublist(12, 16));
  }

  // 6to4 (2002::/16)
  final is6to4 = bytes[0] == 0x20 && bytes[1] == 0x02;
  if (is6to4) {
    return _isBlockedIpv4(bytes.sublist(2, 6));
  }

  // Teredo (2001:0000::/32) はトンネリングアドレスのため安全側で拒否する
  final isTeredo =
      bytes[0] == 0x20 &&
      bytes[1] == 0x01 &&
      bytes[2] == 0x00 &&
      bytes[3] == 0x00;
  if (isTeredo) {
    return true;
  }

  final b0 = bytes[0];
  final b1 = bytes[1];
  // fe80::/10 (リンクローカル)
  if (b0 == 0xFE && (b1 & 0xC0) == 0x80) return true;
  // fc00::/7 (ユニークローカル)
  if ((b0 & 0xFE) == 0xFC) return true;
  // ff00::/8 (マルチキャスト)
  if (b0 == 0xFF) return true;

  return false;
}

/// 外部 Web 取得先 URL の安全性を検証する（`https` のみ、標準ポート 443 のみ、userinfo なし、プライベート IP 拒否）。
bool isSafeExternalHttpsUrl(Uri uri) {
  if (uri.scheme != 'https') {
    return false;
  }
  if (uri.hasPort && uri.port != 443) {
    return false;
  }
  if (uri.host.isEmpty || uri.userInfo.isNotEmpty) {
    return false;
  }
  if (uri.toString().length > Recipe.maxUrlLength) {
    return false;
  }
  if (isBlockedHostOrIp(uri.host)) {
    return false;
  }
  return true;
}

/// 画像 URL を検証し、安全な `https://` URL 文字列を返す。
///
/// 既存の [isSafeImageUrl] 方針と統一し、平文 `http://` およびプライベート IP / ローカルホストを拒否する。
String? validateSafeImageUrl(String? raw) {
  if (raw == null || raw.trim().isEmpty) {
    return null;
  }
  final trimmed = raw.trim();
  if (!isSafeImageUrl(trimmed)) {
    return null;
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !isSafeExternalHttpsUrl(uri)) {
    return null;
  }
  return uri.toString();
}

/// ログ出力用にクエリパラメータ・フラグメントを除いた URL（スキーム・ホスト・パスのみ）を返す。
String redactUrlForLog(String rawUrl) {
  final uri = Uri.tryParse(rawUrl);
  if (uri == null) {
    return '<invalid-url>';
  }
  return Uri(scheme: uri.scheme, host: uri.host, path: uri.path).toString();
}

/// URL のホスト名から対応サイトを判定する。
SupportedRecipeSite detectRecipeSite(Uri uri) {
  final host = normalizeHostForComparison(uri.host);
  if (host == 'cookpad.com' || host.endsWith('.cookpad.com')) {
    return SupportedRecipeSite.cookpad;
  }
  if (host == 'recipe.rakuten.co.jp') {
    return SupportedRecipeSite.rakutenRecipe;
  }
  if (host == 'kurashiru.com' || host.endsWith('.kurashiru.com')) {
    return SupportedRecipeSite.kurashiru;
  }
  if (host == 'delishkitchen.tv' || host.endsWith('.delishkitchen.tv')) {
    return SupportedRecipeSite.delishKitchen;
  }
  if (host == 'oceans-nadia.com' || host.endsWith('.oceans-nadia.com')) {
    return SupportedRecipeSite.nadia;
  }
  if (host == 'youtu.be' ||
      host == 'youtube.com' ||
      host.endsWith('.youtube.com')) {
    return SupportedRecipeSite.youtube;
  }
  if (host == 'lemon8-app.com' || host.endsWith('.lemon8-app.com')) {
    return SupportedRecipeSite.lemon8;
  }
  return SupportedRecipeSite.other;
}

/// YouTube URL から動画 ID（11文字目安）を抽出する。
String? extractYouTubeVideoId(Uri uri) {
  final host = normalizeHostForComparison(uri.host);
  if (host == 'youtu.be') {
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    return segments.isNotEmpty ? _sanitizeVideoId(segments.first) : null;
  }
  if (host == 'youtube.com' || host.endsWith('.youtube.com')) {
    final v = uri.queryParameters['v'];
    if (v != null && v.isNotEmpty) {
      return _sanitizeVideoId(v);
    }
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.length >= 2 &&
        const {'shorts', 'embed', 'live', 'v'}.contains(segments[0])) {
      return _sanitizeVideoId(segments[1]);
    }
  }
  return null;
}

/// YouTube 動画 ID として安全な形式か検証する。
bool isValidYouTubeVideoId(String? raw) {
  if (raw == null) {
    return false;
  }
  return RegExp(r'^[A-Za-z0-9_-]{6,20}$').hasMatch(raw.trim());
}

String? _sanitizeVideoId(String raw) {
  final cleaned = raw.trim();
  if (!isValidYouTubeVideoId(cleaned)) {
    return null;
  }
  return cleaned;
}
