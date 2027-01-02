import 'dart:async';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_service.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_storage.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_utils.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_providers.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';

/// 最小 PNG マジックバイト列。
final Uint8List _validPngBytes = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, // IHDR
  0x00, 0x00, 0x07, 0xD0, // width: 2000
  0x00, 0x00, 0x03, 0xE8, // height: 1000
]);

/// 最小 JPEG マジックバイト列。
final Uint8List _validJpegHeader = Uint8List.fromList([
  0xFF,
  0xD8,
  0xFF,
  0xE0,
]);

/// 最小 WebP マジックバイト列。
final Uint8List _validWebpHeader = Uint8List.fromList([
  0x52,
  0x49,
  0x46,
  0x46,
  0x00,
  0x00,
  0x00,
  0x00,
  0x57,
  0x45,
  0x42,
  0x50,
]);

class _PassThroughCompressor implements RecipeImageCompressor {
  @override
  Future<CompressedImageData> compressForUpload({
    required Uint8List bytes,
    required String mimeType,
    int? maxDimension,
  }) async {
    return CompressedImageData(bytes: bytes, mimeType: mimeType);
  }
}

class _FixedOutputCompressor implements RecipeImageCompressor {
  const _FixedOutputCompressor(this.output);
  final CompressedImageData output;

  @override
  Future<CompressedImageData> compressForUpload({
    required Uint8List bytes,
    required String mimeType,
    int? maxDimension,
  }) async {
    return output;
  }
}

/// テスト用の最小 JPEG（SOF0）バイト列を生成する。
Uint8List _buildJpegWithSof0({
  required int width,
  required int height,
  int? exifOrientation,
}) {
  final bytes = <int>[0xFF, 0xD8]; // SOI
  if (exifOrientation != null) {
    // APP1 (EXIF, little-endian, 1 IFD0 entry: Orientation tag 0x0112)
    final app1Payload = <int>[
      0x45, 0x78, 0x69, 0x66, 0x00, 0x00, // Exif\0\0
      0x49, 0x49, // Little-endian ('II')
      0x2A, 0x00, // TIFF magic
      0x08, 0x00, 0x00, 0x00, // IFD0 offset = 8
      0x01, 0x00, // Entry count = 1
      0x12, 0x01, // Tag: Orientation (0x0112)
      0x03, 0x00, // Type: SHORT (3)
      0x01, 0x00, 0x00, 0x00, // Count = 1
      exifOrientation & 0xFF, (exifOrientation >> 8) & 0xFF, 0x00, 0x00,
      0x00, 0x00, 0x00, 0x00, // Next IFD offset = 0
    ];
    final segLen = app1Payload.length + 2;
    bytes.addAll([0xFF, 0xE1, (segLen >> 8) & 0xFF, segLen & 0xFF]);
    bytes.addAll(app1Payload);
  }
  // SOF0 marker
  bytes.addAll([
    0xFF, 0xC0,
    0x00, 0x11, // length = 17
    0x08, // precision
    (height >> 8) & 0xFF, height & 0xFF,
    (width >> 8) & 0xFF, width & 0xFF,
    0x03, // components
    0x01, 0x11, 0x00,
    0x02, 0x11, 0x01,
    0x03, 0x11, 0x01,
  ]);
  return Uint8List.fromList(bytes);
}

/// テスト用の最小 WebP VP8X バイト列を生成する。
Uint8List _buildWebpVp8x({required int width, required int height}) {
  final w = width - 1;
  final h = height - 1;
  final bytes = Uint8List(30);
  bytes.setRange(0, 4, [0x52, 0x49, 0x46, 0x46]); // RIFF
  bytes.setRange(8, 12, [0x57, 0x45, 0x42, 0x50]); // WEBP
  bytes.setRange(12, 16, [0x56, 0x50, 0x38, 0x58]); // VP8X
  bytes[24] = w & 0xFF;
  bytes[25] = (w >> 8) & 0xFF;
  bytes[26] = (w >> 16) & 0xFF;
  bytes[27] = h & 0xFF;
  bytes[28] = (h >> 8) & 0xFF;
  bytes[29] = (h >> 16) & 0xFF;
  return bytes;
}

