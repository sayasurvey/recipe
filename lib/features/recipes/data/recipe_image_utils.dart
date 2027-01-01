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

/// `flutter_image_compress` を用いた [RecipeImageCompressor] 実装。
///
/// 長辺 [AiConfig.uploadImageMaxDimension] 目安・JPEG 品質 [AiConfig.uploadImageQuality] で圧縮する。
/// テスト環境や非対応プラットフォームで圧縮に失敗した場合や、圧縮後にサイズが増加した場合は元データをそのまま返す。
class FlutterImageCompressor implements RecipeImageCompressor {
  const FlutterImageCompressor();

  @override
  Future<CompressedImageData> compressForUpload({
    required Uint8List bytes,
    required String mimeType,
  }) async {
    final safeMime = normalizeImageMimeType(mimeType) ?? 'image/jpeg';
    if (bytes.isEmpty) {
      return CompressedImageData(bytes: bytes, mimeType: safeMime);
    }
    try {
      final compressed = await FlutterImageCompress.compressWithList(
        bytes,
        minWidth: AiConfig.uploadImageMaxDimension,
        minHeight: AiConfig.uploadImageMaxDimension,
        quality: AiConfig.uploadImageQuality,
        format: CompressFormat.jpeg,
      );
      if (compressed.isNotEmpty && compressed.length < bytes.length) {
        return CompressedImageData(
          bytes: Uint8List.fromList(compressed),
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
}
