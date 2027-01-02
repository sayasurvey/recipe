import 'package:recipe_pocket/features/folders/domain/folder.dart';
import 'package:recipe_pocket/features/folders/domain/folder_style.dart';

/// フォルダ入力・保存時のバリデーションを一元管理するクラス。
class FolderValidator {
  FolderValidator._();

  /// フォルダ名のバリデーション。問題なければ `null` を返す。
  static String? validateName(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      return 'フォルダ名を入力してください。';
    }
    if (trimmed.length > RecipeFolder.maxNameLength) {
      return 'フォルダ名は${RecipeFolder.maxNameLength}文字以内で入力してください。';
    }
    return null;
  }

  /// 保存前のフォルダ全体を検証し、エラーメッセージ（正常時は `null`）を返す。
  static String? validateForSave(RecipeFolder folder) {
    final nameError = validateName(folder.name);
    if (nameError != null) {
      return nameError;
    }
    final iconName = folder.iconName.trim();
    if (iconName.length > RecipeFolder.maxIconNameLength) {
      return 'アイコン名が長すぎます。';
    }
    if (!FolderStyle.isSupportedIcon(iconName)) {
      return '選択できないアイコンが指定されています。';
    }
    final colorHex = folder.colorHex.trim();
    if (colorHex.length > RecipeFolder.maxColorHexLength ||
        !FolderStyle.strictColorHexPattern.hasMatch(colorHex)) {
      return 'テーマカラーの形式が正しくありません。';
    }
    if (folder.sortOrder < 0) {
      return '並び順は0以上で指定してください。';
    }
    return null;
  }
}