/// テスト用の最小 WebP VP8L バイト列を生成する。
Uint8List _buildWebpVp8l({required int width, required int height}) {
  final w = width - 1;
  final h = height - 1;
  final bytes = Uint8List(30);
  bytes.setRange(0, 4, [0x52, 0x49, 0x46, 0x46]); // RIFF
  bytes.setRange(8, 12, [0x57, 0x45, 0x42, 0x50]); // WEBP
  bytes.setRange(12, 16, [0x56, 0x50, 0x38, 0x4C]); // VP8L
  bytes[20] = 0x2F;
  bytes[21] = w & 0xFF;
  bytes[22] = ((w >> 8) & 0x3F) | ((h & 0x03) << 6);
  bytes[23] = (h >> 2) & 0xFF;
  bytes[24] = (h >> 10) & 0x0F;
  return bytes;
}

/// テスト用の最小 WebP VP8 (lossy) バイト列を生成する。
Uint8List _buildWebpVp8({required int width, required int height}) {
  final bytes = Uint8List(30);
  bytes.setRange(0, 4, [0x52, 0x49, 0x46, 0x46]); // RIFF
  bytes.setRange(8, 12, [0x57, 0x45, 0x42, 0x50]); // WEBP
  bytes.setRange(12, 16, [0x56, 0x50, 0x38, 0x20]); // VP8 
  bytes[26] = width & 0xFF;
  bytes[27] = (width >> 8) & 0xFF;
  bytes[28] = height & 0xFF;
  bytes[29] = (height >> 8) & 0xFF;
  return bytes;
}

