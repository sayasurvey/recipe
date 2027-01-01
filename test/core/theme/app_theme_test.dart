import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_pocket/core/theme/app_theme.dart';

void main() {
  group('AppTheme', () {
    test('日本語フォントフォールバックが全主要テキストスタイルに適用されている', () {
      final theme = AppTheme.lightTheme;
      final styles = {
        'displayLarge': theme.textTheme.displayLarge,
        'displayMedium': theme.textTheme.displayMedium,
        'displaySmall': theme.textTheme.displaySmall,
        'headlineLarge': theme.textTheme.headlineLarge,
        'headlineMedium': theme.textTheme.headlineMedium,
        'headlineSmall': theme.textTheme.headlineSmall,
        'titleLarge': theme.textTheme.titleLarge,
        'titleMedium': theme.textTheme.titleMedium,
        'titleSmall': theme.textTheme.titleSmall,
        'bodyLarge': theme.textTheme.bodyLarge,
        'bodyMedium': theme.textTheme.bodyMedium,
        'bodySmall': theme.textTheme.bodySmall,
        'labelLarge': theme.textTheme.labelLarge,
        'labelMedium': theme.textTheme.labelMedium,
        'labelSmall': theme.textTheme.labelSmall,
      };

      for (final entry in styles.entries) {
        expect(
          entry.value?.fontFamilyFallback,
          AppTheme.japaneseFontFallbacks,
          reason: '${entry.key} に日本語フォントフォールバックが適用されていない',
        );
      }

      expect(
        AppTheme.japaneseFontFallbacks,
        equals([
          'Hiragino Sans',
          'Hiragino Kaku Gothic ProN',
          'Noto Sans CJK JP',
          'Noto Sans JP',
        ]),
      );
    });

    test('lightTheme は同一インスタンスを返す', () {
      expect(identical(AppTheme.lightTheme, AppTheme.lightTheme), isTrue);
    });
  });
}
