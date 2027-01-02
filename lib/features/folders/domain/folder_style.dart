import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/folders/domain/folder.dart';

/// フォルダで選択可能なアイコン定義。
class FolderIconOption {
  const FolderIconOption({
    required this.name,
    required this.label,
    required this.icon,
  });

  final String name;
  final String label;
  final IconData icon;
}

/// フォルダで選択可能なアイコン・テーマカラーのプリセットと変換ヘルパー。
class FolderStyle {
  FolderStyle._();

  /// 選択可能なアイコン一覧。
  static const List<FolderIconOption> iconOptions = [
    FolderIconOption(name: 'folder', label: 'フォルダ', icon: Icons.folder_rounded),
    FolderIconOption(name: 'timer', label: '時短', icon: Icons.timer_rounded),
    FolderIconOption(
      name: 'restaurant',
      label: 'メイン',
      icon: Icons.restaurant_rounded,
    ),
    FolderIconOption(
      name: 'rice_bowl',
      label: '和食・丼',
      icon: Icons.rice_bowl_rounded,
    ),
    FolderIconOption(
      name: 'ramen_dining',
      label: '麺類',
      icon: Icons.ramen_dining_rounded,
    ),
    FolderIconOption(
      name: 'soup_kitchen',
      label: '汁物・鍋',
      icon: Icons.soup_kitchen_rounded,
    ),
    FolderIconOption(name: 'eco', label: '野菜・副菜', icon: Icons.eco_rounded),
    FolderIconOption(
      name: 'lunch_dining',
      label: 'お弁当',
      icon: Icons.lunch_dining_rounded,
    ),
    FolderIconOption(
      name: 'bakery_dining',
      label: 'パン・朝食',
      icon: Icons.bakery_dining_rounded,
    ),
    FolderIconOption(name: 'cake', label: 'スイーツ', icon: Icons.cake_rounded),
    FolderIconOption(
      name: 'local_cafe',
      label: 'ドリンク',
      icon: Icons.local_cafe_rounded,
    ),
    FolderIconOption(
      name: 'favorite',
      label: '定番',
      icon: Icons.favorite_rounded,
    ),
  ];

  /// 選択可能なテーマカラー（HEX）一覧。
  static const List<String> colorOptions = [
    '#D8603C', // テラコッタ（アプリ標準）
    '#FF7043', // コーラルオレンジ
    '#F59E0B', // アンバー
    '#66BB6A', // フレッシュグリーン
    '#26A69A', // ティール
    '#42A5F5', // スカイブルー
    '#5C6BC0', // インディゴ
    '#AB47BC', // パープル
    '#EC407A', // ローズピンク
    '#8D6E63', // ウォームブラウン
  ];

  static final Map<String, IconData> _iconMap = {
    for (final option in iconOptions) option.name: option.icon,
  };

  /// 保存時バリデーション用（`#` 必須）。`firestore.rules` の `isValidColorHex` と同期。
  static final RegExp strictColorHexPattern = RegExp(
    r'^#([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$',
  );

  /// 表示・正規化用（既存データや手入力に対するフォールバックのため `#` 省略を許容）。
  static final RegExp _lenientColorHexPattern = RegExp(
    r'^#?([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$',
  );

  /// 指定されたアイコン名が許可リストに含まれるか判定する。
  static bool isSupportedIcon(String? iconName) {
    if (iconName == null) {
      return false;
    }
    return _iconMap.containsKey(iconName.trim());
  }

  /// アイコン名から [IconData] を解決する（未定義の場合は標準フォルダアイコン）。
  static IconData resolveIcon(String? iconName) {
    if (iconName == null) {
      return Icons.folder_rounded;
    }
    return _iconMap[iconName.trim()] ?? Icons.folder_rounded;
  }

  /// `#RRGGBB` / `#AARRGGBB` 形式の HEX 文字列から [Color] を解決する。
  static Color resolveColor(String? colorHex) {
    final normalized = colorHex?.trim() ?? '';
    final match = _lenientColorHexPattern.firstMatch(normalized);
    if (match == null) {
      return parseDefaultColor();
    }
    final hex = match.group(1)!;
    final argb = hex.length == 6 ? 'FF$hex' : hex;
    final value = int.tryParse(argb, radix: 16);
    if (value == null) {
      return parseDefaultColor();
    }
    return Color(value);
  }

  /// デフォルトカラーを返す。
  static Color parseDefaultColor() => const Color(0xFFD8603C);

  /// HEX 文字列を大文字 `#RRGGBB` / `#AARRGGBB` 形式に正規化する。
  static String normalizeColorHex(String? colorHex) {
    final normalized = colorHex?.trim() ?? '';
    final match = _lenientColorHexPattern.firstMatch(normalized);
    if (match == null) {
      return RecipeFolder.defaultColorHex;
    }
    return '#${match.group(1)!.toUpperCase()}';
  }
}