void main() {
  group('recipe_image_utils', () {
    test('inferImageMimeType は reportedMimeType を優先し拡張子にフォールバックする', () {
      expect(
        inferImageMimeType('photo.jpg', reportedMimeType: 'image/png'),
        'image/png',
      );
      expect(
        inferImageMimeType('photo.webp', reportedMimeType: 'image/svg+xml'),
        'image/webp',
      );
      expect(inferImageMimeType('photo.png'), 'image/png');
      expect(inferImageMimeType('photo.unknown'), 'image/jpeg');
    });

    test('normalizeImageMimeType は許可リスト以外を null にする', () {
      expect(normalizeImageMimeType('image/jpg'), 'image/jpeg');
      expect(normalizeImageMimeType('image/png'), 'image/png');
      expect(normalizeImageMimeType('image/webp'), 'image/webp');
      expect(normalizeImageMimeType('image/svg+xml'), isNull);
      expect(normalizeImageMimeType('application/pdf'), isNull);
    });

    test('extensionForImageMimeType は MIME と一致した拡張子を返す', () {
      expect(extensionForImageMimeType('image/jpeg'), 'jpg');
      expect(extensionForImageMimeType('image/webp'), 'webp');
      expect(extensionForImageMimeType('image/png'), 'png');
    });

    test('detectImageMimeTypeFromBytes はマジックバイトで実体形式を判定する', () {
      expect(detectImageMimeTypeFromBytes(_validJpegHeader), 'image/jpeg');
      expect(detectImageMimeTypeFromBytes(_validPngBytes), 'image/png');
      expect(detectImageMimeTypeFromBytes(_validWebpHeader), 'image/webp');
      expect(
        detectImageMimeTypeFromBytes(Uint8List.fromList([1, 2, 3, 4])),
        isNull,
      );
    });

    test('readImageDimensions と targetDimensionsForMaxSide で長辺基準のサイズを計算する', () {
      final dims = readImageDimensions(_validPngBytes);
      expect(dims, isNotNull);
      expect(dims!.width, 2000);
      expect(dims.height, 1000);

      final resized = targetDimensionsForMaxSide(
        width: 2000,
        height: 1000,
        maxDimension: 1024,
      );
      expect(resized.width, 1024);
      expect(resized.height, 512);

      final unchanged = targetDimensionsForMaxSide(
        width: 800,
        height: 600,
        maxDimension: 1024,
      );
      expect(unchanged.width, 800);
      expect(unchanged.height, 600);
    });

    test('FlutterImageCompressor は目標サイズを渡し、サイズ増加時は元データを返す', () async {
      int? capturedWidth;
      int? capturedHeight;
      final compressor = FlutterImageCompressor(
        compressFn: (bytes, {
          required minWidth,
          required minHeight,
          required quality,
          required format,
        }) async {
          capturedWidth = minWidth;
          capturedHeight = minHeight;
          // 元データより大きいサイズを返す
          return Uint8List(bytes.length + 10);
        },
      );

      final result = await compressor.compressForUpload(
        bytes: _validPngBytes,
        mimeType: 'image/png',
      );
      expect(capturedWidth, 1024);
      expect(capturedHeight, 512);
      expect(result.bytes, _validPngBytes);
      expect(result.mimeType, 'image/png');

      // maxDimension を指定した場合はその長辺上限（OCR 用 1600px 等）で計算する
      await compressor.compressForUpload(
        bytes: _validPngBytes,
        mimeType: 'image/png',
        maxDimension: AiConfig.ocrImageMaxDimension,
      );
      expect(capturedWidth, 1600);
      expect(capturedHeight, 800);
    });

    test('readPickedPhoto は XFile からバイト列と MIME を読み取る', () async {
      final file = XFile.fromData(
        _validPngBytes,
        name: 'sample.png',
        mimeType: 'image/png',
      );
      final photo = await readPickedPhoto(file);
      expect(photo.bytes, _validPngBytes);
      expect(photo.mimeType, 'image/png');
      expect(photo.fileName, file.name);
    });

    test('readImageDimensions は JPEG SOF0 と EXIF Orientation 回転を正しく解釈する', () {
      final normalJpeg = _buildJpegWithSof0(width: 1600, height: 1200);
      final normalDims = readImageDimensions(normalJpeg);
      expect(normalDims, isNotNull);
      expect(normalDims!.width, 1600);
      expect(normalDims.height, 1200);

      // Orientation 6 (90°回転): 幅・高さが入れ替わる
      final rotatedJpeg = _buildJpegWithSof0(
        width: 1600,
        height: 1200,
        exifOrientation: 6,
      );
      final rotatedDims = readImageDimensions(rotatedJpeg);
      expect(rotatedDims, isNotNull);
      expect(rotatedDims!.width, 1200);
      expect(rotatedDims.height, 1600);

      // 破損 / 途中切れ JPEG は null を返す
      expect(readImageDimensions(_validJpegHeader), isNull);
      expect(
        readImageDimensions(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xC0, 0x00])),
        isNull,
      );
    });

    test('readImageDimensions は WebP VP8X / VP8L / VP8 および不正データを正しく処理する', () {
      final vp8x = readImageDimensions(_buildWebpVp8x(width: 1024, height: 768));
      expect(vp8x, isNotNull);
      expect(vp8x!.width, 1024);
      expect(vp8x.height, 768);

      final vp8l = readImageDimensions(_buildWebpVp8l(width: 640, height: 480));
      expect(vp8l, isNotNull);
      expect(vp8l!.width, 640);
      expect(vp8l.height, 480);

      final vp8 = readImageDimensions(_buildWebpVp8(width: 800, height: 600));
      expect(vp8, isNotNull);
      expect(vp8!.width, 800);
      expect(vp8.height, 600);

      // 長さ不足・未知チャンク
      expect(readImageDimensions(_validWebpHeader), isNull);
      final unknownChunk = Uint8List.fromList(_buildWebpVp8(width: 1, height: 1))
        ..setRange(12, 16, [0x58, 0x58, 0x58, 0x58]);
      expect(readImageDimensions(unknownChunk), isNull);
    });

    test('FlutterImageCompressor は縮小成功時に image/jpeg を返し、例外や空・不明サイズも安全に処理する', () async {
      // 圧縮成功（サイズ縮小）
      final shrinkingCompressor = FlutterImageCompressor(
        compressFn: (bytes, {
          required minWidth,
          required minHeight,
          required quality,
          required format,
        }) async {
          return _validJpegHeader;
        },
      );
      final shrunk = await shrinkingCompressor.compressForUpload(
        bytes: _validPngBytes,
        mimeType: 'image/png',
      );
      expect(shrunk.bytes, _validJpegHeader);
      expect(shrunk.mimeType, 'image/jpeg');

      // 例外発生時は元データへフォールバック
      final failingCompressor = FlutterImageCompressor(
        compressFn: (bytes, {
          required minWidth,
          required minHeight,
          required quality,
          required format,
        }) async {
          throw Exception('compress failed');
        },
      );
      final fallback = await failingCompressor.compressForUpload(
        bytes: _validPngBytes,
        mimeType: 'image/png',
      );
      expect(fallback.bytes, _validPngBytes);
      expect(fallback.mimeType, 'image/png');

      // 空バイトは圧縮関数を呼ばずにそのまま返す
      var called = false;
      final emptyCheckCompressor = FlutterImageCompressor(
        compressFn: (bytes, {
          required minWidth,
          required minHeight,
          required quality,
          required format,
        }) async {
          called = true;
          return bytes;
        },
      );
      final emptyResult = await emptyCheckCompressor.compressForUpload(
        bytes: Uint8List(0),
        mimeType: 'image/png',
      );
      expect(called, isFalse);
      expect(emptyResult.bytes, isEmpty);

      // readImageDimensions が null の場合はデフォルト目標サイズ 1024x1024 を渡す
      int? defaultWidth;
      int? defaultHeight;
      final unknownDimCompressor = FlutterImageCompressor(
        compressFn: (bytes, {
          required minWidth,
          required minHeight,
          required quality,
          required format,
        }) async {
          defaultWidth = minWidth;
          defaultHeight = minHeight;
          return bytes;
        },
      );
      await unknownDimCompressor.compressForUpload(
        bytes: _validJpegHeader,
        mimeType: 'image/jpeg',
      );
      expect(defaultWidth, AiConfig.uploadImageMaxDimension);
      expect(defaultHeight, AiConfig.uploadImageMaxDimension);
    });

    test('isSafeImageUrl は https:// かつホストありの URL のみ許可する', () {
      expect(isSafeImageUrl('https://example.com/image.jpg'), isTrue);
      expect(isSafeImageUrl('  https://firebasestorage.googleapis.com/a.png  '), isTrue);
      expect(isSafeImageUrl('http://example.com/image.jpg'), isFalse);
      expect(isSafeImageUrl('javascript:alert(1)'), isFalse);
      expect(isSafeImageUrl('/relative/path.png'), isFalse);
      expect(isSafeImageUrl('https://'), isFalse);
      expect(isSafeImageUrl(''), isFalse);
      expect(isSafeImageUrl(null), isFalse);
    });
  });

  group('FirebaseRecipeImageStorage validation', () {
    // 検証エラー経路のテストでは FirebaseStorage インスタンスへのアクセス前に弾かれるため
    // 実際の Storage 実装を呼ぶことなくテスト可能
    FirebaseRecipeImageStorage buildStorage() => FirebaseRecipeImageStorage(
      storage: _FakeFirebaseStorage(),
      compressor: _PassThroughCompressor(),
    );

    test('正常系: 保存パス・contentType・downloadUrl を返す', () async {
      final fakeStorage = _FakeFirebaseStorage();
      final storage = FirebaseRecipeImageStorage(
        storage: fakeStorage,
        compressor: _PassThroughCompressor(),
        nowMillis: () => 1700000000000,
      );

      final uploaded = await storage.uploadRecipeImage(
        uid: 'u1',
        recipeId: 'r1',
        bytes: _validPngBytes,
        mimeType: 'image/png',
      );

      expect(
        uploaded.storagePath,
        'users/u1/recipes/r1_1700000000000.png',
      );
      expect(
        uploaded.downloadUrl,
        'https://example.com/users/u1/recipes/r1_1700000000000.png',
      );
      expect(fakeStorage.lastPath, uploaded.storagePath);
      expect(fakeStorage.lastMetadata?.contentType, 'image/png');
    });

    test('不正な uid / recipeId は RecipeFailure を投げる', () async {
      final storage = buildStorage();

      await expectLater(
        storage.uploadRecipeImage(
          uid: 'a/b',
          recipeId: 'r1',
          bytes: _validPngBytes,
          mimeType: 'image/png',
        ),
        throwsA(isA<RecipeFailure>()),
      );
      await expectLater(
        storage.uploadRecipeImage(
          uid: 'u1',
          recipeId: '..',
          bytes: _validPngBytes,
          mimeType: 'image/png',
        ),
        throwsA(isA<RecipeFailure>()),
      );
      await expectLater(
        storage.uploadRecipeImage(
          uid: 'u1',
          recipeId: 'r1/evil',
          bytes: _validPngBytes,
          mimeType: 'image/png',
        ),
        throwsA(isA<RecipeFailure>()),
      );
    });

    test('空バイト・非対応MIME・マジックバイト不一致・5MB以上は RecipeFailure を投げる', () async {
      final storage = buildStorage();
      final oversizedJpeg = Uint8List(AiConfig.maxUploadImageBytes)
        ..setRange(0, _validJpegHeader.length, _validJpegHeader);

      await expectLater(
        storage.uploadRecipeImage(
          uid: 'u1',
          recipeId: 'r1',
          bytes: Uint8List(0),
          mimeType: 'image/png',
        ),
        throwsA(isA<RecipeFailure>()),
      );
      await expectLater(
        storage.uploadRecipeImage(
          uid: 'u1',
          recipeId: 'r1',
          bytes: _validPngBytes,
          mimeType: 'image/svg+xml',
        ),
        throwsA(isA<RecipeFailure>()),
      );
      await expectLater(
        storage.uploadRecipeImage(
          uid: 'u1',
          recipeId: 'r1',
          bytes: Uint8List.fromList([0x3C, 0x68, 0x74, 0x6D, 0x6C]), // <html
          mimeType: 'image/jpeg',
        ),
        throwsA(isA<RecipeFailure>()),
      );
      await expectLater(
        storage.uploadRecipeImage(
          uid: 'u1',
          recipeId: 'r1',
          bytes: oversizedJpeg,
          mimeType: 'image/jpeg',
        ),
        throwsA(isA<RecipeFailure>()),
      );
    });

    test('deleteByPath は ownerUid のプレフィックス外やパストラバーサルを削除しない', () async {
      final fakeStorage = _FakeFirebaseStorage();
      final storage = FirebaseRecipeImageStorage(
        storage: fakeStorage,
        compressor: _PassThroughCompressor(),
      );

      await storage.deleteByPath(
        'users/other/recipes/a.jpg',
        ownerUid: 'u1',
      );
      await storage.deleteByPath(
        'users/u1/other/a.jpg',
        ownerUid: 'u1',
      );
      await storage.deleteByPath(
        'users/u1/recipes/sub/a.jpg',
        ownerUid: 'u1',
      );
      await storage.deleteByPath(
        'users/u1/recipes/',
        ownerUid: 'u1',
      );
      await storage.deleteByPath(
        'users/u1/recipes/../other/a.jpg',
        ownerUid: 'u1',
      );
      await storage.deleteByPath(
        'users/u1/recipes/a.jpg',
        ownerUid: 'bad/uid',
      );
      expect(fakeStorage.refCalled, isFalse);
    });

    test('mapStorageError は主要コードを日本語メッセージに変換する', () {
      expect(
        FirebaseRecipeImageStorage.mapStorageError(
          FirebaseException(plugin: 'firebase_storage', code: 'permission-denied'),
        ),
        contains('保存権限'),
      );
      expect(
        FirebaseRecipeImageStorage.mapStorageError(
          FirebaseException(plugin: 'firebase_storage', code: 'canceled'),
        ),
        contains('キャンセル'),
      );
      expect(
        FirebaseRecipeImageStorage.mapStorageError(
          FirebaseException(plugin: 'firebase_storage', code: 'unknown'),
        ),
        contains('アップロードに失敗'),
      );
    });

    test('putData / getDownloadURL の例外は RecipeFailure に変換される', () async {
      final putDataFirebaseErr = FirebaseRecipeImageStorage(
        storage: _FakeFirebaseStorage(
          putDataError: FirebaseException(
            plugin: 'firebase_storage',
            code: 'permission-denied',
          ),
        ),
        compressor: _PassThroughCompressor(),
      );
      await expectLater(
        putDataFirebaseErr.uploadRecipeImage(
          uid: 'u1',
          recipeId: 'r1',
          bytes: _validPngBytes,
          mimeType: 'image/png',
        ),
        throwsA(
          isA<RecipeFailure>().having((e) => e.message, 'message', contains('保存権限')),
        ),
      );

      final genericErr = FirebaseRecipeImageStorage(
        storage: _FakeFirebaseStorage(
          getDownloadUrlError: Exception('network down'),
        ),
        compressor: _PassThroughCompressor(),
      );
      await expectLater(
        genericErr.uploadRecipeImage(
          uid: 'u1',
          recipeId: 'r1',
          bytes: _validPngBytes,
          mimeType: 'image/png',
        ),
        throwsA(isA<RecipeFailure>()),
      );
    });

    test('圧縮後に5MB以上またはマジックバイト不正になった場合は RecipeFailure を投げる', () async {
      final oversizedCompressed = Uint8List(AiConfig.maxUploadImageBytes)
        ..setRange(0, _validJpegHeader.length, _validJpegHeader);
      final oversizedStorage = FirebaseRecipeImageStorage(
        storage: _FakeFirebaseStorage(),
        compressor: _FixedOutputCompressor(
          CompressedImageData(
            bytes: oversizedCompressed,
            mimeType: 'image/jpeg',
          ),
        ),
      );
      await expectLater(
        oversizedStorage.uploadRecipeImage(
          uid: 'u1',
          recipeId: 'r1',
          bytes: _validPngBytes,
          mimeType: 'image/png',
        ),
        throwsA(
          isA<RecipeFailure>().having((e) => e.message, 'message', contains('5MB')),
        ),
      );

      final invalidMagicStorage = FirebaseRecipeImageStorage(
        storage: _FakeFirebaseStorage(),
        compressor: _FixedOutputCompressor(
          CompressedImageData(
            bytes: Uint8List.fromList([0x00, 0x01, 0x02, 0x03]),
            mimeType: 'image/jpeg',
          ),
        ),
      );
      await expectLater(
        invalidMagicStorage.uploadRecipeImage(
          uid: 'u1',
          recipeId: 'r1',
          bytes: _validPngBytes,
          mimeType: 'image/png',
        ),
        throwsA(
          isA<RecipeFailure>().having((e) => e.message, 'message', contains('形式')),
        ),
      );
    });

    test('deleteByPath は正常削除および object-not-found / その他 FirebaseException を安全に処理する', () async {
      final fakeStorage = _FakeFirebaseStorage();
      final storage = FirebaseRecipeImageStorage(
        storage: fakeStorage,
        compressor: _PassThroughCompressor(),
      );
      await storage.deleteByPath('users/u1/recipes/r1.jpg', ownerUid: 'u1');
      expect(fakeStorage.deletedPaths, ['users/u1/recipes/r1.jpg']);

      final notFoundStorage = FirebaseRecipeImageStorage(
        storage: _FakeFirebaseStorage(
          deleteError: FirebaseException(
            plugin: 'firebase_storage',
            code: 'object-not-found',
          ),
        ),
        compressor: _PassThroughCompressor(),
      );
      await expectLater(
        notFoundStorage.deleteByPath('users/u1/recipes/missing.jpg', ownerUid: 'u1'),
        completes,
      );

      final deniedStorage = FirebaseRecipeImageStorage(
        storage: _FakeFirebaseStorage(
          deleteError: FirebaseException(
            plugin: 'firebase_storage',
            code: 'permission-denied',
          ),
        ),
        compressor: _PassThroughCompressor(),
      );
      await expectLater(
        deniedStorage.deleteByPath('users/u1/recipes/denied.jpg', ownerUid: 'u1'),
        completes,
      );
    });
  });

  group('RecipeImageUpdater', () {
    test('userPhoto 指定時は saveGeneratedThumbnail / createRecipeWithOptionalThumbnail で imagePrompt を null にする', () async {
      final repo = _RecordingRecipeRepository();
      final storage = _FakeRecipeImageStorage();
      final container = ProviderContainer(
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeAuthUser()),
          ),
          recipeRepositoryProvider.overrideWithValue(repo),
          recipeImageStorageProvider.overrideWithValue(storage),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(authStateChangesProvider, (_, _) {});
      addTearDown(sub.close);
      await container.read(authStateChangesProvider.future);

      final updater = container.read(recipeImageUpdaterProvider);
      const recipe = Recipe(
        id: 'r1',
        title: 'テスト',
        sourceType: RecipeSourceType.web,
      );

      await updater.saveGeneratedThumbnail(
        recipe: recipe,
        bytes: _validPngBytes,
        mimeType: 'image/png',
        prompt: 'should-be-null',
        imageSource: RecipeImageSource.userPhoto,
      );
      expect(repo.lastImageSource, RecipeImageSource.userPhoto);
      expect(repo.lastImagePrompt, isNull);

      await updater.createRecipeWithOptionalThumbnail(
        recipe: recipe,
        thumbnail: GeneratedRecipeImage(
          bytes: _validPngBytes,
          mimeType: 'image/png',
          prompt: 'should-also-be-null',
        ),
        imageSource: RecipeImageSource.userPhoto,
      );
      expect(repo.lastImageSource, RecipeImageSource.userPhoto);
      expect(repo.lastImagePrompt, isNull);
    });
  });
}

