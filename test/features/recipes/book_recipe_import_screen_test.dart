import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/core/router/app_router.dart';
import 'package:recipe_pocket/features/auth/domain/app_user.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/recipes/data/ai_usage_tracker.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_service.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_storage.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_utils.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/book_recipe_import_controller.dart';
import 'package:recipe_pocket/features/recipes/presentation/book_recipe_import_screen.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_providers.dart';
import 'package:recipe_pocket/features/recipes/presentation/widgets/book_recipe_import_widgets.dart';

/// 1x1 透明 PNG バイト列（Image.memory 描画テスト用）。
final Uint8List _tinyPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

class _FakeUser extends Fake implements User {
  @override
  String get uid => 'u1';
}

class _FakeImagePicker extends ImagePicker {
  _FakeImagePicker({
    this.count = 1,
    this.shouldThrowCamera = false,
    this.shouldThrowGallery = false,
  });

  final int count;
  final bool shouldThrowCamera;
  final bool shouldThrowGallery;

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async {
    if (shouldThrowCamera) {
      throw Exception('camera denied');
    }
    return XFile.fromData(
      _tinyPngBytes,
      name: 'camera_page.png',
      mimeType: 'image/png',
    );
  }

  @override
  Future<List<XFile>> pickMultiImage({
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    int? limit,
    bool requestFullMetadata = true,
  }) async {
    if (shouldThrowGallery) {
      throw Exception('gallery denied');
    }
    return [
      for (var i = 0; i < count; i++)
        XFile.fromData(
          _tinyPngBytes,
          name: 'book_page_${i + 1}.png',
          mimeType: 'image/png',
        ),
    ];
  }
}

class _RecordingAiUsageTracker implements AiUsageTracker {
  final List<int> recordedImageGenCounts = [];
  int extractRecordCount = 0;

  @override
  Future<void> recordExtractUsage(String uid) async {
    extractRecordCount++;
  }

  @override
  Future<void> recordImageGenUsage(String uid, {int count = 1}) async {
    recordedImageGenCounts.add(count);
  }
}

class _FakeRecipeImageUpdater extends Fake implements RecipeImageUpdater {
  _FakeRecipeImageUpdater({
    this.failOnCallIndex,
    this.failAll = false,
    this.thumbnailUploadFailed = false,
    this.attachThumbnailError,
  });

  final int? failOnCallIndex;
  final bool failAll;
  final bool thumbnailUploadFailed;
  final Object? attachThumbnailError;
  int callCount = 0;
  int savedThumbnailCallCount = 0;
  final List<String> createdTitles = [];
  final List<String> attachedRecipeIds = [];

  @override
  Future<UploadedRecipeImage> saveRecipeThumbnail({
    required Recipe recipe,
    required Uint8List bytes,
    required String mimeType,
    String? prompt,
    RecipeImageSource imageSource = RecipeImageSource.aiGenerated,
  }) async {
    savedThumbnailCallCount++;
    if (attachThumbnailError != null) {
      throw attachThumbnailError!;
    }
    attachedRecipeIds.add(recipe.id);
    return UploadedRecipeImage(
      downloadUrl: 'https://example.com/${recipe.id}.png',
      storagePath: 'users/u1/recipes/${recipe.id}.png',
    );
  }

  @override
  Future<CreatedRecipeResult> createRecipeWithOptionalThumbnail({
    required Recipe recipe,
    GeneratedRecipeImage? thumbnail,
    RecipePhotoInput? photoThumbnail,
    RecipeImageSource imageSource = RecipeImageSource.aiGenerated,
  }) async {
    callCount++;
    if (failAll || (failOnCallIndex != null && callCount == failOnCallIndex)) {
      throw const RecipeFailure('保存中にエラーが発生しました。');
    }
    createdTitles.add(recipe.title);
    return CreatedRecipeResult(
      recipeId: 'created_$callCount',
      thumbnailUploadFailed: thumbnailUploadFailed,
    );
  }
}

class _FakeRecipeAiService implements RecipeAiService {
  _FakeRecipeAiService({
    this.shouldFailExtract = false,
    this.shouldFailGenerate = false,
    this.failGenerateOnTitles = const {},
    this.singleRecipe = false,
  });

  final bool shouldFailExtract;
  final bool shouldFailGenerate;
  final Set<String> failGenerateOnTitles;
  final bool singleRecipe;
  int extractCallCount = 0;
  int generateCallCount = 0;
  List<int> referencePhotoCounts = [];

