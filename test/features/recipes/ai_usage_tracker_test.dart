// ignore_for_file: subtype_of_sealed_class

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_pocket/features/auth/domain/app_user.dart';
import 'package:recipe_pocket/features/recipes/data/ai_usage_tracker.dart';

class _FakeDocumentReference extends Fake
    implements DocumentReference<Map<String, dynamic>> {
  _FakeDocumentReference(this.path);

  @override
  final String path;
}

class _FakeCollectionReference extends Fake
    implements CollectionReference<Map<String, dynamic>> {
  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) {
    return _FakeDocumentReference('users/$path');
  }
}

class _FakeDocumentSnapshot extends Fake
    implements DocumentSnapshot<Map<String, dynamic>> {
  _FakeDocumentSnapshot({required this.exists, this.rawData});

  @override
  bool exists;
  Map<String, dynamic>? rawData;

  @override
  Map<String, dynamic>? data() => rawData;
}

class _FakeTransaction extends Fake implements Transaction {
  _FakeTransaction(this._snapshot);

  final _FakeDocumentSnapshot _snapshot;
  Map<String, dynamic>? updatedData;
  Map<String, dynamic>? setData;
  int updateCallCount = 0;
  int setCallCount = 0;

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(
    DocumentReference<T> documentReference,
  ) async {
    return _snapshot as DocumentSnapshot<T>;
  }

  @override
  Transaction set<T>(
    DocumentReference<T> documentReference,
    T data, [
    SetOptions? options,
  ]) {
    setCallCount++;
    setData = (data as Map).cast<String, dynamic>();
    _snapshot
      ..exists = true
      ..rawData = setData;
    return this;
  }

  @override
  Transaction update(
    DocumentReference<Object?> documentReference,
    Map<Object, Object?> data,
  ) {
    updateCallCount++;
    updatedData = data.cast<String, dynamic>();
    return this;
  }
}

class _FakeFirebaseFirestore extends Fake implements FirebaseFirestore {
  _FakeFirebaseFirestore({
    required this.snapshot,
    this.shouldThrow = false,
    this.throwOnAttempt,
  });

  final _FakeDocumentSnapshot snapshot;
  final bool shouldThrow;
  final int? throwOnAttempt;
  int runTransactionCount = 0;
  _FakeTransaction? lastTransaction;

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    return _FakeCollectionReference();
  }

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    runTransactionCount++;
    if (shouldThrow || runTransactionCount == throwOnAttempt) {
      throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    }
    final tx = _FakeTransaction(snapshot);
    lastTransaction = tx;
    return transactionHandler(tx);
  }
}

