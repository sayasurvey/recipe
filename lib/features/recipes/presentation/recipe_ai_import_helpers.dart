import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/recipes/data/ai_usage_tracker.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_service.dart';

const Object _unset = Object();

/// 抽出済みレシピ1件分のプレビュー状態（本取り込み・URL 取り込みで共通利用）。
class ExtractedCandidateState {
  const ExtractedCandidateState({
    required this.extracted,
    this.selected = true,
    this.thumbnail,
    this.isGeneratingImage = false,
    this.imageError,
    this.savedRecipeId,
  });

  final ExtractedRecipe extracted;
  final bool selected;
  final GeneratedRecipeImage? thumbnail;
  final bool isGeneratingImage;
  final String? imageError;

  /// 保存済みまたは「フォームで編集」経由で登録済みのレシピ ID（重複防止用）。
  final String? savedRecipeId;

  bool get isSaved => savedRecipeId != null && savedRecipeId!.isNotEmpty;

  ExtractedCandidateState copyWith({
    bool? selected,
    Object? thumbnail = _unset,
    bool? isGeneratingImage,
    Object? imageError = _unset,
    Object? savedRecipeId = _unset,
  }) {
    return ExtractedCandidateState(
      extracted: extracted,
      selected: selected ?? this.selected,
      thumbnail: identical(thumbnail, _unset)
          ? this.thumbnail
          : thumbnail as GeneratedRecipeImage?,
      isGeneratingImage: isGeneratingImage ?? this.isGeneratingImage,
      imageError: identical(imageError, _unset)
          ? this.imageError
          : imageError as String?,
      savedRecipeId: identical(savedRecipeId, _unset)
          ? this.savedRecipeId
          : savedRecipeId as String?,
    );
  }
}

/// 月次レシピ抽出回数がソフトリミットを超えている場合の警告メッセージを返す。
String? checkMonthlyExtractLimit(Ref ref) {
  final usage = ref
      .read(currentAppUserProvider)
      .value
      ?.monthlyAiUsage
      .forCurrentMonth();
  if (usage != null &&
      usage.extractCount >= AiConfig.monthlyExtractSoftLimit) {
    return AiConfig.extractSoftLimitWarning;
  }
  return null;
}

/// 月次画像生成回数がソフトリミットを超えている場合の警告メッセージを返す。
String? checkMonthlyImageGenLimit(Ref ref) {
  final usage = ref
      .read(currentAppUserProvider)
      .value
      ?.monthlyAiUsage
      .forCurrentMonth();
  if (usage != null &&
      usage.imageGenCount >= AiConfig.monthlyImageGenSoftLimit) {
    return AiConfig.imageGenSoftLimitWarning;
  }
  return null;
}

/// レシピ抽出回数を非同期で記録する（例外は握りつぶし、デバッグ時のみログ出力）。
void recordExtractUsageUnawaited(AiUsageTracker tracker, String? uid) {
  if (uid == null) {
    return;
  }
  unawaited(
    tracker.recordExtractUsage(uid).catchError((Object e) {
      if (kDebugMode) {
        debugPrint('recordExtractUsage skipped: $e');
      }
    }),
  );
}

/// 画像生成回数を非同期で記録する（例外は握りつぶし、デバッグ時のみログ出力）。
void recordImageGenUsageUnawaited(
  AiUsageTracker tracker,
  String? uid, {
  int count = 1,
}) {
  if (uid == null || count <= 0) {
    return;
  }
  unawaited(
    tracker.recordImageGenUsage(uid, count: count).catchError((Object e) {
      if (kDebugMode) {
        debugPrint('recordImageGenUsage skipped: $e');
      }
    }),
  );
}
