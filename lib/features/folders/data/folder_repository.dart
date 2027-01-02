import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:recipe_pocket/core/constants/firestore_collections.dart';
import 'package:recipe_pocket/features/folders/domain/folder.dart';
import 'package:recipe_pocket/features/folders/domain/folder_validator.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';

/// フォルダ操作時に発生するユーザー向けエラー。
class FolderFailure implements Exception {
  const FolderFailure(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => message;
}

/// Cloud Firestore の `users/{uid}/folders` を扱うリポジトリ。
class FolderRepository {
  FolderRepository({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;

  /// Firestore の WriteBatch 1回あたりの最大操作件数。
  static const int maxBatchSize = 500;

  final FirebaseFirestore _firestore;

  CollectionReference<Map<String, dynamic>> _foldersCollection(String uid) {
    return _firestore
        .collection(FirestoreCollections.users)
        .doc(uid)
        .collection(FirestoreCollections.folders);
  }

  CollectionReference<Map<String, dynamic>> _recipesCollection(String uid) {
    return _firestore
        .collection(FirestoreCollections.users)
        .doc(uid)
        .collection(FirestoreCollections.recipes);
  }

  /// ユーザーのフォルダ一覧を `sortOrder` 昇順でリアルタイム購読する。
  Stream<List<RecipeFolder>> watchFolders(String uid) {
    if (!RecipeRepository.isValidDocumentId(uid)) {
      return Stream.error(const FolderFailure('ユーザーIDが不正です。'));
    }
    return _foldersCollection(uid)
        .orderBy('sortOrder')
        .snapshots()
        .map(
          (snapshot) => snapshot.docs
              .map(RecipeFolder.fromFirestore)
              .toList(growable: false),
        );
  }

  /// 指定されたフォルダ1件をリアルタイム購読する。
  Stream<RecipeFolder?> watchFolder(String uid, String folderId) {
    if (!RecipeRepository.isValidDocumentId(uid)) {
      return Stream.error(const FolderFailure('ユーザーIDが不正です。'));
    }
    if (!RecipeRepository.isValidDocumentId(folderId)) {
      return Stream.error(const FolderFailure('対象のフォルダIDが不正です。'));
    }
    return _foldersCollection(uid).doc(folderId).snapshots().map((doc) {
      if (!doc.exists) {
        return null;
      }
      return RecipeFolder.fromFirestore(doc);
    });
  }

  /// 新規フォルダを作成し、採番されたドキュメントIDを返す。
  Future<String> createFolder(String uid, RecipeFolder folder) async {
    if (!RecipeRepository.isValidDocumentId(uid)) {
      throw const FolderFailure('ユーザーIDが不正です。');
    }
    _validateForSave(folder);

    try {
      final docRef = _foldersCollection(uid).doc();
      final payload = folder.copyWith(id: docRef.id).toFirestoreMap()
        ..['createdAt'] = FieldValue.serverTimestamp()
        ..['updatedAt'] = FieldValue.serverTimestamp();

      await docRef.set(payload);
      return docRef.id;
    } on FirebaseException catch (e) {
      throw _mapFirebaseException(e, fallback: 'フォルダの作成に失敗しました。');
    } catch (_) {
      throw const FolderFailure('フォルダの作成に失敗しました。時間をおいて再試行してください。');
    }
  }

  /// 既存フォルダの名前・アイコン・テーマカラーを更新する。
  Future<void> updateFolder(String uid, RecipeFolder folder) async {
    if (!RecipeRepository.isValidDocumentId(uid)) {
      throw const FolderFailure('ユーザーIDが不正です。');
    }
    if (!RecipeRepository.isValidDocumentId(folder.id)) {
      throw const FolderFailure('更新対象のフォルダが見つかりません。');
    }
    _validateForSave(folder);

    try {
      final payload = folder.toEditableFirestoreMap()
        ..['updatedAt'] = FieldValue.serverTimestamp();
      await _foldersCollection(uid).doc(folder.id).update(payload);
    } on FirebaseException catch (e) {
      throw _mapFirebaseException(e, fallback: 'フォルダの更新に失敗しました。');
    } catch (_) {
      throw const FolderFailure('フォルダの更新に失敗しました。時間をおいて再試行してください。');
    }
  }

  /// フォルダの並び順（`sortOrder`）を一括更新する。
  Future<void> reorderFolders(String uid, List<String> orderedFolderIds) async {
    if (!RecipeRepository.isValidDocumentId(uid)) {
      throw const FolderFailure('ユーザーIDが不正です。');
    }
    if (orderedFolderIds.isEmpty) {
      return;
    }
    final uniqueOrderedIds = orderedFolderIds.toSet().toList(growable: false);
    for (final folderId in uniqueOrderedIds) {
      if (!RecipeRepository.isValidDocumentId(folderId)) {
        throw const FolderFailure('並び替え対象のフォルダが見つかりません。');
      }
    }

    try {
      final collection = _foldersCollection(uid);
      for (var i = 0; i < uniqueOrderedIds.length; i += maxBatchSize) {
        final end = (i + maxBatchSize < uniqueOrderedIds.length)
            ? i + maxBatchSize
            : uniqueOrderedIds.length;
        final batch = _firestore.batch();
        for (var j = i; j < end; j++) {
          batch.update(collection.doc(uniqueOrderedIds[j]), {
            'sortOrder': j,
            'updatedAt': FieldValue.serverTimestamp(),
          });
        }
        await batch.commit();
      }
    } on FirebaseException catch (e) {
      throw _mapFirebaseException(e, fallback: 'フォルダの並び替えに失敗しました。');
    } catch (_) {
      throw const FolderFailure('フォルダの並び替えに失敗しました。時間をおいて再試行してください。');
    }
  }

  /// フォルダを安全に削除する。
  ///
  /// 所属するレシピ自体は削除せず、各レシピの `folderIds` から [folderId] のみを取り除く。
  Future<void> deleteFolder(String uid, String folderId) async {
    if (!RecipeRepository.isValidDocumentId(uid)) {
      throw const FolderFailure('ユーザーIDが不正です。');
    }
    if (!RecipeRepository.isValidDocumentId(folderId)) {
      throw const FolderFailure('削除対象のフォルダが見つかりません。');
    }

    try {
      final linkedSnapshot = await _recipesCollection(uid)
          .where('folderIds', arrayContains: folderId)
          .get();
      final linkedDocs = linkedSnapshot.docs;
      final folderRef = _foldersCollection(uid).doc(folderId);

      // 関連レシピ更新＋フォルダ削除が1バッチ（500件上限）に収まる場合はアトミックに実行する
      if (linkedDocs.length < maxBatchSize) {
        final batch = _firestore.batch();
        for (final doc in linkedDocs) {
          batch.update(doc.reference, {
            'folderIds': FieldValue.arrayRemove([folderId]),
            'updatedAt': FieldValue.serverTimestamp(),
          });
        }
        batch.delete(folderRef);
        await batch.commit();
        return;
      }

      // 500件以上の場合のみ分割実行し、全参照解除が完了してからフォルダ本体を削除する
      for (var i = 0; i < linkedDocs.length; i += maxBatchSize) {
        final end = (i + maxBatchSize < linkedDocs.length)
            ? i + maxBatchSize
            : linkedDocs.length;
        final batch = _firestore.batch();
        for (var j = i; j < end; j++) {
          batch.update(linkedDocs[j].reference, {
            'folderIds': FieldValue.arrayRemove([folderId]),
            'updatedAt': FieldValue.serverTimestamp(),
          });
        }
        await batch.commit();
      }

      await folderRef.delete();
    } on FirebaseException catch (e) {
      throw _mapFirebaseException(e, fallback: 'フォルダの削除に失敗しました。');
    } catch (_) {
      throw const FolderFailure('フォルダの削除に失敗しました。時間をおいて再試行してください。');
    }
  }

  void _validateForSave(RecipeFolder folder) {
    final error = FolderValidator.validateForSave(folder);
    if (error != null) {
      throw FolderFailure(error);
    }
  }

  FolderFailure _mapFirebaseException(
    FirebaseException error, {
    required String fallback,
  }) {
    switch (error.code) {
      case 'permission-denied':
        return FolderFailure('保存権限がありません。再度ログインしてください。', code: error.code);
      case 'unavailable':
        return FolderFailure(
          'ネットワークに接続できませんでした。接続を確認して再試行してください。',
          code: error.code,
        );
      case 'not-found':
        return FolderFailure('対象のフォルダが見つかりませんでした。', code: error.code);
      default:
        return FolderFailure(fallback, code: error.code);
    }
  }
}
