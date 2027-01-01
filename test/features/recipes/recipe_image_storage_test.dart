import 'dart:typed_data';

import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_storage.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_utils.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';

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
  });

  group('FirebaseRecipeImageStorage validation', () {
    // 検証エラー経路のテストでは FirebaseStorage インスタンスへのアクセス前に弾かれるため
    // 実際の Storage 実装を呼ぶことなくテスト可能
    FirebaseRecipeImageStorage buildStorage() => FirebaseRecipeImageStorage(
      storage: _FakeFirebaseStorage(),
      compressor: _PassThroughCompressor(),
    );

    test('不正な uid / recipeId は RecipeFailure を投げる', () async {
      final storage = buildStorage();
      final bytes = Uint8List.fromList([1, 2, 3]);

      await expectLater(
        storage.uploadRecipeImage(
          uid: 'a/b',
          recipeId: 'r1',
          bytes: bytes,
          mimeType: 'image/png',
        ),
        throwsA(isA<RecipeFailure>()),
      );
      await expectLater(
        storage.uploadRecipeImage(
          uid: 'u1',
          recipeId: '..',
          bytes: bytes,
          mimeType: 'image/png',
        ),
        throwsA(isA<RecipeFailure>()),
      );
      await expectLater(
        storage.uploadRecipeImage(
          uid: 'u1',
          recipeId: 'r1/evil',
          bytes: bytes,
          mimeType: 'image/png',
        ),
        throwsA(isA<RecipeFailure>()),
      );
    });

    test('空バイト・非対応MIME・5MB以上は RecipeFailure を投げる', () async {
      final storage = buildStorage();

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
          bytes: Uint8List.fromList([1, 2, 3]),
          mimeType: 'image/svg+xml',
        ),
        throwsA(isA<RecipeFailure>()),
      );
      await expectLater(
        storage.uploadRecipeImage(
          uid: 'u1',
          recipeId: 'r1',
          bytes: Uint8List(AiConfig.maxUploadImageBytes),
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

  @override
  Reference ref([String? path]) {
    refCalled = true;
    throw UnimplementedError();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
