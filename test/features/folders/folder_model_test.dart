import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/features/folders/domain/folder.dart';
import 'package:recipe_pocket/features/folders/domain/folder_style.dart';
import 'package:recipe_pocket/features/folders/domain/folder_validator.dart';

void main() {
  group('RecipeFolder モデル', () {
    test('toFirestoreMap は前後の空白を除去し不正な sortOrder を 0 に補正する', () {
      const folder = RecipeFolder(
        id: 'f1',
        name: '  平日15分レシピ  ',
        iconName: '  timer  ',
        colorHex: '  #FF7043  ',
        sortOrder: -3,
      );

      final map = folder.toFirestoreMap();
      expect(map['id'], 'f1');
      expect(map['name'], '平日15分レシピ');
      expect(map['iconName'], 'timer');
      expect(map['colorHex'], '#FF7043');
      expect(map['sortOrder'], 0);
      expect(map.containsKey('createdAt'), isFalse);
      expect(map.containsKey('updatedAt'), isFalse);
    });

    test('toEditableFirestoreMap は sortOrder や id を含めない', () {
      const folder = RecipeFolder(
        id: 'f1',
        name: '和食',
        iconName: 'rice_bowl',
        colorHex: '#66BB6A',
        sortOrder: 4,
      );

      final map = folder.toEditableFirestoreMap();
      expect(map, {
        'name': '和食',
        'iconName': 'rice_bowl',
        'colorHex': '#66BB6A',
      });
    });

    test('fromMap はデフォルト値と Timestamp を正しく変換する', () {
      final createdAt = DateTime(2026, 12, 31, 10, 0);
      final folder = RecipeFolder.fromMap(
        {
          'name': '  お弁当  ',
          'iconName': '',
          'colorHex': null,
          'sortOrder': -1,
          'createdAt': Timestamp.fromDate(createdAt),
        },
        id: 'f2',
      );

      expect(folder.id, 'f2');
      expect(folder.name, 'お弁当');
      expect(folder.iconName, RecipeFolder.defaultIconName);
      expect(folder.colorHex, RecipeFolder.defaultColorHex);
      expect(folder.sortOrder, 0);
      expect(folder.createdAt, createdAt);
    });
  });

  group('FolderValidator', () {
    test('有効なフォルダは null を返す', () {
      const folder = RecipeFolder(
        id: 'f1',
        name: '作り置き',
        iconName: 'timer',
        colorHex: '#FF7043',
        sortOrder: 0,
      );
      expect(FolderValidator.validateForSave(folder), isNull);
    });

    test('空文字および100文字超のフォルダ名を拒否する', () {
      expect(FolderValidator.validateName('   '), isNotNull);
      expect(
        FolderValidator.validateName('あ' * (RecipeFolder.maxNameLength + 1)),
        isNotNull,
      );
      expect(
        FolderValidator.validateName('あ' * RecipeFolder.maxNameLength),
        isNull,
      );
    });

    test('不正なカラーHEX、未定義アイコン名、負の sortOrder を拒否する', () {
      const badColor = RecipeFolder(
        id: 'f1',
        name: 'テスト',
        colorHex: 'red',
      );
      expect(FolderValidator.validateForSave(badColor), isNotNull);

      const badIcon = RecipeFolder(
        id: 'f1',
        name: 'テスト',
        iconName: 'unknown_icon',
      );
      expect(FolderValidator.validateForSave(badIcon), isNotNull);

      const badOrder = RecipeFolder(
        id: 'f1',
        name: 'テスト',
        sortOrder: -1,
      );
      expect(FolderValidator.validateForSave(badOrder), isNotNull);
    });
  });

  group('FolderStyle', () {
    test('未知のアイコン名と不正なカラーはデフォルト値へフォールバックする', () {
      expect(FolderStyle.resolveIcon('unknown_icon'), Icons.folder_rounded);
      expect(FolderStyle.resolveIcon('timer'), Icons.timer_rounded);
      expect(FolderStyle.resolveIcon('  timer  '), Icons.timer_rounded);
      expect(FolderStyle.resolveColor('invalid'), FolderStyle.parseDefaultColor());
      expect(FolderStyle.resolveColor('ff7043'), const Color(0xFFFF7043));
      expect(FolderStyle.normalizeColorHex('#ff7043'), '#FF7043');
      expect(FolderStyle.normalizeColorHex('ff7043'), '#FF7043');
      expect(FolderStyle.normalizeColorHex('80ff7043'), '#80FF7043');
      expect(
        FolderStyle.normalizeColorHex('invalid'),
        RecipeFolder.defaultColorHex,
      );
    });
  });
}