  @override
  Future<List<ExtractedBookRecipe>> extractRecipesFromBookPhotos(
    List<RecipePhotoInput> photos, {
    String? bookTitleHint,
    String? bookPageHint,
  }) async {
    extractCallCount++;
    if (shouldFailExtract) {
      throw const RecipeAiFailure('抽出エラーが発生しました。');
    }
    final all = const [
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
          notes: '直径7cmのマフィン型6個分',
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
    return singleRecipe ? [all.first] : all;
  }

  @override
  Future<ExtractedBookRecipe> extractRecipeFromWebContent({
    required String sourceUrl,
    required String contentText,
    String? siteName,
    String? pageTitle,
    RecipePhotoInput? referencePhoto,
  }) {
    throw UnimplementedError();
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
    referencePhotoCounts.add(referencePhotos.length);
    if (shouldFailGenerate || failGenerateOnTitles.contains(recipe.title)) {
      throw const RecipeAiFailure('個別サムネ生成エラー');
    }
    return GeneratedRecipeImage(
      bytes: _tinyPngBytes,
      mimeType: 'image/png',
      prompt: 'prompt for ${recipe.title}',
    );
  }
}

Widget _buildTestApp({
  required RecipeAiService aiService,
  ImagePicker? imagePicker,
  AiUsageTracker? usageTracker,
  RecipeImageUpdater? imageUpdater,
  AppUser? appUser,
  String? formReturnRecipeId,
}) {
  final router = GoRouter(
    initialLocation: AppRoutes.recipeBookImport,
    routes: [
      GoRoute(
        path: AppRoutes.recipeBookImport,
        builder: (_, _) => const BookRecipeImportScreen(),
      ),
      GoRoute(
        path: AppRoutes.recipeCreate,
        builder: (context, state) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () => context.pop(formReturnRecipeId),
              child: const Text('フォーム保存完了'),
            ),
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.home,
        builder: (_, _) => const Scaffold(body: Text('ホーム画面')),
      ),
      GoRoute(
        path: AppRoutes.recipeDetail,
        builder: (_, state) => Scaffold(
          body: Text('詳細画面:${state.pathParameters['id']}'),
        ),
      ),
    ],
  );

  return ProviderScope(
    overrides: [
      authStateChangesProvider.overrideWith((ref) => Stream.value(_FakeUser())),
      if (appUser != null)
        currentAppUserProvider.overrideWith((ref) => Stream.value(appUser)),
      imagePickerProvider.overrideWithValue(imagePicker ?? _FakeImagePicker()),
      recipeImageCompressorProvider.overrideWithValue(_RecordingCompressor()),
      recipeAiServiceProvider.overrideWithValue(aiService),
      aiUsageTrackerProvider.overrideWithValue(
        usageTracker ?? _RecordingAiUsageTracker(),
      ),
      if (imageUpdater != null)
        recipeImageUpdaterProvider.overrideWithValue(imageUpdater),
    ],
    child: Consumer(
      builder: (context, ref, _) {
        ref.watch(authStateChangesProvider);
        if (appUser != null) {
          ref.watch(currentAppUserProvider);
        }
        return MaterialApp.router(routerConfig: router);
      },
    ),
  );
}