class _FakeAuthUser extends Fake implements User {
  @override
  String get uid => 'u1';
}

class _FakeRecipeImageStorage implements RecipeImageStorage {
  @override
  Future<UploadedRecipeImage> uploadRecipeImage({
    required String uid,
    required String recipeId,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    return UploadedRecipeImage(
      downloadUrl: 'https://example.com/$recipeId.png',
      storagePath: 'users/$uid/recipes/$recipeId.png',
    );
  }

  @override
  Future<void> deleteByPath(String storagePath, {required String ownerUid}) async {}
}

class _RecordingRecipeRepository implements RecipeRepository {
  RecipeImageSource? lastImageSource;
  String? lastImagePrompt;

  @override
  Future<String> createRecipe(String uid, Recipe recipe) async => 'created_1';

  @override
  Future<void> updateRecipeImage(
    String uid, {
    required String recipeId,
    required String imageUrl,
    required String imageStoragePath,
    required RecipeImageSource imageSource,
    String? imagePrompt,
  }) async {
    lastImageSource = imageSource;
    lastImagePrompt = imagePrompt;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFirebaseStorage implements FirebaseStorage {
  _FakeFirebaseStorage({
    this.putDataError,
    this.getDownloadUrlError,
    this.deleteError,
  });

  final Object? putDataError;
  final Object? getDownloadUrlError;
  final Object? deleteError;
  bool refCalled = false;
  String? lastPath;
  SettableMetadata? lastMetadata;
  final List<String> deletedPaths = [];

  @override
  Reference ref([String? path]) {
    refCalled = true;
    lastPath = path;
    return _FakeReference(this, path ?? '');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeReference implements Reference {
  _FakeReference(this._storage, this._path);

  final _FakeFirebaseStorage _storage;
  final String _path;

  @override
  UploadTask putData(Uint8List data, [SettableMetadata? metadata]) {
    if (_storage.putDataError != null) {
      throw _storage.putDataError!;
    }
    _storage.lastMetadata = metadata;
    return _FakeUploadTask();
  }

  @override
  Future<String> getDownloadURL() async {
    if (_storage.getDownloadUrlError != null) {
      throw _storage.getDownloadUrlError!;
    }
    return 'https://example.com/$_path';
  }

  @override
  Future<void> delete() async {
    if (_storage.deleteError != null) {
      throw _storage.deleteError!;
    }
    _storage.deletedPaths.add(_path);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeUploadTask extends Fake implements UploadTask {
  @override
  Future<S> then<S>(
    FutureOr<S> Function(TaskSnapshot value) onValue, {
    Function? onError,
  }) async {
    return onValue(_FakeTaskSnapshot());
  }
}

class _FakeTaskSnapshot extends Fake implements TaskSnapshot {}
