import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

/// `copyWith` で「未指定」と「明示的な `null`」を区別するためのセンチネル値。
const Object _unset = Object();

/// レシピの引用元種別（仕様書 5.2 sourceType）。
enum RecipeSourceType {
  manual('manual', '手動入力'),
  web('web', 'Webサイト'),
  book('book', 'レシピ本');

  const RecipeSourceType(this.value, this.label);

  final String value;
  final String label;

  static RecipeSourceType fromValue(String? value) {
    return RecipeSourceType.values.firstWhere(
      (type) => type.value == value,
      orElse: () => RecipeSourceType.manual,
    );
  }
}

/// レシピ画像の取得元種別（仕様書 5.2 imageSource）。
enum RecipeImageSource {
  none('none'),
  aiGenerated('ai_generated'),
  userPhoto('user_photo');

  const RecipeImageSource(this.value);

  final String value;

  static RecipeImageSource fromValue(String? value) {
    return RecipeImageSource.values.firstWhere(
      (source) => source.value == value,
      orElse: () => RecipeImageSource.none,
    );
  }
}

/// レシピの材料1行分を表すイミュータブルモデル。
class Ingredient {
  const Ingredient({
    required this.id,
    required this.name,
    this.amount = '',
    this.unit = '',
    this.group,
    this.note,
  });

  final String id;
  final String name;
  final String amount;
  final String unit;
  final String? group;
  final String? note;

  factory Ingredient.fromMap(Map<String, dynamic> map, {String fallbackId = ''}) {
    return Ingredient(
      id: map['id'] as String? ?? fallbackId,
      name: map['name'] as String? ?? '',
      amount: map['amount']?.toString() ?? '',
      unit: map['unit'] as String? ?? '',
      group: _nullableTrimmed(map['group'] as String?),
      note: _nullableTrimmed(map['note'] as String?),
    );
  }

  Ingredient copyWith({
    String? id,
    String? name,
    String? amount,
    String? unit,
    Object? group = _unset,
    Object? note = _unset,
  }) {
    return Ingredient(
      id: id ?? this.id,
      name: name ?? this.name,
      amount: amount ?? this.amount,
      unit: unit ?? this.unit,
      group: identical(group, _unset) ? this.group : group as String?,
      note: identical(note, _unset) ? this.note : note as String?,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name.trim(),
      'amount': amount.trim(),
      'unit': unit.trim(),
      'group': _nullableTrimmed(group),
      'note': _nullableTrimmed(note),
    };
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is Ingredient &&
            runtimeType == other.runtimeType &&
            id == other.id &&
            name == other.name &&
            amount == other.amount &&
            unit == other.unit &&
            group == other.group &&
            note == other.note;
  }

  @override
  int get hashCode => Object.hash(id, name, amount, unit, group, note);
}

/// レシピの調理手順1ステップを表すイミュータブルモデル。
class RecipeStep {
  const RecipeStep({
    required this.order,
    required this.instruction,
    this.note,
  });

  final int order;
  final String instruction;
  final String? note;

  factory RecipeStep.fromMap(Map<String, dynamic> map, {int fallbackOrder = 1}) {
    return RecipeStep(
      order: (map['order'] as num?)?.toInt() ?? fallbackOrder,
      instruction: map['instruction'] as String? ?? '',
      note: _nullableTrimmed(map['note'] as String?),
    );
  }

  RecipeStep copyWith({
    int? order,
    String? instruction,
    Object? note = _unset,
  }) {
    return RecipeStep(
      order: order ?? this.order,
      instruction: instruction ?? this.instruction,
      note: identical(note, _unset) ? this.note : note as String?,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'order': order,
      'instruction': instruction.trim(),
      'note': _nullableTrimmed(note),
    };
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is RecipeStep &&
            runtimeType == other.runtimeType &&
            order == other.order &&
            instruction == other.instruction &&
            note == other.note;
  }

  @override
  int get hashCode => Object.hash(order, instruction, note);
}