void main() {
  final currentYearMonth = MonthlyAiUsage.currentEmpty().yearMonth;

  test('同月の抽出回数・画像生成回数（count指定）を正しく加算する', () async {
    final fakeDb = _FakeFirebaseFirestore(
      snapshot: _FakeDocumentSnapshot(
        exists: true,
        rawData: {
          'monthlyAiUsage': {
            'yearMonth': currentYearMonth,
            'extractCount': 2,
            'imageGenCount': 5,
            'nutritionCount': 1,
          },
        },
      ),
    );
    final tracker = FirestoreAiUsageTracker(firestore: fakeDb);

    await tracker.recordExtractUsage('u1');
    final extractMap =
        fakeDb.lastTransaction!.updatedData!['monthlyAiUsage']
            as Map<String, dynamic>;
    expect(extractMap['yearMonth'], currentYearMonth);
    expect(extractMap['extractCount'], 3);
    expect(extractMap['imageGenCount'], 5);
    expect(extractMap['nutritionCount'], 1);

    await tracker.recordImageGenUsage('u1', count: 3);
    final imageMap =
        fakeDb.lastTransaction!.updatedData!['monthlyAiUsage']
            as Map<String, dynamic>;
    expect(imageMap['extractCount'], 2);
    expect(imageMap['imageGenCount'], 8);
    expect(imageMap['nutritionCount'], 1);
  });

  test('月替わり時はカウントをリセットして新月分のみ記録する', () async {
    final fakeDb = _FakeFirebaseFirestore(
      snapshot: _FakeDocumentSnapshot(
        exists: true,
        rawData: {
          'monthlyAiUsage': {
            'yearMonth': '2020-01',
            'extractCount': 50,
            'imageGenCount': 40,
            'nutritionCount': 10,
          },
        },
      ),
    );
    final tracker = FirestoreAiUsageTracker(firestore: fakeDb);

    await tracker.recordImageGenUsage('u1', count: 2);
    final map =
        fakeDb.lastTransaction!.updatedData!['monthlyAiUsage']
            as Map<String, dynamic>;
    expect(map['yearMonth'], currentYearMonth);
    expect(map['extractCount'], 0);
    expect(map['imageGenCount'], 2);
    expect(map['nutritionCount'], 0);
  });

  test('ドキュメント未存在時は0初期化作成後に加算更新する', () async {
    final fakeDb = _FakeFirebaseFirestore(
      snapshot: _FakeDocumentSnapshot(exists: false),
    );
    final tracker = FirestoreAiUsageTracker(firestore: fakeDb);

    await tracker.recordExtractUsage('u1');
    expect(fakeDb.runTransactionCount, 2);
    expect(fakeDb.lastTransaction!.updateCallCount, 1);
    final extractMap =
        fakeDb.lastTransaction!.updatedData!['monthlyAiUsage']
            as Map<String, dynamic>;
    expect(extractMap['yearMonth'], currentYearMonth);
    expect(extractMap['extractCount'], 1);
    expect(extractMap['imageGenCount'], 0);
    expect(extractMap['nutritionCount'], 0);
  });

  test('monthlyAiUsage が不正な型でも安全に当月分として加算更新する', () async {
    final fakeDb = _FakeFirebaseFirestore(
      snapshot: _FakeDocumentSnapshot(
        exists: true,
        rawData: {'monthlyAiUsage': 'invalid'},
      ),
    );
    final tracker = FirestoreAiUsageTracker(firestore: fakeDb);

    await tracker.recordImageGenUsage('u1', count: 2);
    final imageMap =
        fakeDb.lastTransaction!.updatedData!['monthlyAiUsage']
            as Map<String, dynamic>;
    expect(imageMap['yearMonth'], currentYearMonth);
    expect(imageMap['extractCount'], 0);
    expect(imageMap['imageGenCount'], 2);
    expect(imageMap['nutritionCount'], 0);
  });

  test('不正な uid や count <= 0 ではトランザクションを開始しない', () async {
    final fakeDb = _FakeFirebaseFirestore(
      snapshot: _FakeDocumentSnapshot(exists: true),
    );
    final tracker = FirestoreAiUsageTracker(firestore: fakeDb);

    await tracker.recordExtractUsage('');
    await tracker.recordExtractUsage('a/b');
    await tracker.recordExtractUsage('..');
    await tracker.recordImageGenUsage('u1', count: 0);
    await tracker.recordImageGenUsage('u1', count: -1);

    expect(fakeDb.runTransactionCount, 0);
  });

  test('トランザクション例外が発生しても呼び出し元へ投げずに握りつぶす', () async {
    final fakeDb = _FakeFirebaseFirestore(
      snapshot: _FakeDocumentSnapshot(exists: true),
      shouldThrow: true,
    );
    final tracker = FirestoreAiUsageTracker(firestore: fakeDb);

    await expectLater(tracker.recordExtractUsage('u1'), completes);
    await expectLater(tracker.recordImageGenUsage('u1', count: 2), completes);
  });

  test('ドキュメント未存在時の2回目トランザクションで例外が起きても呼び出し元へ投げない', () async {
    final fakeDb = _FakeFirebaseFirestore(
      snapshot: _FakeDocumentSnapshot(exists: false),
      throwOnAttempt: 2,
    );
    final tracker = FirestoreAiUsageTracker(firestore: fakeDb);

    await expectLater(tracker.recordExtractUsage('u1'), completes);
    expect(fakeDb.runTransactionCount, 2);
  });

  test('recordImageGenUsage のデフォルト count: 1 でも月替わりリセット後に 1 として記録される', () async {
    final fakeDb = _FakeFirebaseFirestore(
      snapshot: _FakeDocumentSnapshot(
        exists: true,
        rawData: {
          'monthlyAiUsage': {
            'yearMonth': '2020-01',
            'extractCount': 9,
            'imageGenCount': 7,
            'nutritionCount': 3,
          },
        },
      ),
    );
    final tracker = FirestoreAiUsageTracker(firestore: fakeDb);

    await tracker.recordImageGenUsage('u1');
    final map =
        fakeDb.lastTransaction!.updatedData!['monthlyAiUsage']
            as Map<String, dynamic>;
    expect(map['yearMonth'], currentYearMonth);
    expect(map['extractCount'], 0);
    expect(map['imageGenCount'], 1);
    expect(map['nutritionCount'], 0);
  });

  test('一部カウントのみ欠落・非数値でも正常なカウントを保持して加算更新する', () async {
    final fakeDb = _FakeFirebaseFirestore(
      snapshot: _FakeDocumentSnapshot(
        exists: true,
        rawData: {
          'monthlyAiUsage': {
            'yearMonth': currentYearMonth,
            'extractCount': 'bad',
            'imageGenCount': 4,
            // nutritionCount は欠落
          },
        },
      ),
    );
    final tracker = FirestoreAiUsageTracker(firestore: fakeDb);

    await tracker.recordExtractUsage('u1');
    final map =
        fakeDb.lastTransaction!.updatedData!['monthlyAiUsage']
            as Map<String, dynamic>;
    expect(map['yearMonth'], currentYearMonth);
    expect(map['extractCount'], 1);
    expect(map['imageGenCount'], 4);
    expect(map['nutritionCount'], 0);
  });
}
