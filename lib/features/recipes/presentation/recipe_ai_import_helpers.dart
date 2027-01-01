import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_providers.dart';

/// 月次レシピ抽出回数がソフトリミットを超えている場合の警告メッセージを返す。
String? checkMonthlyExtractLimit(Ref ref) {
  final usage = ref.read(currentAppUserProvider).value?.monthlyAiUsage;
  if (usage != null &&
      usage.extractCount >= AiConfig.monthlyExtractSoftLimit) {
    return AiConfig.extractSoftLimitWarning;
  }
  return null;
}

/// 月次画像生成回数がソフトリミットを超えている場合の警告メッセージを返す。
String? checkMonthlyImageGenLimit(Ref ref) {
  final usage = ref.read(currentAppUserProvider).value?.monthlyAiUsage;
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
