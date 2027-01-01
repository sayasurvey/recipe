import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_pocket/features/auth/domain/app_user.dart';

// ignore: subtype_of_sealed_class
class _FakeDocumentSnapshot extends Fake
    implements DocumentSnapshot<Map<String, dynamic>> {
  _FakeDocumentSnapshot(this.id, this._data);

  @override
  final String id;
  final Map<String, dynamic>? _data;

  @override
  Map<String, dynamic>? data() => _data;
}

void main() {
  group('MonthlyAiUsage', () {
    test('currentEmpty は YYYY-MM 形式のゼロ初期化オブジェクトを生成する', () {
      final usage = MonthlyAiUsage.currentEmpty(DateTime(2026, 3, 15));

      expect(usage.yearMonth, '2026-03');
      expect(usage.extractCount, 0);
      expect(usage.imageGenCount, 0);
      expect(usage.nutritionCount, 0);
    });

    test('fromMap は null の場合に当月の空オブジェクトを返す', () {
      final usage = MonthlyAiUsage.fromMap(null);

      expect(usage.yearMonth, matches(RegExp(r'^\d{4}-\d{2}$')));
      expect(usage.extractCount, 0);
      expect(usage.imageGenCount, 0);
      expect(usage.nutritionCount, 0);
    });

    test('fromMap と toMap で値が正しく変換される', () {
      final usage = MonthlyAiUsage.fromMap({
        'yearMonth': '2026-12',
        'extractCount': 5,
        'imageGenCount': 2.0,
        'nutritionCount': null,
      });

      expect(usage.yearMonth, '2026-12');
      expect(usage.extractCount, 5);
      expect(usage.imageGenCount, 2);
      expect(usage.nutritionCount, 0);
      expect(usage.toMap(), {
        'yearMonth': '2026-12',
        'extractCount': 5,
        'imageGenCount': 2,
        'nutritionCount': 0,
      });
    });

    test('copyWith と等価比較・hashCode が正しく動作する', () {
      const base = MonthlyAiUsage(
        yearMonth: '2026-12',
        extractCount: 1,
        imageGenCount: 2,
        nutritionCount: 3,
      );
      const same = MonthlyAiUsage(
        yearMonth: '2026-12',
        extractCount: 1,
        imageGenCount: 2,
        nutritionCount: 3,
      );
      final updated = base.copyWith(extractCount: 4);

      expect(base, equals(same));
      expect(base.hashCode, equals(same.hashCode));
      expect(updated.extractCount, 4);
      expect(updated.imageGenCount, 2);
      expect(updated, isNot(equals(base)));
    });

    test('forCurrentMonth は当月ならそのまま返し、別月なら当月の0回を返す', () {
      const prev = MonthlyAiUsage(
        yearMonth: '2026-12',
        extractCount: 5,
        imageGenCount: 3,
        nutritionCount: 1,
      );

      final sameMonth = prev.forCurrentMonth(DateTime(2026, 12, 31));
      expect(sameMonth, equals(prev));

      final nextMonth = prev.forCurrentMonth(DateTime(2027, 1, 1));
      expect(nextMonth.yearMonth, '2027-01');
      expect(nextMonth.extractCount, 0);
      expect(nextMonth.imageGenCount, 0);
      expect(nextMonth.nutritionCount, 0);

      // 未来月や不正形式の yearMonth も当月 0 回へフォールバックする
      const future = MonthlyAiUsage(
        yearMonth: '2028-05',
        extractCount: 9,
        imageGenCount: 4,
        nutritionCount: 2,
      );
      final fromFuture = future.forCurrentMonth(DateTime(2027, 1, 1));
      expect(fromFuture.yearMonth, '2027-01');
      expect(fromFuture.extractCount, 0);
      expect(fromFuture.imageGenCount, 0);
      expect(fromFuture.nutritionCount, 0);

      const invalid = MonthlyAiUsage(
        yearMonth: 'invalid-ym',
        extractCount: 3,
      );
      final fromInvalid = invalid.forCurrentMonth(DateTime(2027, 1, 1));
      expect(fromInvalid.yearMonth, '2027-01');
      expect(fromInvalid.extractCount, 0);
    });
  });

  group('AppUser', () {
    test('copyWith と等価比較・hashCode が正しく動作する', () {
      const usage = MonthlyAiUsage(yearMonth: '2026-12', extractCount: 2);
      const user = AppUser(
        uid: 'uid-1',
        displayName: 'Yona',
        email: 'yona@example.com',
        photoUrl: 'https://example.com/photo.png',
        monthlyAiUsage: usage,
      );
      const same = AppUser(
        uid: 'uid-1',
        displayName: 'Yona',
        email: 'yona@example.com',
        photoUrl: 'https://example.com/photo.png',
        monthlyAiUsage: usage,
      );
      final updated = user.copyWith(displayName: 'Updated');

      expect(user, equals(same));
      expect(user.hashCode, equals(same.hashCode));
      expect(updated.displayName, 'Updated');
      expect(updated.uid, 'uid-1');
      expect(updated, isNot(equals(user)));
    });

    test('fromFirestore で Timestamp 変換と欠損デフォルト値が正しく処理される', () {
      final createdAt = DateTime(2026, 12, 1, 10, 30);
      final updatedAt = DateTime(2026, 12, 2, 12, 0);
      final doc = _FakeDocumentSnapshot('uid-fs', {
        'displayName': 'Firestore User',
        'email': 'fs@example.com',
        'photoUrl': 'https://example.com/fs.png',
        'monthlyAiUsage': {
          'yearMonth': '2026-12',
          'extractCount': 4,
          'imageGenCount': 2,
          'nutritionCount': 1,
        },
        'createdAt': Timestamp.fromDate(createdAt),
        'updatedAt': Timestamp.fromDate(updatedAt),
      });

      final user = AppUser.fromFirestore(doc);

      expect(user.uid, 'uid-fs');
      expect(user.displayName, 'Firestore User');
      expect(user.email, 'fs@example.com');
      expect(user.photoUrl, 'https://example.com/fs.png');
      expect(user.monthlyAiUsage.extractCount, 4);
      expect(user.createdAt, createdAt);
      expect(user.updatedAt, updatedAt);

      final emptyUser = AppUser.fromFirestore(_FakeDocumentSnapshot('u-empty', null));
      expect(emptyUser.uid, 'u-empty');
      expect(emptyUser.displayName, isNull);
      expect(emptyUser.monthlyAiUsage.extractCount, 0);
      expect(emptyUser.createdAt, isNull);
    });
  });
}
