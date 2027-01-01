import 'dart:async';
import 'dart:typed_data';

import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_storage.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_utils.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';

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
  }) async {
    return CompressedImageData(bytes: bytes, mimeType: mimeType);
  }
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
  });
}

class _FakeFirebaseStorage implements FirebaseStorage {
  bool refCalled = false;
  String? lastPath;
  SettableMetadata? lastMetadata;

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
    _storage.lastMetadata = metadata;
    return _FakeUploadTask();
  }

  @override
  Future<String> getDownloadURL() async => 'https://example.com/$_path';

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
