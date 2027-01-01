import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_service.dart';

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

/// アップロード前に画像をリサイズ・圧縮する抽象インターフェース。
abstract interface class RecipeImageCompressor {
  Future<CompressedImageData> compressForUpload({
    required Uint8List bytes,
    required String mimeType,
  });
}

/// `XFile` からバイト列と安全な MIME タイプを読み取って [RecipePhotoInput] を生成する共通ヘルパー。
Future<RecipePhotoInput> readPickedPhoto(XFile file) async {
  final bytes = await file.readAsBytes();
  return RecipePhotoInput(
    bytes: bytes,
    mimeType: inferImageMimeType(
      file.name,
      reportedMimeType: file.mimeType,
    ),
    fileName: file.name,
  );
}

/// 画像のピクセルサイズ（幅・高さ）。
class ImageDimensions {
  const ImageDimensions({
    required this.width,
    required this.height,
  });

  final int width;
  final int height;
}

/// バイト列の先頭マジックバイトから許可対象の画像 MIME タイプを判定する。
///
/// JPEG / PNG / WebP のいずれでもない場合は `null` を返す。
String? detectImageMimeTypeFromBytes(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    return 'image/jpeg';
  }
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A) {
    return 'image/png';
  }
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 && // R
      bytes[1] == 0x49 && // I
      bytes[2] == 0x46 && // F
      bytes[3] == 0x46 && // F
      bytes[8] == 0x57 && // W
      bytes[9] == 0x45 && // E
      bytes[10] == 0x42 && // B
      bytes[11] == 0x50) {
    // P
    return 'image/webp';
  }
  return null;
}

/// PNG / JPEG / WebP のヘッダから画像サイズを軽量に読み取る。
///
/// 読み取れない形式または破損データの場合は `null` を返す。
ImageDimensions? readImageDimensions(Uint8List bytes) {
  final mime = detectImageMimeTypeFromBytes(bytes);
  if (mime == 'image/png') {
    return _readPngDimensions(bytes);
  }
  if (mime == 'image/jpeg') {
    return _readJpegDimensions(bytes);
  }
  if (mime == 'image/webp') {
    return _readWebpDimensions(bytes);
  }
  return null;
}

ImageDimensions? _readPngDimensions(Uint8List bytes) {
  // IHDR チャンク: 8バイトシグネチャ + 4バイト長 + 4バイト'IHDR' + 4バイト幅 + 4バイト高さ
  if (bytes.length < 24) {
    return null;
  }
  final data = ByteData.sublistView(bytes);
  final width = data.getUint32(16, Endian.big);
  final height = data.getUint32(20, Endian.big);
  if (width <= 0 || height <= 0) {
    return null;
  }
  return ImageDimensions(width: width, height: height);
}

ImageDimensions? _readJpegDimensions(Uint8List bytes) {
  var offset = 2; // SOI (FF D8) をスキップ
  while (offset + 4 <= bytes.length) {
    if (bytes[offset] != 0xFF) {
      return null;
    }
    while (offset < bytes.length && bytes[offset] == 0xFF) {
      offset++;
    }
    if (offset >= bytes.length) {
      return null;
    }
    final marker = bytes[offset];
    offset++;
    if (marker == 0xD8 || marker == 0xD9) {
      continue;
    }
    if (offset + 2 > bytes.length) {
      return null;
    }
    final segmentLength = (bytes[offset] << 8) | bytes[offset + 1];
    if (segmentLength < 2 || offset + segmentLength > bytes.length) {
      return null;
    }
    // SOF0..SOF3, SOF5..SOF7, SOF9..SOF11, SOF13..SOF15
    final isSof =
        (marker >= 0xC0 && marker <= 0xC3) ||
        (marker >= 0xC5 && marker <= 0xC7) ||
        (marker >= 0xC9 && marker <= 0xCB) ||
        (marker >= 0xCD && marker <= 0xCF);
    if (isSof && offset + 7 <= bytes.length) {
      final height = (bytes[offset + 3] << 8) | bytes[offset + 4];
      final width = (bytes[offset + 5] << 8) | bytes[offset + 6];
      if (width > 0 && height > 0) {
        return ImageDimensions(width: width, height: height);
      }
      return null;
    }
    offset += segmentLength;
  }
  return null;
}

