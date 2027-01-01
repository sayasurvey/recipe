import 'package:flutter/foundation.dart';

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
  var orientation = 1;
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
    // APP1 (EXIF) から Orientation タグを取得する（90°/270°回転の補正用）
    if (marker == 0xE1) {
      final parsedOrientation = _readJpegExifOrientation(
        bytes,
        offset + 2,
        offset + segmentLength,
      );
      if (parsedOrientation != null) {
        orientation = parsedOrientation;
      }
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
        // Orientation 5〜8 は 90°/270° 回転のため幅・高さを入れ替える
        final isRotated = orientation >= 5 && orientation <= 8;
        return isRotated
            ? ImageDimensions(width: height, height: width)
            : ImageDimensions(width: width, height: height);
      }
      return null;
    }
    offset += segmentLength;
  }
  return null;
}

/// JPEG APP1 セグメント内の EXIF IFD0 から Orientation タグ（0x0112）を読み取る。
int? _readJpegExifOrientation(Uint8List bytes, int start, int end) {
  // 'Exif\0\0' (6 bytes) + TIFF header (8 bytes) が必要
  if (end - start < 14) {
    return null;
  }
  if (bytes[start] != 0x45 || // E
      bytes[start + 1] != 0x78 || // x
      bytes[start + 2] != 0x69 || // i
      bytes[start + 3] != 0x66 || // f
      bytes[start + 4] != 0x00 ||
      bytes[start + 5] != 0x00) {
    return null;
  }
  final tiffStart = start + 6;
  final endian = (bytes[tiffStart] == 0x49 && bytes[tiffStart + 1] == 0x49)
      ? Endian.little
      : (bytes[tiffStart] == 0x4D && bytes[tiffStart + 1] == 0x4D)
      ? Endian.big
      : null;
  if (endian == null) {
    return null;
  }
  final data = ByteData.sublistView(bytes);
  if (data.getUint16(tiffStart + 2, endian) != 0x002A) {
    return null;
  }
  final ifdOffset = data.getUint32(tiffStart + 4, endian);
  final ifdPos = tiffStart + ifdOffset;
  if (ifdPos + 2 > end) {
    return null;
  }
  final entryCount = data.getUint16(ifdPos, endian);
  var entryPos = ifdPos + 2;
  for (var i = 0; i < entryCount; i++) {
    if (entryPos + 12 > end) {
      return null;
    }
    final tag = data.getUint16(entryPos, endian);
    if (tag == 0x0112) {
      final value = data.getUint16(entryPos + 8, endian);
      return (value >= 1 && value <= 8) ? value : null;
    }
    entryPos += 12;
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
