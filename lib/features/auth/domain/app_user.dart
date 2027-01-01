import 'package:cloud_firestore/cloud_firestore.dart';

/// 月次の AI 利用回数サマリー（仕様書 users/{uid}.monthlyAiUsage）。
class MonthlyAiUsage {
  const MonthlyAiUsage({
    required this.yearMonth,
    this.extractCount = 0,
    this.imageGenCount = 0,
    this.nutritionCount = 0,
  });

  final String yearMonth;
  final int extractCount;
  final int imageGenCount;
  final int nutritionCount;

  /// 現在年月の空の集計オブジェクトを生成する。
  factory MonthlyAiUsage.currentEmpty([DateTime? now]) {
    final target = now ?? DateTime.now();
    final month = target.month.toString().padLeft(2, '0');
    return MonthlyAiUsage(yearMonth: '${target.year}-$month');
  }

  /// 保存された年月が現在月と一致する場合は自身を返し、一致しない場合は当月の 0 回として返す。
  MonthlyAiUsage forCurrentMonth([DateTime? now]) {
    final empty = MonthlyAiUsage.currentEmpty(now);
    return yearMonth == empty.yearMonth ? this : empty;
  }

  factory MonthlyAiUsage.fromMap(Map<String, dynamic>? map) {
    final fallback = MonthlyAiUsage.currentEmpty();
    if (map == null) {
      return fallback;
    }
    final rawYearMonth = map['yearMonth'];
    return MonthlyAiUsage(
      yearMonth: rawYearMonth is String ? rawYearMonth : fallback.yearMonth,
      extractCount: _parseCount(map['extractCount']),
      imageGenCount: _parseCount(map['imageGenCount']),
      nutritionCount: _parseCount(map['nutritionCount']),
    );
  }

  /// 不正な型（非数値文字列等）や負値でも例外を出さずに 0 へ正規化する。
  static int _parseCount(Object? value) {
    if (value is int) {
      return value < 0 ? 0 : value;
    }
    if (value is num && value.isFinite) {
      final parsed = value.toInt();
      return parsed < 0 ? 0 : parsed;
    }
    return 0;
  }

  MonthlyAiUsage copyWith({
    String? yearMonth,
    int? extractCount,
    int? imageGenCount,
    int? nutritionCount,
  }) {
    return MonthlyAiUsage(
      yearMonth: yearMonth ?? this.yearMonth,
      extractCount: extractCount ?? this.extractCount,
      imageGenCount: imageGenCount ?? this.imageGenCount,
      nutritionCount: nutritionCount ?? this.nutritionCount,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'yearMonth': yearMonth,
      'extractCount': extractCount,
      'imageGenCount': imageGenCount,
      'nutritionCount': nutritionCount,
    };
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is MonthlyAiUsage &&
            runtimeType == other.runtimeType &&
            yearMonth == other.yearMonth &&
            extractCount == other.extractCount &&
            imageGenCount == other.imageGenCount &&
            nutritionCount == other.nutritionCount;
  }

  @override
  int get hashCode =>
      Object.hash(yearMonth, extractCount, imageGenCount, nutritionCount);

  @override
  String toString() =>
      'MonthlyAiUsage(yearMonth: $yearMonth, extractCount: $extractCount, '
      'imageGenCount: $imageGenCount, nutritionCount: $nutritionCount)';
}

/// Firestore の `users/{uid}` ドキュメントに対応するユーザーモデル。
class AppUser {
  const AppUser({
    required this.uid,
    this.displayName,
    this.email,
    this.photoUrl,
    required this.monthlyAiUsage,
    this.createdAt,
    this.updatedAt,
  });

  final String uid;
  final String? displayName;
  final String? email;
  final String? photoUrl;
  final MonthlyAiUsage monthlyAiUsage;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  factory AppUser.fromFirestore(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data() ?? <String, dynamic>{};
    return AppUser(
      uid: doc.id,
      displayName: data['displayName'] as String?,
      email: data['email'] as String?,
      photoUrl: data['photoUrl'] as String?,
      monthlyAiUsage: MonthlyAiUsage.fromMap(
        data['monthlyAiUsage'] is Map
            ? Map<String, dynamic>.from(data['monthlyAiUsage'] as Map)
            : null,
      ),
      createdAt: (data['createdAt'] as Timestamp?)?.toDate(),
      updatedAt: (data['updatedAt'] as Timestamp?)?.toDate(),
    );
  }

  AppUser copyWith({
    String? uid,
    String? displayName,
    String? email,
    String? photoUrl,
    MonthlyAiUsage? monthlyAiUsage,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return AppUser(
      uid: uid ?? this.uid,
      displayName: displayName ?? this.displayName,
      email: email ?? this.email,
      photoUrl: photoUrl ?? this.photoUrl,
      monthlyAiUsage: monthlyAiUsage ?? this.monthlyAiUsage,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is AppUser &&
            runtimeType == other.runtimeType &&
            uid == other.uid &&
            displayName == other.displayName &&
            email == other.email &&
            photoUrl == other.photoUrl &&
            monthlyAiUsage == other.monthlyAiUsage &&
            createdAt == other.createdAt &&
            updatedAt == other.updatedAt;
  }

  @override
  int get hashCode => Object.hash(
    uid,
    displayName,
    email,
    photoUrl,
    monthlyAiUsage,
    createdAt,
    updatedAt,
  );

  @override
  String toString() =>
      'AppUser(uid: $uid, displayName: $displayName, email: $email, '
      'photoUrl: $photoUrl, monthlyAiUsage: $monthlyAiUsage, '
      'createdAt: $createdAt, updatedAt: $updatedAt)';
}
