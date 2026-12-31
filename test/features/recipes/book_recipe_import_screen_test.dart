import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_service.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/book_recipe_import_screen.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_providers.dart';

/// 1x1 透明 PNG バイト列（Image.memory 描画テスト用）。
final Uint8List _tinyPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

class _FakeImagePicker extends ImagePicker {
  @override
  Future<List<XFile>> pickMultiImage({
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    int? limit,
    bool requestFullMetadata = true,
  }) async {
    return [
      XFile.fromData(
        _tinyPngBytes,
        name: 'book_page_44.png',
        mimeType: 'image/png',
      ),
    ];
  }
}

class _FakeRecipeAiService implements RecipeAiService {
  int extractCallCount = 0;
  int generateCallCount = 0;

  @override
  Future<List<ExtractedBookRecipe>> extractRecipesFromBookPhotos(
    List<RecipePhotoInput> photos, {
    String? bookTitleHint,
    String? bookPageHint,
  }) async {
    extractCallCount++;
    return const [
      ExtractedBookRecipe(
        recipe: Recipe(
          id: '',
          title: 'ココアマフィン',
          sourceType: RecipeSourceType.book,
          sourceBookPage: '44',
          servings: 6,
          cookingTimeMinutes: 30,
          ingredients: [
            Ingredient(id: 'ing_1', name: 'サラダ油', amount: '65g'),
          ],
          steps: [
            RecipeStep(order: 1, instruction: 'よく混ぜる'),
          ],
        ),
        description: 'ほろ苦いココア生地',
      ),
      ExtractedBookRecipe(
        recipe: Recipe(
          id: '',
          title: 'コーングリッツ＆パセリマフィン',
          sourceType: RecipeSourceType.book,
          sourceBookPage: '44',
          servings: 6,
          cookingTimeMinutes: 25,
          ingredients: [
            Ingredient(id: 'ing_1', name: '粒コーン缶', amount: '150g'),
          ],
          steps: [
            RecipeStep(order: 1, instruction: '25分焼く'),
          ],
        ),
        description: '食事系マフィン',
      ),
    ];
  }

  @override
  Future<GeneratedRecipeImage> generateRecipeThumbnail({
    required Recipe recipe,
    List<RecipePhotoInput> referencePhotos = const [],
    String? description,
    String? visualHint,
    RecipeImageStyle style = RecipeImageStyle.naturalPhoto,
    String? customPrompt,
  }) async {
    generateCallCount++;
    return GeneratedRecipeImage(
      bytes: _tinyPngBytes,
      mimeType: 'image/png',
      prompt: 'prompt for ${recipe.title}',
    );
  }
}

void main() {
  testWidgets('写真アップロード→AI抽出（2件）→サムネ自動生成・手動一括再生成まで動作する', (tester) async {
    final fakeAi = _FakeRecipeAiService();

    final router = GoRouter(
      initialLocation: AppRoutes.recipeBookImport,
      routes: [
        GoRoute(
          path: AppRoutes.recipeBookImport,
          builder: (_, _) => const BookRecipeImportScreen(),
        ),
        GoRoute(
          path: AppRoutes.recipeCreate,
          builder: (_, state) => const Scaffold(body: Text('フォーム画面')),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          imagePickerProvider.overrideWithValue(_FakeImagePicker()),
          recipeAiServiceProvider.overrideWithValue(fakeAi),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    // 写真を選択
    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();

    // AIでレシピを読み取る（抽出後にサムネも自動生成される）
    await tester.tap(find.text('AIでレシピを読み取る'));
    await tester.pumpAndSettle();

    expect(fakeAi.extractCallCount, 1);
    expect(fakeAi.generateCallCount, 2);
    expect(find.text('選択したレシピを登録（2件）'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('抽出結果（2件）'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('抽出結果（2件）'), findsOneWidget);

    // 手動での一括サムネ再生成も動作する
    await tester.scrollUntilVisible(
      find.text('選択中のサムネを一括生成（2件）'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('選択中のサムネを一括生成（2件）'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('選択中のサムネを一括生成（2件）'));
    await tester.pumpAndSettle();

    expect(fakeAi.generateCallCount, 4);

    await tester.scrollUntilVisible(
      find.text('ココアマフィン'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('ココアマフィン'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('コーングリッツ＆パセリマフィン'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('コーングリッツ＆パセリマフィン'), findsOneWidget);
  });
}