/// Firestore の `users/{uid}/recipes/{recipeId}` ドキュメントに対応するレシピモデル。
class Recipe {
  const Recipe({
    required this.id,
    required this.title,
    this.imageUrl,
    this.imageStoragePath,
    this.imageSource = RecipeImageSource.none,
    this.imagePrompt,
    this.sourceType = RecipeSourceType.manual,
    this.sourceUrl,
    this.sourceBookTitle,
    this.sourceBookPage,
    this.servings = 2,
    this.cookingTimeMinutes,
    this.ingredients = const [],
    this.steps = const [],
    this.notes,
    this.rating,
    this.tasteMemo,
    this.cookedCount = 0,
    this.lastCookedAt,
    this.isFavorite = false,
    this.folderIds = const [],
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String title;
  final String? imageUrl;
  final String? imageStoragePath;
  final RecipeImageSource imageSource;
  final String? imagePrompt;
  final RecipeSourceType sourceType;
  final String? sourceUrl;
  final String? sourceBookTitle;
  final String? sourceBookPage;
  final double servings;
  final int? cookingTimeMinutes;
  final List<Ingredient> ingredients;
  final List<RecipeStep> steps;
  final String? notes;
  final double? rating;
  final String? tasteMemo;
  final int cookedCount;
  final DateTime? lastCookedAt;
  final bool isFavorite;
  final List<String> folderIds;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// firestore.rules の上限値と一致させたバリデーション用定数。
  static const int maxTitleLength = 200;
  static const int maxIngredients = 200;
  static const int maxIngredientNameLength = 200;
  static const int maxIngredientAmountLength = 100;
  static const int maxIngredientUnitLength = 50;
  static const int maxIngredientGroupLength = 100;
  static const int maxIngredientNoteLength = 200;
  static const int maxSteps = 200;
  static const int maxStepInstructionLength = 2000;
  static const int maxStepNoteLength = 1000;
  static const int maxNotesLength = 5000;
  static const int maxTasteMemoLength = 5000;
  static const int maxUrlLength = 2048;
  static const int maxBookTitleLength = 200;
  static const int maxBookPageLength = 50;
  static const int maxFolderIds = 50;
  static const double maxServings = 1000;

  factory Recipe.fromFirestore(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data() ?? <String, dynamic>{};
    return Recipe.fromMap(data, id: doc.id);
  }

  factory Recipe.fromMap(Map<String, dynamic> data, {required String id}) {
    final rawIngredients = data['ingredients'] as List<dynamic>? ?? const [];
    final rawSteps = data['steps'] as List<dynamic>? ?? const [];
    final rawFolderIds = data['folderIds'] as List<dynamic>? ?? const [];

    return Recipe(
      id: id,
      title: data['title'] as String? ?? '',
      imageUrl: _nullableTrimmed(data['imageUrl'] as String?),
      imageStoragePath: _nullableTrimmed(data['imageStoragePath'] as String?),
      imageSource: RecipeImageSource.fromValue(data['imageSource'] as String?),
      imagePrompt: _nullableTrimmed(data['imagePrompt'] as String?),
      sourceType: RecipeSourceType.fromValue(data['sourceType'] as String?),
      sourceUrl: _nullableTrimmed(data['sourceUrl'] as String?),
      sourceBookTitle: _nullableTrimmed(data['sourceBookTitle'] as String?),
      sourceBookPage: _nullableTrimmed(data['sourceBookPage'] as String?),
      servings: (data['servings'] as num?)?.toDouble() ?? 2,
      cookingTimeMinutes: (data['cookingTimeMinutes'] as num?)?.toInt(),
      ingredients: [
        for (var i = 0; i < rawIngredients.length; i++)
          if (rawIngredients[i] is Map<String, dynamic>)
            Ingredient.fromMap(
              rawIngredients[i] as Map<String, dynamic>,
              fallbackId: 'ing_${i + 1}',
            ),
      ],
      steps: [
        for (var i = 0; i < rawSteps.length; i++)
          if (rawSteps[i] is Map<String, dynamic>)
            RecipeStep.fromMap(
              rawSteps[i] as Map<String, dynamic>,
              fallbackOrder: i + 1,
            ),
      ]..sort((a, b) => a.order.compareTo(b.order)),
      notes: _nullableTrimmed(data['notes'] as String?),
      rating: (data['rating'] as num?)?.toDouble(),
      tasteMemo: _nullableTrimmed(data['tasteMemo'] as String?),
      cookedCount: (data['cookedCount'] as num?)?.toInt() ?? 0,
      lastCookedAt: _toDateTime(data['lastCookedAt']),
      isFavorite: data['isFavorite'] as bool? ?? false,
      folderIds: rawFolderIds.whereType<String>().toList(growable: false),
      createdAt: _toDateTime(data['createdAt']),
      updatedAt: _toDateTime(data['updatedAt']),
    );
  }

  /// Firestore 書き込み用の Map に変換する。
  ///
  /// [createdAt] / [updatedAt] はリポジトリ側でサーバータイムスタンプを付与するため、
  /// ここでは含めない。
  Map<String, dynamic> toFirestoreMap() {
    final normalizedServings = servings == servings.roundToDouble()
        ? servings.toInt()
        : servings;

    return {
      'id': id,
      'title': title.trim(),
      'imageUrl': _nullableTrimmed(imageUrl),
      'imageStoragePath': _nullableTrimmed(imageStoragePath),
      'imageSource': imageSource.value,
      'imagePrompt': _nullableTrimmed(imagePrompt),
      'sourceType': sourceType.value,
      'sourceUrl': sourceType == RecipeSourceType.web
          ? _nullableTrimmed(sourceUrl)
          : null,
      'sourceBookTitle': sourceType == RecipeSourceType.book
          ? _nullableTrimmed(sourceBookTitle)
          : null,
      'sourceBookPage': sourceType == RecipeSourceType.book
          ? _nullableTrimmed(sourceBookPage)
          : null,
      'servings': normalizedServings,
      'cookingTimeMinutes': cookingTimeMinutes,
      'ingredients': ingredients.map((e) => e.toMap()).toList(growable: false),
      'steps': [
        for (var i = 0; i < steps.length; i++)
          steps[i].copyWith(order: i + 1).toMap(),
      ],
      'notes': _nullableTrimmed(notes),
      'rating': rating,
      'tasteMemo': _nullableTrimmed(tasteMemo),
      'cookedCount': cookedCount,
      'lastCookedAt':
          lastCookedAt != null ? Timestamp.fromDate(lastCookedAt!) : null,
      'isFavorite': isFavorite,
      'folderIds': folderIds,
    };
  }

  /// 編集フォームで更新可能なフィールドのみを Firestore 用 Map に変換する。
  ///
  /// 他端末や別機能で更新され得る `cookedCount` / `lastCookedAt` / `folderIds` /
  /// `imageUrl` 等を上書きしない（Lost Update 防止）。
  Map<String, dynamic> toEditableFirestoreMap() {
    final normalizedServings = servings == servings.roundToDouble()
        ? servings.toInt()
        : servings;

    return {
      'title': title.trim(),
      'sourceType': sourceType.value,
      'sourceUrl': sourceType == RecipeSourceType.web
          ? _nullableTrimmed(sourceUrl)
          : null,
      'sourceBookTitle': sourceType == RecipeSourceType.book
          ? _nullableTrimmed(sourceBookTitle)
          : null,
      'sourceBookPage': sourceType == RecipeSourceType.book
          ? _nullableTrimmed(sourceBookPage)
          : null,
      'servings': normalizedServings,
      'cookingTimeMinutes': cookingTimeMinutes,
      'ingredients': ingredients.map((e) => e.toMap()).toList(growable: false),
      'steps': [
        for (var i = 0; i < steps.length; i++)
          steps[i].copyWith(order: i + 1).toMap(),
      ],
      'notes': _nullableTrimmed(notes),
      'rating': rating,
      'tasteMemo': _nullableTrimmed(tasteMemo),
      'isFavorite': isFavorite,
    };
  }

  /// 人数の表示用文字列（整数なら小数点を省略する）。
  String get formattedServings {
    if (servings == servings.roundToDouble()) {
      return '${servings.toInt()}人前';
    }
    return '$servings人前';
  }

  Recipe copyWith({
    String? id,
    String? title,
    Object? imageUrl = _unset,
    Object? imageStoragePath = _unset,
    RecipeImageSource? imageSource,
    Object? imagePrompt = _unset,
    RecipeSourceType? sourceType,
    Object? sourceUrl = _unset,
    Object? sourceBookTitle = _unset,
    Object? sourceBookPage = _unset,
    double? servings,
    Object? cookingTimeMinutes = _unset,
    List<Ingredient>? ingredients,
    List<RecipeStep>? steps,
    Object? notes = _unset,
    Object? rating = _unset,
    Object? tasteMemo = _unset,
    int? cookedCount,
    Object? lastCookedAt = _unset,
    bool? isFavorite,
    List<String>? folderIds,
    Object? createdAt = _unset,
    Object? updatedAt = _unset,
  }) {
    return Recipe(
      id: id ?? this.id,
      title: title ?? this.title,
      imageUrl: identical(imageUrl, _unset)
          ? this.imageUrl
          : imageUrl as String?,
      imageStoragePath: identical(imageStoragePath, _unset)
          ? this.imageStoragePath
          : imageStoragePath as String?,
      imageSource: imageSource ?? this.imageSource,
      imagePrompt: identical(imagePrompt, _unset)
          ? this.imagePrompt
          : imagePrompt as String?,
      sourceType: sourceType ?? this.sourceType,
      sourceUrl: identical(sourceUrl, _unset)
          ? this.sourceUrl
          : sourceUrl as String?,
      sourceBookTitle: identical(sourceBookTitle, _unset)
          ? this.sourceBookTitle
          : sourceBookTitle as String?,
      sourceBookPage: identical(sourceBookPage, _unset)
          ? this.sourceBookPage
          : sourceBookPage as String?,
      servings: servings ?? this.servings,
      cookingTimeMinutes: identical(cookingTimeMinutes, _unset)
          ? this.cookingTimeMinutes
          : cookingTimeMinutes as int?,
      ingredients: ingredients ?? this.ingredients,
      steps: steps ?? this.steps,
      notes: identical(notes, _unset) ? this.notes : notes as String?,
      rating: identical(rating, _unset) ? this.rating : rating as double?,
      tasteMemo: identical(tasteMemo, _unset)
          ? this.tasteMemo
          : tasteMemo as String?,
      cookedCount: cookedCount ?? this.cookedCount,
      lastCookedAt: identical(lastCookedAt, _unset)
          ? this.lastCookedAt
          : lastCookedAt as DateTime?,
      isFavorite: isFavorite ?? this.isFavorite,
      folderIds: folderIds ?? this.folderIds,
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
        other is Recipe &&
            runtimeType == other.runtimeType &&
            id == other.id &&
            title == other.title &&
            imageUrl == other.imageUrl &&
            imageStoragePath == other.imageStoragePath &&
            imageSource == other.imageSource &&
            imagePrompt == other.imagePrompt &&
            sourceType == other.sourceType &&
            sourceUrl == other.sourceUrl &&
            sourceBookTitle == other.sourceBookTitle &&
            sourceBookPage == other.sourceBookPage &&
            servings == other.servings &&
            cookingTimeMinutes == other.cookingTimeMinutes &&
            listEquals(ingredients, other.ingredients) &&
            listEquals(steps, other.steps) &&
            notes == other.notes &&
            rating == other.rating &&
            tasteMemo == other.tasteMemo &&
            cookedCount == other.cookedCount &&
            lastCookedAt == other.lastCookedAt &&
            isFavorite == other.isFavorite &&
            listEquals(folderIds, other.folderIds) &&
            createdAt == other.createdAt &&
            updatedAt == other.updatedAt;
  }

  @override
  int get hashCode => Object.hashAll([
    id,
    title,
    imageUrl,
    imageStoragePath,
    imageSource,
    imagePrompt,
    sourceType,
    sourceUrl,
    sourceBookTitle,
    sourceBookPage,
    servings,
    cookingTimeMinutes,
    Object.hashAll(ingredients),
    Object.hashAll(steps),
    notes,
    rating,
    tasteMemo,
    cookedCount,
    lastCookedAt,
    isFavorite,
    Object.hashAll(folderIds),
    createdAt,
    updatedAt,
  ]);
}

String? _nullableTrimmed(String? value) {
  if (value == null) {
    return null;
  }
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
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
