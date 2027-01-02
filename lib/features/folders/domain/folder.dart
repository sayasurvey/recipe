import 'package:cloud_firestore/cloud_firestore.dart';

/// `copyWith` で「未指定」と「明示的な `null`」を区別するためのセンチネル値。
const Object _unset = Object();

/// Firestore の `users/{uid}/folders/{folderId}` ドキュメントに対応するフォルダモデル。
class RecipeFolder {
  const RecipeFolder({
    required this.id,
    required this.name,
    this.iconName = defaultIconName,
    this.colorHex = defaultColorHex,
    this.sortOrder = 0,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String name;
  final String iconName;
  final String colorHex;
  final int sortOrder;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// デフォルトのアイコン名。
  static const String defaultIconName = 'folder';

  /// デフォルトのテーマカラー（HEX）。
  static const String defaultColorHex = '#D8603C';

  /// `firestore.rules`（`isValidFolderFields`）の上限値と一致させたバリデーション用定数。
  static const int maxNameLength = 100;
  static const int maxIconNameLength = 50;
  static const int maxColorHexLength = 9;
  static const int maxFolders = 100;

  factory RecipeFolder.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data() ?? <String, dynamic>{};
    return RecipeFolder.fromMap(data, id: doc.id);
  }

  factory RecipeFolder.fromMap(
    Map<String, dynamic> data, {
    required String id,
  }) {
    final rawIcon = (data['iconName'] as String?)?.trim();
    final rawColor = (data['colorHex'] as String?)?.trim();
    final rawSortOrder = (data['sortOrder'] as num?)?.toInt() ?? 0;

    return RecipeFolder(
      id: id,
      name: (data['name'] as String? ?? '').trim(),
      iconName: (rawIcon == null || rawIcon.isEmpty)
          ? defaultIconName
          : rawIcon,
      colorHex: (rawColor == null || rawColor.isEmpty)
          ? defaultColorHex
          : rawColor,
      sortOrder: rawSortOrder < 0 ? 0 : rawSortOrder,
      createdAt: _toDateTime(data['createdAt']),
      updatedAt: _toDateTime(data['updatedAt']),
    );
  }

  /// Firestore 書き込み用の Map に変換する。
  ///
  /// [createdAt] / [updatedAt] はリポジトリ側でサーバータイムスタンプを付与するため含めない。
  Map<String, dynamic> toFirestoreMap() {
    return {
      'id': id,
      'name': name.trim(),
      'iconName': iconName.trim().isEmpty ? defaultIconName : iconName.trim(),
      'colorHex': colorHex.trim().isEmpty ? defaultColorHex : colorHex.trim(),
      'sortOrder': sortOrder < 0 ? 0 : sortOrder,
    };
  }

  /// 編集可能なフィールドのみを Firestore 更新用 Map に変換する。
  Map<String, dynamic> toEditableFirestoreMap() {
    return {
      'name': name.trim(),
      'iconName': iconName.trim().isEmpty ? defaultIconName : iconName.trim(),
      'colorHex': colorHex.trim().isEmpty ? defaultColorHex : colorHex.trim(),
    };
  }

  RecipeFolder copyWith({
    String? id,
    String? name,
    String? iconName,
    String? colorHex,
    int? sortOrder,
    Object? createdAt = _unset,
    Object? updatedAt = _unset,
  }) {
    return RecipeFolder(
      id: id ?? this.id,
      name: name ?? this.name,
      iconName: iconName ?? this.iconName,
      colorHex: colorHex ?? this.colorHex,
      sortOrder: sortOrder ?? this.sortOrder,
      createdAt: identical(createdAt, _unset)
          ? this.createdAt
          : createdAt as DateTime?,
      updatedAt: identical(updatedAt, _unset)
          ? this.updatedAt
          : updatedAt as DateTime?,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is RecipeFolder &&
            runtimeType == other.runtimeType &&
            id == other.id &&
            name == other.name &&
            iconName == other.iconName &&
            colorHex == other.colorHex &&
            sortOrder == other.sortOrder &&
            createdAt == other.createdAt &&
            updatedAt == other.updatedAt;
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    iconName,
    colorHex,
    sortOrder,
    createdAt,
    updatedAt,
  );
}

DateTime? _toDateTime(Object? value) {
  if (value is Timestamp) {
    return value.toDate();
  }
  if (value is DateTime) {
    return value;
  }
  return null;
}
