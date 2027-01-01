import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_service.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_providers.dart';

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

/// AI 利用回数（抽出）をベストエフォートで記録する。
///
/// 記録の一時的な失敗がユーザー操作の成功結果を妨げないよう例外を握りつぶし、デバッグログのみ出力する。
Future<void> recordExtractUsageBestEffort(Ref ref) async {
  try {
    final uid = await resolveCurrentUid(ref);
    if (uid == null || !ref.mounted) {
      return;
    }
    await ref.read(aiUsageTrackerProvider).recordExtractUsage(uid);
  } catch (e) {
    if (kDebugMode) {
      debugPrint('recordExtractUsageBestEffort skipped: $e');
    }
  }
}

/// AI 利用回数（画像生成）をベストエフォートで記録する。
Future<void> recordImageGenUsageBestEffort(Ref ref, {int count = 1}) async {
  try {
    final uid = await resolveCurrentUid(ref);
    if (uid == null || !ref.mounted) {
      return;
    }
    await ref
        .read(aiUsageTrackerProvider)
        .recordImageGenUsage(uid, count: count);
  } catch (e) {
    if (kDebugMode) {
      debugPrint('recordImageGenUsageBestEffort skipped: $e');
    }
  }
}