void main() {
  testWidgets('写真アップロード→AI抽出（2件・自動生成なし）→明示的な一括生成で回数をまとめて加算する', (tester) async {
    final fakeAi = _FakeRecipeAiService();
    final tracker = _RecordingAiUsageTracker();

    await tester.pumpWidget(
      _buildTestApp(aiService: fakeAi, usageTracker: tracker),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('AIでレシピを読み取る'));
    await tester.pumpAndSettle();

    expect(fakeAi.extractCallCount, 1);
    expect(fakeAi.generateCallCount, 0);
    expect(tracker.extractRecordCount, 1);
    expect(find.text('選択したレシピを登録（2件）'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('選択中のサムネを一括生成（2件）'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('選択中のサムネを一括生成（2件）'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('選択中のサムネを一括生成（2件）'));
    await tester.pumpAndSettle();

    expect(fakeAi.generateCallCount, 2);
    expect(tracker.recordedImageGenCounts, [2]);
    expect(fakeAi.referencePhotoCounts, [1, 1]);
  });

  testWidgets('「本の料理画像を参考にする」をOFFにすると referencePhotos が空で渡される', (tester) async {
    final fakeAi = _FakeRecipeAiService(singleRecipe: true);
    await tester.pumpWidget(_buildTestApp(aiService: fakeAi));
    await tester.pumpAndSettle();

    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AIでレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('本の料理画像を参考にする'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('本の料理画像を参考にする'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('本の料理画像を参考にする'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('サムネを生成'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('サムネを生成'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サムネを生成'));
    await tester.pumpAndSettle();

    expect(fakeAi.referencePhotoCounts, [0]);
  });

  testWidgets('個別サムネ生成失敗時は該当カードにエラーを表示する', (tester) async {
    final fakeAi = _FakeRecipeAiService(
      singleRecipe: true,
      shouldFailGenerate: true,
    );
    await tester.pumpWidget(_buildTestApp(aiService: fakeAi));
    await tester.pumpAndSettle();

    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AIでレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('サムネを生成'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('サムネを生成'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サムネを生成'));
    await tester.pumpAndSettle();

    expect(find.text('個別サムネ生成エラー'), findsOneWidget);
  });

  testWidgets('1件登録成功時は詳細画面へ遷移する', (tester) async {
    final fakeAi = _FakeRecipeAiService(singleRecipe: true);
    final updater = _FakeRecipeImageUpdater();

    await tester.pumpWidget(
      _buildTestApp(aiService: fakeAi, imageUpdater: updater),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AIでレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('選択したレシピを登録（1件）'));
    await tester.pumpAndSettle();

    expect(find.text('詳細画面:created_1'), findsOneWidget);
  });

  testWidgets('複数件登録成功時（画像失敗含む）はホーム画面へ遷移する', (tester) async {
    final fakeAi = _FakeRecipeAiService();
    final updater = _FakeRecipeImageUpdater(thumbnailUploadFailed: true);

    await tester.pumpWidget(
      _buildTestApp(aiService: fakeAi, imageUpdater: updater),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AIでレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('選択したレシピを登録（2件）'));
    await tester.pumpAndSettle();

    expect(find.text('ホーム画面'), findsOneWidget);
    expect(updater.createdTitles, hasLength(2));
  });

  testWidgets('一括保存の途中失敗時は保存済み候補が重複登録されず再試行できる', (tester) async {
    final fakeAi = _FakeRecipeAiService();
    final updater = _FakeRecipeImageUpdater(failOnCallIndex: 2);

    await tester.pumpWidget(
      _buildTestApp(aiService: fakeAi, imageUpdater: updater),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AIでレシピを読み取る'));
    await tester.pumpAndSettle();

    // 1回目: 1件目成功、2件目で失敗
    await tester.tap(find.text('選択したレシピを登録（2件）'));
    await tester.pumpAndSettle();

    expect(updater.createdTitles, ['ココアマフィン']);
    expect(find.text('選択したレシピを登録（1件）'), findsOneWidget);

    // 2回目: 残りの2件目のみ登録される
    await tester.tap(find.text('選択したレシピを登録（1件）'));
    await tester.pumpAndSettle();

    expect(updater.createdTitles, ['ココアマフィン', 'コーングリッツ＆パセリマフィン']);
    expect(find.text('詳細画面:created_3'), findsOneWidget);
  });

  testWidgets('フォームで編集して保存完了すると登録済みになり重複登録されない', (tester) async {
    final fakeAi = _FakeRecipeAiService(singleRecipe: true);
    await tester.pumpWidget(
      _buildTestApp(aiService: fakeAi, formReturnRecipeId: 'manual_99'),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AIでレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('フォームで編集'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('フォームで編集'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('フォームで編集'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('フォーム保存完了'));
    await tester.pumpAndSettle();

    expect(find.text('登録済み'), findsOneWidget);
    expect(find.text('選択したレシピを登録（0件）'), findsOneWidget);
  });

  testWidgets('再抽出ボタン押下時は確認ダイアログが表示され、キャンセルで維持される', (tester) async {
    final fakeAi = _FakeRecipeAiService(singleRecipe: true);
    await tester.pumpWidget(_buildTestApp(aiService: fakeAi));
    await tester.pumpAndSettle();

    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AIでレシピを読み取る'));
    await tester.pumpAndSettle();
    expect(fakeAi.extractCallCount, 1);

    await tester.tap(find.text('もう一度レシピを読み取る'));
    await tester.pumpAndSettle();
    expect(find.text('レシピを再抽出しますか？'), findsOneWidget);

    await tester.tap(find.text('キャンセル'));
    await tester.pumpAndSettle();
    expect(fakeAi.extractCallCount, 1);

    await tester.tap(find.text('もう一度レシピを読み取る'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('再抽出する'));
    await tester.pumpAndSettle();
    expect(fakeAi.extractCallCount, 2);
  });

  testWidgets('カメラ撮影の成功と例外エラーを適切に処理する', (tester) async {
    final fakeAi = _FakeRecipeAiService();

    await tester.pumpWidget(_buildTestApp(aiService: fakeAi));
    await tester.pumpAndSettle();
    await tester.tap(find.text('カメラで撮影'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('写真を削除'), findsOneWidget);

    await tester.pumpWidget(
      _buildTestApp(
        aiService: fakeAi,
        imagePicker: _FakeImagePicker(shouldThrowCamera: true),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('カメラで撮影'));
    await tester.pumpAndSettle();
    expect(find.text('カメラの起動または撮影に失敗しました。権限を確認してください。'), findsOneWidget);
  });

  testWidgets('AI抽出に失敗した場合はエラーメッセージを表示する', (tester) async {
    final fakeAi = _FakeRecipeAiService(shouldFailExtract: true);

    await tester.pumpWidget(_buildTestApp(aiService: fakeAi));
    await tester.pumpAndSettle();

    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AIでレシピを読み取る'));
    await tester.pumpAndSettle();

    expect(find.text('抽出エラーが発生しました。'), findsOneWidget);
  });

  testWidgets('抽出後に全候補の選択を外すと登録ボタンが無効化される', (tester) async {
    final fakeAi = _FakeRecipeAiService();

    await tester.pumpWidget(_buildTestApp(aiService: fakeAi));
    await tester.pumpAndSettle();

    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AIでレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('ココアマフィン'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();

    expect(find.text('選択したレシピを登録（1件）'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('コーングリッツ＆パセリマフィン'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byType(Checkbox).last);
    await tester.pumpAndSettle();

    expect(find.text('選択したレシピを登録（0件）'), findsOneWidget);
    final saveButton = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('選択したレシピを登録（0件）'),
        matching: find.byType(FilledButton),
      ),
    );
    expect(saveButton.onPressed, isNull);
  });

  testWidgets('写真上限(5枚)を超えた追加は抑止され、写真の削除もできる', (tester) async {
    final fakeAi = _FakeRecipeAiService();

    await tester.pumpWidget(
      _buildTestApp(
        aiService: fakeAi,
        imagePicker: _FakeImagePicker(count: AiConfig.maxBookPhotosPerRequest),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();
    expect(
      find.byTooltip('写真を削除'),
      findsNWidgets(AiConfig.maxBookPhotosPerRequest),
    );

    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();
    expect(
      find.text('写真は最大${AiConfig.maxBookPhotosPerRequest}枚まで選択できます。'),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('写真を削除').first);
    await tester.pumpAndSettle();
    expect(
      find.byTooltip('写真を削除'),
      findsNWidgets(AiConfig.maxBookPhotosPerRequest - 1),
    );
  });

  test('ExtractedCandidateState.copyWith は null クリアが可能', () {
    final initial = ExtractedCandidateState(
      extracted: const ExtractedBookRecipe(
        recipe: Recipe(id: '', title: 'テスト'),
      ),
      thumbnail: GeneratedRecipeImage(
        bytes: _tinyPngBytes,
        mimeType: 'image/png',
        prompt: 'p',
      ),
      imageError: 'err',
      savedRecipeId: 'r1',
    );

    final cleared = initial.copyWith(
      thumbnail: null,
      imageError: null,
      savedRecipeId: null,
    );

    expect(cleared.thumbnail, isNull);
    expect(cleared.imageError, isNull);
    expect(cleared.savedRecipeId, isNull);
  });

  testWidgets('一括サムネイル生成で一部失敗時は成功件数のみ回数加算する', (tester) async {
    final fakeAi = _FakeRecipeAiService(
      failGenerateOnTitles: const {'コーングリッツ＆パセリマフィン'},
    );
    final tracker = _RecordingAiUsageTracker();

    await tester.pumpWidget(
      _buildTestApp(aiService: fakeAi, usageTracker: tracker),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AIでレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('選択中のサムネを一括生成（2件）'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('選択中のサムネを一括生成（2件）'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('選択中のサムネを一括生成（2件）'));
    await tester.pumpAndSettle();

    expect(fakeAi.generateCallCount, 2);
    expect(tracker.recordedImageGenCounts, [1]);
  });

  testWidgets('一括サムネイル生成の途中で画面を破棄した際に成功分の利用回数が記録される', (tester) async {
    final secondCompleter = Completer<GeneratedRecipeImage>();
    final fakeAi = _DelayedGenerateAiService(secondCompleter: secondCompleter);
    final tracker = _RecordingAiUsageTracker();

    await tester.pumpWidget(
      _buildTestApp(aiService: fakeAi, usageTracker: tracker),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AIでレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('選択中のサムネを一括生成（2件）'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('選択中のサムネを一括生成（2件）'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('選択中のサムネを一括生成（2件）'));
    await tester.pump();
    await tester.pump();

    // 1件目完了後・2件目待機中に画面を破棄（dispose）
    await tester.pumpWidget(const SizedBox());
    await tester.pump();

    secondCompleter.complete(
      GeneratedRecipeImage(
        bytes: _tinyPngBytes,
        mimeType: 'image/png',
        prompt: 'prompt 2',
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(tracker.recordedImageGenCounts, [1]);
  });

  testWidgets('単発サムネイル生成待機中に画面を破棄しても完了後に利用回数が記録される', (tester) async {
    final fakeAi = _DelayedGenerateAiService(singleRecipe: true);
    final tracker = _RecordingAiUsageTracker();

    await tester.pumpWidget(
      _buildTestApp(aiService: fakeAi, usageTracker: tracker),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AIでレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('サムネを生成'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('サムネを生成'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サムネを生成'));
    await tester.pump();
    expect(fakeAi.singleCompleters, hasLength(1));

    // 生成完了前に画面を破棄（dispose）
    await tester.pumpWidget(const SizedBox());
    await tester.pump();

    fakeAi.singleCompleters.first.complete(
      GeneratedRecipeImage(
        bytes: _tinyPngBytes,
        mimeType: 'image/png',
        prompt: 'prompt single',
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(tracker.recordedImageGenCounts, [1]);
  });

  testWidgets('ギャラリー選択の例外時はエラーメッセージを表示する', (tester) async {
    await tester.pumpWidget(
      _buildTestApp(
        aiService: _FakeRecipeAiService(),
        imagePicker: _FakeImagePicker(shouldThrowGallery: true),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();

    expect(find.text('写真の選択に失敗しました。権限を確認してください。'), findsOneWidget);
  });

  testWidgets('サムネ生成後にフォームで編集して保存するとサムネが自動引き継ぎ保存される', (tester) async {
    final fakeAi = _FakeRecipeAiService(singleRecipe: true);
    final updater = _FakeRecipeImageUpdater();

    await tester.pumpWidget(
      _buildTestApp(
        aiService: fakeAi,
        imageUpdater: updater,
        formReturnRecipeId: 'manual_101',
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AIでレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('サムネを生成'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('サムネを生成'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サムネを生成'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('フォームで編集'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('フォームで編集'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('フォームで編集'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('フォーム保存完了'));
    await tester.pumpAndSettle();

    expect(updater.savedThumbnailCallCount, 1);
    expect(updater.attachedRecipeIds, ['manual_101']);
    expect(find.text('登録済み'), findsOneWidget);
  });

  testWidgets('ソフトリミット超過時は抽出処理中のステータスに警告が含まれる', (tester) async {
    final overLimitUser = AppUser(
      uid: 'u1',
      monthlyAiUsage: MonthlyAiUsage(
        yearMonth: MonthlyAiUsage.currentEmpty().yearMonth,
        extractCount: AiConfig.monthlyExtractSoftLimit,
        imageGenCount: AiConfig.monthlyImageGenSoftLimit,
        nutritionCount: 0,
      ),
    );
    final extractCompleter = Completer<List<ExtractedBookRecipe>>();
    final fakeAi = _DelayedExtractAiService(extractCompleter);

    await tester.pumpWidget(
      _buildTestApp(aiService: fakeAi, appUser: overLimitUser),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AIでレシピを読み取る'));
    await tester.pump();

    // 抽出処理中のステータスにソフトリミット警告が含まれる
    expect(
      find.textContaining(AiConfig.extractSoftLimitWarning),
      findsOneWidget,
    );

    extractCompleter.complete([
      const ExtractedBookRecipe(
        recipe: Recipe(
          id: '',
          title: 'ソフトリミット検証レシピ',
          sourceType: RecipeSourceType.book,
        ),
      ),
    ]);
    await tester.pumpAndSettle();

    // 抽出自体はソフトリミットのためブロックされず完了する
    expect(fakeAi.extractCallCount, 1);
    expect(find.text('選択したレシピを登録（1件）'), findsOneWidget);
  });

  testWidgets('全件保存失敗時は画面遷移せずエラーメッセージを表示する', (tester) async {
    final fakeAi = _FakeRecipeAiService();
    final updater = _FakeRecipeImageUpdater(failAll: true);

    await tester.pumpWidget(
      _buildTestApp(aiService: fakeAi, imageUpdater: updater),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AIでレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('選択したレシピを登録（2件）'));
    await tester.pumpAndSettle();

    // 詳細・ホームへ遷移せず取り込み画面に留まり、失敗件数が含まれる
    expect(find.text('レシピ本から取り込み'), findsOneWidget);
    expect(find.textContaining('保存中にエラーが発生しました。'), findsOneWidget);
    expect(find.textContaining('失敗: 2件'), findsOneWidget);
  });

  testWidgets('フォーム保存後のサムネ自動引き継ぎが失敗した際にスナックバーを表示する', (tester) async {
    final fakeAi = _FakeRecipeAiService(singleRecipe: true);
    final updater = _FakeRecipeImageUpdater(
      attachThumbnailError: const RecipeFailure('画像保存エラー'),
    );

    await tester.pumpWidget(
      _buildTestApp(
        aiService: fakeAi,
        imageUpdater: updater,
        formReturnRecipeId: 'manual_202',
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AIでレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('サムネを生成'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('サムネを生成'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サムネを生成'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('フォームで編集'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('フォームで編集'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('フォームで編集'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('フォーム保存完了'));
    await tester.pumpAndSettle();

    expect(find.text('レシピを登録しましたが、画像保存エラー レシピ詳細画面からサムネを設定できます。'), findsOneWidget);
  });

  test('runWithConcurrencyLimit は同時並列数上限を守り全件を処理する', () async {
    var active = 0;
    var maxObserved = 0;
    final processed = <int>[];

    await runWithConcurrencyLimit<int>(
      items: const [1, 2, 3, 4, 5],
      concurrencyLimit: AiConfig.maxParallelImageGen,
      task: (item) async {
        active++;
        if (active > maxObserved) {
          maxObserved = active;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
        processed.add(item);
        active--;
      },
    );

    expect(maxObserved, lessThanOrEqualTo(AiConfig.maxParallelImageGen));
    expect(processed, hasLength(5));
  });

  test('runWithConcurrencyLimit は shouldContinue が false になると後続タスクを開始しない', () async {
    final started = <int>[];
    var keepGoing = true;

    await runWithConcurrencyLimit<int>(
      items: const [1, 2, 3, 4, 5],
      concurrencyLimit: 1,
      shouldContinue: () => keepGoing,
      task: (item) async {
        started.add(item);
        if (item == 2) {
          keepGoing = false;
        }
      },
    );

    expect(started, [1, 2]);
  });

  test('pickGalleryPhotos は上限5枚で打ち切り、読み込み完了順が前後しても選択順序を保持する', () async {
    final pngs = [
      for (var i = 1; i <= 6; i++) Uint8List.fromList([..._tinyPngBytes, i]),
    ];
    final picker = _CustomMultiImagePicker([
      for (var i = 0; i < 6; i++)
        XFile.fromData(
          pngs[i],
          name: 'book_page_${i + 1}.png',
          mimeType: 'image/png',
        ),
    ]);
    final compressor = _DelayFirstCompressor();
    final container = ProviderContainer(
      overrides: [
        authStateChangesProvider.overrideWith((ref) => Stream.value(_FakeUser())),
        imagePickerProvider.overrideWithValue(picker),
        recipeImageCompressorProvider.overrideWithValue(compressor),
        aiUsageTrackerProvider.overrideWithValue(_RecordingAiUsageTracker()),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(bookRecipeImportControllerProvider, (_, _) {});
    addTearDown(sub.close);

    final controller = container.read(bookRecipeImportControllerProvider.notifier);
    await controller.pickGalleryPhotos();

    final photos = container.read(bookRecipeImportControllerProvider).photos;
    expect(photos, hasLength(AiConfig.maxBookPhotosPerRequest));
    expect(
      photos.map((p) => p.bytes.last).toList(),
      [1, 2, 3, 4, 5],
    );
  });

  test('isBusy 中は抽出・一括生成・保存の二重操作を防止する', () async {
    final extractCompleter = Completer<List<ExtractedBookRecipe>>();
    final slowAi = _DelayedExtractAiService(extractCompleter);

    final container = ProviderContainer(
      overrides: [
        authStateChangesProvider.overrideWith((ref) => Stream.value(_FakeUser())),
        imagePickerProvider.overrideWithValue(_FakeImagePicker()),
        recipeImageCompressorProvider.overrideWithValue(_RecordingCompressor()),
        recipeAiServiceProvider.overrideWithValue(slowAi),
        aiUsageTrackerProvider.overrideWithValue(_RecordingAiUsageTracker()),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(authStateChangesProvider, (_, _) {});
    addTearDown(sub.close);
    await container.read(authStateChangesProvider.future);

    final controller = container.read(bookRecipeImportControllerProvider.notifier);
    await controller.pickGalleryPhotos();

    final firstCall = controller.extractRecipes(bookTitleHint: '', bookPageHint: '');
    final secondCall = controller.extractRecipes(bookTitleHint: '', bookPageHint: '');
    expect(container.read(bookRecipeImportControllerProvider).isBusy, isTrue);
    // resolveCurrentUid(ref) の非同期解決後に AI 呼び出しが1回だけ開始される
    await Future<void>.delayed(Duration.zero);
    expect(slowAi.extractCallCount, 1);

    extractCompleter.complete(const [
      ExtractedBookRecipe(recipe: Recipe(id: '', title: '遅延レシピ')),
    ]);
    await Future.wait([firstCall, secondCall]);

    expect(slowAi.extractCallCount, 1);
    expect(container.read(bookRecipeImportControllerProvider).isBusy, isFalse);
  });

  test('OCR取り込み時は1600px、サムネ保持時はデフォルト(1024px)で圧縮し、サムネ添付中は isBusy になる', () async {
    final compressor = _RecordingCompressor();
    final saveCompleter = Completer<UploadedRecipeImage>();
    final updater = _DelayedThumbnailUpdater(saveCompleter);

    final container = ProviderContainer(
      overrides: [
        authStateChangesProvider.overrideWith((ref) => Stream.value(_FakeUser())),
        imagePickerProvider.overrideWithValue(_FakeImagePicker()),
        recipeImageCompressorProvider.overrideWithValue(compressor),
        recipeAiServiceProvider.overrideWithValue(
          _FakeRecipeAiService(singleRecipe: true),
        ),
        aiUsageTrackerProvider.overrideWithValue(_RecordingAiUsageTracker()),
        recipeImageUpdaterProvider.overrideWithValue(updater),
      ],
    );
    addTearDown(container.dispose);
    // 非同期の StreamProvider を先に購読開始して初回値を確定させる
    final sub = container.listen(authStateChangesProvider, (_, _) {});
    addTearDown(sub.close);
    await container.read(authStateChangesProvider.future);

    final controller = container.read(bookRecipeImportControllerProvider.notifier);

    // 1. OCR 写真取り込み（ギャラリー & カメラ）→ 1600px
    await controller.pickGalleryPhotos();
    await controller.capturePhoto();
    expect(
      compressor.maxDimensions,
      [AiConfig.ocrImageMaxDimension, AiConfig.ocrImageMaxDimension],
    );

    // 2. 抽出 & サムネ生成保持 → null（デフォルト 1024px）
    await controller.extractRecipes(bookTitleHint: '', bookPageHint: '');
    await controller.generateThumbnailForCandidate(0, customPrompt: '');
    expect(compressor.maxDimensions.last, isNull);

    // 3. フォーム保存後のサムネ添付中は isBusy が true になる
    final attachFuture = controller.attachThumbnailToSavedRecipe(0, 'saved_1');
    expect(container.read(bookRecipeImportControllerProvider).isBusy, isTrue);

    saveCompleter.complete(
      const UploadedRecipeImage(
        downloadUrl: 'https://example.com/saved_1.png',
        storagePath: 'users/u1/recipes/saved_1.png',
      ),
    );
    final err = await attachFuture;
    expect(err, isNull);
    expect(container.read(bookRecipeImportControllerProvider).isBusy, isFalse);
  });

  testWidgets('抽出待機中に画面を破棄しても完了後に利用回数が記録される', (tester) async {
    final extractCompleter = Completer<List<ExtractedBookRecipe>>();
    final fakeAi = _DelayedExtractAiService(extractCompleter);
    final tracker = _RecordingAiUsageTracker();

    await tester.pumpWidget(
      _buildTestApp(aiService: fakeAi, usageTracker: tracker),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('写真を選択'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AIでレシピを読み取る'));
    await tester.pump();
    expect(fakeAi.extractCallCount, 1);

    // AI 抽出完了前に画面を破棄（dispose）
    await tester.pumpWidget(const SizedBox());
    await tester.pump();

    extractCompleter.complete([
      const ExtractedBookRecipe(
        recipe: Recipe(
          id: '',
          title: '破棄後記録テストレシピ',
          sourceType: RecipeSourceType.book,
        ),
      ),
    ]);
    await tester.pump();

    expect(tracker.extractRecordCount, 1);
  });

  group('ExtractedRecipeCard fallbackImageBytes', () {
    Widget buildCard({
      GeneratedRecipeImage? thumbnail,
      Uint8List? fallbackImageBytes,
      bool isGeneratingImage = false,
    }) {
      return MaterialApp(
        home: Scaffold(
          body: ExtractedRecipeCard(
            candidate: ExtractedCandidateState(
              extracted: const ExtractedRecipe(
                recipe: Recipe(
                  id: '',
                  title: 'テスト料理',
                  sourceType: RecipeSourceType.web,
                ),
              ),
              thumbnail: thumbnail,
              isGeneratingImage: isGeneratingImage,
            ),
            isBusy: false,
            fallbackImageBytes: fallbackImageBytes,
            onToggleSelected: (_) {},
            onGenerateImage: () {},
            onEditInForm: () {},
          ),
        ),
      );
    }

    testWidgets('fallbackImageBytes が有効な場合は Image.memory で表示される', (
      tester,
    ) async {
      await tester.pumpWidget(buildCard(fallbackImageBytes: _tinyPngBytes));
      await tester.pump();
      expect(find.byType(Image), findsOneWidget);
      expect(find.byIcon(Icons.restaurant_menu_rounded), findsNothing);
    });

    testWidgets('candidate.thumbnail がある場合は fallbackImageBytes より優先される', (
      tester,
    ) async {
      final aiBytes = Uint8List.fromList(_tinyPngBytes);
      final siteBytes = Uint8List.fromList([..._tinyPngBytes]);
      await tester.pumpWidget(
        buildCard(
          thumbnail: GeneratedRecipeImage(
            bytes: aiBytes,
            mimeType: 'image/png',
            prompt: 'prompt',
          ),
          fallbackImageBytes: siteBytes,
        ),
      );
      await tester.pump();
      final image = tester.widget<Image>(find.byType(Image));
      final provider = image.image as ResizeImage;
      final mem = provider.imageProvider as MemoryImage;
      expect(identical(mem.bytes, aiBytes), isTrue);
    });

    testWidgets('fallbackImageBytes が null または空の場合はプレースホルダーを表示する', (
      tester,
    ) async {
      await tester.pumpWidget(buildCard(fallbackImageBytes: Uint8List(0)));
      await tester.pump();
      expect(find.byType(Image), findsNothing);
      expect(find.byIcon(Icons.restaurant_menu_rounded), findsOneWidget);
    });

    testWidgets('isGeneratingImage が true のときは fallbackImageBytes よりスピナーを優先する', (
      tester,
    ) async {
      await tester.pumpWidget(
        buildCard(
          fallbackImageBytes: _tinyPngBytes,
          isGeneratingImage: true,
        ),
      );
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('fallbackImageBytes が破損している場合はプレースホルダーアイコンへフォールバックする', (
      tester,
    ) async {
      await tester.pumpWidget(
        buildCard(
          fallbackImageBytes: Uint8List.fromList([0, 1, 2, 3, 4]),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.restaurant_menu_rounded), findsOneWidget);
    });
  });
}

class _CustomMultiImagePicker extends ImagePicker {
  _CustomMultiImagePicker(this.files);

  final List<XFile> files;

  @override
  Future<List<XFile>> pickMultiImage({
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    int? limit,
    bool requestFullMetadata = true,
  }) async {
    return files;
  }
}

class _DelayFirstCompressor implements RecipeImageCompressor {
  @override
  Future<CompressedImageData> compressForUpload({
    required Uint8List bytes,
    required String mimeType,
    int? maxDimension,
  }) async {
    // 1枚目だけ遅延させ、完了順が前後しても元の選択順が保持されることを検証する
    if (bytes.last == 1) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return CompressedImageData(bytes: bytes, mimeType: mimeType);
  }
}

class _RecordingCompressor implements RecipeImageCompressor {
  final List<int?> maxDimensions = [];

  @override
  Future<CompressedImageData> compressForUpload({
    required Uint8List bytes,
    required String mimeType,
    int? maxDimension,
  }) async {
    maxDimensions.add(maxDimension);
    return CompressedImageData(bytes: bytes, mimeType: mimeType);
  }
}

class _DelayedThumbnailUpdater extends Fake implements RecipeImageUpdater {
  _DelayedThumbnailUpdater(this.completer);

  final Completer<UploadedRecipeImage> completer;

  @override
  Future<UploadedRecipeImage> saveRecipeThumbnail({
    required Recipe recipe,
    required Uint8List bytes,
    required String mimeType,
    String? prompt,
    RecipeImageSource imageSource = RecipeImageSource.aiGenerated,
  }) {
    return completer.future;
  }
}

class _DelayedExtractAiService implements RecipeAiService {
  _DelayedExtractAiService(this.completer);

  final Completer<List<ExtractedBookRecipe>> completer;
  int extractCallCount = 0;

  @override
  Future<List<ExtractedBookRecipe>> extractRecipesFromBookPhotos(
    List<RecipePhotoInput> photos, {
    String? bookTitleHint,
    String? bookPageHint,
  }) {
    extractCallCount++;
    return completer.future;
  }

  @override
  Future<ExtractedBookRecipe> extractRecipeFromWebContent({
    required String sourceUrl,
    required String contentText,
    String? siteName,
    String? pageTitle,
    RecipePhotoInput? referencePhoto,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<GeneratedRecipeImage> generateRecipeThumbnail({
    required Recipe recipe,
    List<RecipePhotoInput> referencePhotos = const [],
    String? description,
    String? visualHint,
    RecipeImageStyle style = RecipeImageStyle.naturalPhoto,
    String? customPrompt,
  }) {
    throw UnimplementedError();
  }
}

class _DelayedGenerateAiService extends _FakeRecipeAiService {
  _DelayedGenerateAiService({
    this.secondCompleter,
    super.singleRecipe,
  });

  final Completer<GeneratedRecipeImage>? secondCompleter;
  final List<Completer<GeneratedRecipeImage>> singleCompleters = [];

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
    if (secondCompleter != null) {
      // 1件目は即座に成功させ、2件目で待機して途中 dispose を検証する
      if (generateCallCount == 1) {
        return GeneratedRecipeImage(
          bytes: _tinyPngBytes,
          mimeType: 'image/png',
          prompt: 'prompt 1',
        );
      }
      return secondCompleter!.future;
    }
    final completer = Completer<GeneratedRecipeImage>();
    singleCompleters.add(completer);
    return completer.future;
  }
}
