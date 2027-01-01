import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:recipe_pocket/core/constants/firestore_collections.dart';
import 'package:recipe_pocket/features/auth/domain/app_user.dart';

/// AI 利用回数（`users/{uid}.monthlyAiUsage`）をカウントする抽象インターフェース。
abstract interface class AiUsageTracker {
  /// レシピ抽出回数をインクリメントする。
  Future<void> recordExtractUsage(String uid);

  /// サムネイル画像生成回数をインクリメントする。
  ///
  /// 一括生成時はトランザクション競合を避けるため [count] でまとめて加算する。
  Future<void> recordImageGenUsage(String uid, {int count = 1});
}

/// Cloud Firestore トランザクションを用いて `monthlyAiUsage` を安全に加算する実装。
///
/// 月替わり時はカウントを 0 にリセットしたうえで新月の回数を 1 として記録する。
/// NOTE: クライアント側の端末時刻とソフトリミットに基づく MVP 実装であり、
/// 課金上限を厳格に強制する場合は Cloud Functions 経由でのサーバー側カウント・
/// クォータ制御および App Check Enforcement への移行を行うこと。
class FirestoreAiUsageTracker implements AiUsageTracker {
  FirestoreAiUsageTracker({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;

  @override
  Future<void> recordExtractUsage(String uid) {
    return _increment(uid, isImageGen: false, count: 1);
  }

  @override
  Future<void> recordImageGenUsage(String uid, {int count = 1}) {
    return _increment(uid, isImageGen: true, count: count);
  }

  Future<void> _increment(
    String uid, {
    required bool isImageGen,
    required int count,
  }) async {
    if (count <= 0 ||
        uid.isEmpty ||
        uid.contains('/') ||
        uid == '.' ||
        uid == '..') {
      return;
    }

    final currentYearMonth = MonthlyAiUsage.currentEmpty().yearMonth;
    final userRef = _firestore.collection(FirestoreCollections.users).doc(uid);

    try {
      var createdInitialDoc = false;
      await _firestore.runTransaction((transaction) async {
        final snapshot = await transaction.get(userRef);
        if (!snapshot.exists) {
          // firestore.rules の allow create は monthlyAiUsage 全カウント 0 を必須としているため、
          // まず 0 初期化ドキュメントを作成し、直後のトランザクションでカウントを加算する。
          // NOTE: 通常はサインイン時に AuthService が users/{uid} を作成済みのためのフォールバック。
          // 1 回目と 2 回目の間でアプリ終了・切断が起きた場合は 0 初期化のみ残って当回分が欠落し得るが、
          // MVP のベストエフォート記録として許容する（厳格保証は Cloud Functions 移行時に対応）。
          transaction.set(userRef, {
            'monthlyAiUsage': MonthlyAiUsage(yearMonth: currentYearMonth).toMap(),
            'createdAt': FieldValue.serverTimestamp(),
            'updatedAt': FieldValue.serverTimestamp(),
          });
          createdInitialDoc = true;
          return;
        }
        final data = snapshot.data() ?? const <String, dynamic>{};
        final next = _computeNextUsage(
          data['monthlyAiUsage'],
          currentYearMonth: currentYearMonth,
          isImageGen: isImageGen,
          count: count,
        );

        transaction.update(userRef, {
          'monthlyAiUsage': next.toMap(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      });

      if (createdInitialDoc) {
        await _firestore.runTransaction((transaction) async {
          final snapshot = await transaction.get(userRef);
          if (!snapshot.exists) {
            return;
          }
          final data = snapshot.data() ?? const <String, dynamic>{};
          final next = _computeNextUsage(
            data['monthlyAiUsage'],
            currentYearMonth: currentYearMonth,
            isImageGen: isImageGen,
            count: count,
          );
          transaction.update(userRef, {
            'monthlyAiUsage': next.toMap(),
            'updatedAt': FieldValue.serverTimestamp(),
          });
        });
      }
    } catch (e) {
      // 利用回数更新の失敗で本来のレシピ登録・画像生成体験は止めない
      if (kDebugMode) {
        debugPrint('recordAiUsage failed: $e');
      }
    }
  }

  /// 既存の `monthlyAiUsage` フィールドから安全に次状態を計算する。
  MonthlyAiUsage _computeNextUsage(
    Object? rawUsage, {
    required String currentYearMonth,
    required bool isImageGen,
    required int count,
  }) {
    final existing = MonthlyAiUsage.fromMap(
      rawUsage is Map ? Map<String, dynamic>.from(rawUsage) : null,
    );
    final isSameMonth = existing.yearMonth == currentYearMonth;
    return isSameMonth
        ? existing.copyWith(
            extractCount: existing.extractCount + (isImageGen ? 0 : count),
            imageGenCount: existing.imageGenCount + (isImageGen ? count : 0),
          )
        : MonthlyAiUsage(
            yearMonth: currentYearMonth,
            extractCount: isImageGen ? 0 : count,
            imageGenCount: isImageGen ? count : 0,
          );
  }
}
