import 'package:material_ui/material_ui.dart';

/// アプリ全体で使用する Material 3 テーマ定義。
class AppTheme {
  AppTheme._();

  /// レシピアプリらしい温かみのあるテラコッタオレンジをシードカラーに採用。
  static const Color seedColor = Color(0xFFD8603C);

  /// 漢字が中華フォントで描画されるのを防ぐための日本語フォントフォールバック。
  static const List<String> japaneseFontFallbacks = [
    'Hiragino Sans',
    'Hiragino Kaku Gothic ProN',
    'Noto Sans CJK JP',
    'Noto Sans JP',
  ];

  /// ビルドごとの再生成を避けるため、生成済みインスタンスを保持する。
  static final ThemeData lightTheme = _buildLightTheme();

  static ThemeData _buildLightTheme() {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: Brightness.light,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      fontFamilyFallback: japaneseFontFallbacks,
      scaffoldBackgroundColor: const Color(0xFFFFFBF8),
      appBarTheme: AppBarTheme(
        centerTitle: false,
        backgroundColor: const Color(0xFFFFFBF8),
        foregroundColor: colorScheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 1,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.6),
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(52),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: Colors.white,
        indicatorColor: colorScheme.primaryContainer,
        elevation: 2,
      ),
    );
  }
}

/// アプリ全体でスクロール端の伸縮（オーバースクロールエフェクト）やバウンスを無効化する。
class NoStretchScrollBehavior extends MaterialScrollBehavior {
  const NoStretchScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return child;
  }

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    return const ClampingScrollPhysics();
  }
}
