import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/recipes/data/image_dimensions.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_service.dart';

export 'package:recipe_pocket/features/recipes/data/image_dimensions.dart';

/// 許可する画像 MIME タイプ（拡張子と contentType の不一致を防ぐホワイトリスト）。
const Set<String> allowedRecipeImageMimeTypes = {
  'image/jpeg',
  'image/png',
  'image/webp',
};

/// 圧縮後の画像データ。
class CompressedImageData {
  const CompressedImageData({
    required this.bytes,
    required this.mimeType,
  });

  final Uint8List bytes;
  final String mimeType;
}

/// `XFile` 等の情報から安全な画像 MIME タイプを判定する。
///
/// [reportedMimeType] を優先し、未設定または非対応の場合は [fileName] の拡張子へフォールバックする。
String inferImageMimeType(
  String fileName, {
  String? reportedMimeType,
}) {
  final normalizedReported = normalizeImageMimeType(reportedMimeType);
  if (normalizedReported != null) {
    return normalizedReported;
  }
  final lower = fileName.toLowerCase();
  if (lower.endsWith('.png')) {
    return 'image/png';
  }
  if (lower.endsWith('.webp')) {
    return 'image/webp';
  }
  return 'image/jpeg';
}

/// MIME タイプ文字列をホワイトリストで正規化する。非対応の場合は `null` を返す。
String? normalizeImageMimeType(String? mimeType) {
  if (mimeType == null) {
    return null;
  }
  final lower = mimeType.trim().toLowerCase();
  if (lower == 'image/jpg') {
    return 'image/jpeg';
  }
  return allowedRecipeImageMimeTypes.contains(lower) ? lower : null;
}

/// 正規化済み MIME タイプに対応する拡張子を返す。
String extensionForImageMimeType(String mimeType) {
  return switch (mimeType) {
    'image/jpeg' => 'jpg',
    'image/webp' => 'webp',
    _ => 'png',
  };
}

/// アップロード前・取り込み前に画像をリサイズ・圧縮する抽象インターフェース。
abstract interface class RecipeImageCompressor {
  /// [maxDimension] を指定した場合はその長辺上限で圧縮する。
  /// 省略時は [AiConfig.uploadImageMaxDimension]（1024px）を使用する。
  Future<CompressedImageData> compressForUpload({
    required Uint8List bytes,
    required String mimeType,
    int? maxDimension,
  });
}

/// URL が安全な表示対象（`https://` かつホストあり）かどうかを検証する。
bool isSafeImageUrl(String? url) {
  if (url == null) {
    return false;
  }
  final trimmed = url.trim();
  if (trimmed.isEmpty) {
    return false;
  }
  final uri = Uri.tryParse(trimmed);
  return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
}

/// `XFile` からバイト列と安全な MIME タイプを読み取って [RecipePhotoInput] を生成する共通ヘルパー。
///
/// [compressor] を指定した場合は、AI 送信前・メモリ保持前のサイズ保証のため圧縮を行う。
/// OCR 取り込みなど高解像度を維持したい場合は [maxDimension] に
/// [AiConfig.ocrImageMaxDimension] 等を指定する。
Future<RecipePhotoInput> readPickedPhoto(
  XFile file, {
  RecipeImageCompressor? compressor,
  int? maxDimension,
}) async {
  final fileSize = await file.length();
  if (fileSize > AiConfig.maxPickedImageBytes) {
    throw const RecipeAiFailure('画像サイズが大きすぎます（20MB以下の写真を選択してください）。');
  }
  final rawBytes = await file.readAsBytes();
  final detectedMime = detectImageMimeTypeFromBytes(rawBytes);
  if (detectedMime == null) {
    throw const RecipeAiFailure('対応していない画像形式です（JPEG / PNG / WebP のみ）。');
  }
  if (compressor == null) {
    return RecipePhotoInput(
      bytes: rawBytes,
      mimeType: detectedMime,
      fileName: file.name,
    );
  }
  final compressed = await compressor.compressForUpload(
    bytes: rawBytes,
    mimeType: detectedMime,
    maxDimension: maxDimension,
  );
  return RecipePhotoInput(
    bytes: compressed.bytes,
    mimeType: compressed.mimeType,
    fileName: file.name,
  );
}

/// 圧縮関数のシグネチャ（テストで差し替え可能）。
typedef ImageCompressBytesFn =
    Future<List<int>> Function(
      Uint8List bytes, {
      required int minWidth,
      required int minHeight,
      required int quality,
      required CompressFormat format,
    });

/// `flutter_image_compress` を用いた [RecipeImageCompressor] 実装。
///
/// 指定がなければ長辺 [AiConfig.uploadImageMaxDimension] 目安・JPEG 品質
/// [AiConfig.uploadImageQuality] で圧縮する。
/// テスト環境や非対応プラットフォームで圧縮に失敗した場合や、圧縮後にサイズが増加した場合は元データをそのまま返す。
class FlutterImageCompressor implements RecipeImageCompressor {
  const FlutterImageCompressor({this.compressFn});

  final ImageCompressBytesFn? compressFn;

  @override
  Future<CompressedImageData> compressForUpload({
    required Uint8List bytes,
    required String mimeType,
    int? maxDimension,
  }) async {
    final safeMime = normalizeImageMimeType(mimeType) ?? 'image/jpeg';
    if (bytes.isEmpty) {
      return CompressedImageData(bytes: bytes, mimeType: safeMime);
    }

    final resolvedMaxDimension =
        (maxDimension != null && maxDimension > 0)
            ? maxDimension
            : AiConfig.uploadImageMaxDimension;

    final dimensions = readImageDimensions(bytes);
    final target = dimensions != null
        ? targetDimensionsForMaxSide(
            width: dimensions.width,
            height: dimensions.height,
            maxDimension: resolvedMaxDimension,
          )
        : ImageDimensions(
            width: resolvedMaxDimension,
            height: resolvedMaxDimension,
          );

    try {
      final fn = compressFn ?? _defaultCompress;
      final compressed = await fn(
        bytes,
        minWidth: target.width,
        minHeight: target.height,
        quality: AiConfig.uploadImageQuality,
        format: CompressFormat.jpeg,
      );
      if (compressed.isNotEmpty && compressed.length < bytes.length) {
        final resultBytes = compressed is Uint8List
            ? compressed
            : Uint8List.fromList(compressed);
        return CompressedImageData(
          bytes: resultBytes,
          mimeType: 'image/jpeg',
        );
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Image compression skipped: $e');
      }
    }
    return CompressedImageData(bytes: bytes, mimeType: safeMime);
  }

  static Future<List<int>> _defaultCompress(
    Uint8List bytes, {
    required int minWidth,
    required int minHeight,
    required int quality,
    required CompressFormat format,
  }) {
    return FlutterImageCompress.compressWithList(
      bytes,
      minWidth: minWidth,
      minHeight: minHeight,
      quality: quality,
      format: format,
    );
  }
}