ImageDimensions? _readWebpDimensions(Uint8List bytes) {
  if (bytes.length < 30) {
    return null;
  }
  final chunkType = String.fromCharCodes(bytes.sublist(12, 16));
  if (chunkType == 'VP8X' && bytes.length >= 30) {
    final width = 1 + (bytes[24] | (bytes[25] << 8) | (bytes[26] << 16));
    final height = 1 + (bytes[27] | (bytes[28] << 8) | (bytes[29] << 16));
    return (width > 0 && height > 0)
        ? ImageDimensions(width: width, height: height)
        : null;
  }
  if (chunkType == 'VP8L' && bytes.length >= 25 && bytes[20] == 0x2F) {
    final b1 = bytes[21];
    final b2 = bytes[22];
    final b3 = bytes[23];
    final b4 = bytes[24];
    final width = 1 + (((b2 & 0x3F) << 8) | b1);
    final height = 1 + (((b4 & 0x0F) << 10) | (b3 << 2) | ((b2 & 0xC0) >> 6));
    return (width > 0 && height > 0)
        ? ImageDimensions(width: width, height: height)
        : null;
  }
  if (chunkType == 'VP8 ' && bytes.length >= 30) {
    final width = (bytes[26] | (bytes[27] << 8)) & 0x3FFF;
    final height = (bytes[28] | (bytes[29] << 8)) & 0x3FFF;
    return (width > 0 && height > 0)
        ? ImageDimensions(width: width, height: height)
        : null;
  }
  return null;
}

/// アスペクト比を維持しつつ長辺が [maxDimension] 以下に収まる目標サイズを算出する。
///
/// `flutter_image_compress` の `minWidth`/`minHeight` は縮小時の下限目安として働くため、
/// 縦長・横長画像でも長辺が [maxDimension] に近づくよう短辺も含めて計算する。
ImageDimensions targetDimensionsForMaxSide({
  required int width,
  required int height,
  required int maxDimension,
}) {
  if (width <= 0 || height <= 0 || maxDimension <= 0) {
    return ImageDimensions(width: maxDimension, height: maxDimension);
  }
  final maxSide = width > height ? width : height;
  if (maxSide <= maxDimension) {
    return ImageDimensions(width: width, height: height);
  }
  final scale = maxDimension / maxSide;
  final targetWidth = (width * scale).round().clamp(1, maxDimension);
  final targetHeight = (height * scale).round().clamp(1, maxDimension);
  return ImageDimensions(width: targetWidth, height: targetHeight);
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
/// 長辺 [AiConfig.uploadImageMaxDimension] 目安・JPEG 品質 [AiConfig.uploadImageQuality] で圧縮する。
/// テスト環境や非対応プラットフォームで圧縮に失敗した場合や、圧縮後にサイズが増加した場合は元データをそのまま返す。
class FlutterImageCompressor implements RecipeImageCompressor {
  const FlutterImageCompressor({this.compressFn});

  final ImageCompressBytesFn? compressFn;

  @override
  Future<CompressedImageData> compressForUpload({
    required Uint8List bytes,
    required String mimeType,
  }) async {
    final safeMime = normalizeImageMimeType(mimeType) ?? 'image/jpeg';
    if (bytes.isEmpty) {
      return CompressedImageData(bytes: bytes, mimeType: safeMime);
    }

    final dimensions = readImageDimensions(bytes);
    final target = dimensions != null
        ? targetDimensionsForMaxSide(
            width: dimensions.width,
            height: dimensions.height,
            maxDimension: AiConfig.uploadImageMaxDimension,
          )
        : const ImageDimensions(
            width: AiConfig.uploadImageMaxDimension,
            height: AiConfig.uploadImageMaxDimension,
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
