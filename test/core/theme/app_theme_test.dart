import 'package:flutter_test/flutter_test.dart';
import 'package:recipe_pocket/core/theme/app_theme.dart';

void main() {
  group('AppTheme', () {
    test('日本語フォントフォールバックが全主要テキストスタイルに適用されている', () {
      final theme = AppTheme.lightTheme;

      expect(
        theme.textTheme.bodyMedium?.fontFamilyFallback,
        AppTheme.japaneseFontFallbacks,
      );
      expect(
        theme.textTheme.titleLarge?.fontFamilyFallback,
        AppTheme.japaneseFontFallbacks,
      );
      expect(
        theme.textTheme.labelLarge?.fontFamilyFallback,
        AppTheme.japaneseFontFallbacks,
      );
      expect(
        AppTheme.japaneseFontFallbacks,
        containsAll(['Hiragino Sans', 'Noto Sans CJK JP', 'Noto Sans JP']),
      );
    });
  });
}
