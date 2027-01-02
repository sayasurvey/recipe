import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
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
import 'package:recipe_pocket/features/recipes/data/web_recipe_extractor.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_providers.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';
import 'package:recipe_pocket/features/recipes/presentation/url_recipe_import_controller.dart';
import 'package:recipe_pocket/features/recipes/presentation/url_recipe_import_screen.dart';

final Uint8List _tinyPngBytes = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

class _FakeWebRecipeFetcher implements WebRecipeFetcher {
  _FakeWebRecipeFetcher({
    required this.result,
    this.referenceImage,
    this.error,
  });

  FetchedWebRecipeData result;
  RecipePhotoInput? referenceImage;
  Object? error;
  int fetchCount = 0;
  int referenceImageFetchCount = 0;

  @override
  Future<FetchedWebRecipeData> fetchRecipePage(String rawInput) async {
    fetchCount++;
    if (error != null) {
      throw error!;
    }
    return result;
  }

  @override
  Future<RecipePhotoInput?> fetchReferenceImage(String imageUrl) async {
    referenceImageFetchCount++;
    return referenceImage;
  }
}

class _FakeRecipeAiService implements RecipeAiService {
  int webExtractCallCount = 0;
  int generateCallCount = 0;
  int lastReferencePhotoCount = 0;
  Object? webExtractError;
  Object? generateError;

  @override
  Future<List<ExtractedBookRecipe>> extractRecipesFromBookPhotos(
    List<RecipePhotoInput> photos, {
    String? bookTitleHint,
    String? bookPageHint,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<ExtractedBookRecipe> extractRecipeFromWebContent({
    required String sourceUrl,
    required String contentText,
    String? siteName,
    String? pageTitle,
    RecipePhotoInput? referencePhoto,
  }) async {
    webExtractCallCount++;
    if (webExtractError != null) {
      throw webExtractError!;
    }
    return ExtractedBookRecipe(
      recipe: Recipe(
        id: '',
        title: 'YouTubeの絶品パスタ',
        sourceType: RecipeSourceType.web,
        sourceUrl: sourceUrl,
        servings: 2,
        cookingTimeMinutes: 15,
        ingredients: const [
          Ingredient(id: 'ing_1', name: 'パスタ', amount: '200g'),
        ],
        steps: const [
          RecipeStep(order: 1, instruction: '茹でてソースと和える'),
        ],
      ),
      description: '簡単ワンパンパスタ',
    );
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
    lastReferencePhotoCount = referencePhotos.length;
    if (generateError != null) {
      throw generateError!;
    }
    return GeneratedRecipeImage(
      bytes: _tinyPngBytes,
      mimeType: 'image/png',
      prompt: 'prompt for ${recipe.title}',
    );
  }
}

class _FakeUser extends Fake implements User {
  @override
  String get uid => 'user_1';
}

class _FakeRecipeImageCompressor implements RecipeImageCompressor {
  @override
  Future<CompressedImageData> compressForUpload({
    required Uint8List bytes,
    required String mimeType,
    int? maxDimension,
  }) async {
    return CompressedImageData(bytes: bytes, mimeType: mimeType);
  }
}

class _FakeRecipeImageStorage implements RecipeImageStorage {
  int uploadCount = 0;
  Object? uploadError;

  @override
  Future<UploadedRecipeImage> uploadRecipeImage({
    required String uid,
    required String recipeId,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    uploadCount++;
    if (uploadError != null) {
      throw uploadError!;
    }
    return UploadedRecipeImage(
      downloadUrl: 'https://example.com/$recipeId.png',
      storagePath: 'users/$uid/recipes/$recipeId.png',
    );
  }

  @override
  Future<void> deleteByPath(String storagePath, {required String ownerUid}) async {}
}

class _FakeRecipeRepository implements RecipeRepository {
  Recipe? createdRecipe;
  String? updatedImageUrl;
  RecipeImageSource? updatedImageSource;
  String? updatedImagePrompt;
  Object? createError;

  @override
  Future<String> createRecipe(String uid, Recipe recipe) async {
    if (createError != null) {
      throw createError!;
    }
    createdRecipe = recipe;
    return 'recipe_new_1';
  }

  @override
  Future<void> updateRecipeImage(
    String uid, {
    required String recipeId,
    required String imageUrl,
    required String imageStoragePath,
    required RecipeImageSource imageSource,
    String? imagePrompt,
  }) async {
    updatedImageUrl = imageUrl;
    updatedImageSource = imageSource;
    updatedImagePrompt = imagePrompt;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAiUsageTracker implements AiUsageTracker {
  int extractCount = 0;
  int imageGenCount = 0;

  @override
  Future<void> recordExtractUsage(String uid, {int count = 1}) async {
    extractCount += count;
  }

  @override
  Future<void> recordImageGenUsage(String uid, {int count = 1}) async {
    imageGenCount += count;
  }
}

Widget _buildTestApp({
  required WebRecipeFetcher fetcher,
  required RecipeAiService aiService,
  required _FakeRecipeRepository repository,
  required _FakeRecipeImageStorage storage,
  required _FakeAiUsageTracker tracker,
  MonthlyAiUsage? monthlyAiUsage,
  Object? createRoutePopValue,
}) {
  final router = GoRouter(
    initialLocation: AppRoutes.recipeUrlImport,
    routes: [
      GoRoute(
        path: AppRoutes.recipeUrlImport,
        builder: (context, state) => const UrlRecipeImportScreen(),
      ),
      GoRoute(
        path: AppRoutes.recipeCreate,
        builder: (context, state) => Scaffold(
          body: TextButton(
            onPressed: () => context.pop(createRoutePopValue ?? 'saved_from_form'),
            child: const Text('編集フォーム保存して戻る'),
          ),
        ),
      ),
      GoRoute(
        path: AppRoutes.recipeDetail,
        builder: (context, state) => Scaffold(
          body: Text('詳細画面:${state.pathParameters['id']}'),
        ),
      ),
    ],
  );

  return ProviderScope(
    overrides: [
      authStateChangesProvider.overrideWith(
        (ref) => Stream.value(_FakeUser()),
      ),
      currentAppUserProvider.overrideWith(
        (ref) => Stream.value(
          AppUser(
            uid: 'user_1',
            displayName: 'Tester',
            email: 'test@example.com',
            monthlyAiUsage: monthlyAiUsage ?? MonthlyAiUsage.currentEmpty(),
          ),
        ),
      ),
      webRecipeFetcherProvider.overrideWithValue(fetcher),
      recipeAiServiceProvider.overrideWithValue(aiService),
      recipeImageCompressorProvider.overrideWithValue(
        _FakeRecipeImageCompressor(),
      ),
      recipeImageStorageProvider.overrideWithValue(storage),
      recipeRepositoryProvider.overrideWithValue(repository),
      aiUsageTrackerProvider.overrideWithValue(tracker),
    ],
    child: Consumer(
      builder: (context, ref, _) {
        ref.watch(authStateChangesProvider);
        ref.watch(currentAppUserProvider);
        return MaterialApp.router(routerConfig: router);
      },
    ),
  );
}

void main() {
  testWidgets('主要6サイトの案内チップが表示される', (tester) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://cookpad.com/jp/recipes/1',
        site: SupportedRecipeSite.cookpad,
      ),
    );
    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: _FakeRecipeAiService(),
        repository: _FakeRecipeRepository(),
        storage: _FakeRecipeImageStorage(),
        tracker: _FakeAiUsageTracker(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('クックパッド'), findsOneWidget);
    expect(find.text('楽天レシピ'), findsOneWidget);
    expect(find.text('クラシル'), findsOneWidget);
    expect(find.text('DELISH KITCHEN'), findsOneWidget);
    expect(find.text('レシピサイトNadia'), findsOneWidget);
    expect(find.text('YouTube'), findsOneWidget);
    expect(find.text('Lemon8'), findsOneWidget);
  });

  testWidgets('JSON-LD から抽出してサムネ生成後に登録できる', (tester) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://cookpad.com/jp/recipes/123',
        site: SupportedRecipeSite.cookpad,
        structuredRecipe: Recipe(
          id: '',
          title: '簡単肉じゃが',
          sourceType: RecipeSourceType.web,
          sourceUrl: 'https://cookpad.com/jp/recipes/123',
          servings: 2,
          cookingTimeMinutes: 25,
          ingredients: [
            Ingredient(id: 'ing_1', name: 'じゃがいも', amount: '3個'),
          ],
          steps: [
            RecipeStep(order: 1, instruction: '煮込む'),
          ],
        ),
        previewImageUrl: 'https://img.example.com/nikujaga.png',
      ),
      referenceImage: RecipePhotoInput(bytes: _tinyPngBytes, mimeType: 'image/png'),
    );
    final ai = _FakeRecipeAiService();
    final repo = _FakeRecipeRepository();
    final storage = _FakeRecipeImageStorage();
    final tracker = _FakeAiUsageTracker();

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: ai,
        repository: repo,
        storage: storage,
        tracker: tracker,
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://cookpad.com/jp/recipes/123',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();

    // JSON-LD 経由なので Gemini 抽出はスキップされる
    expect(ai.webExtractCallCount, 0);
    expect(tracker.extractCount, 0);
    await tester.scrollUntilVisible(
      find.text('構造化データから抽出'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('構造化データから抽出'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('簡単肉じゃが'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('簡単肉じゃが'), findsOneWidget);
    expect(find.text('引用元'), findsOneWidget);
    expect(
      find.text('https://cookpad.com/jp/recipes/123'),
      findsWidgets,
    );
    expect(find.text('サイト・動画の画像をサムネに使う'), findsOneWidget);

    // サムネイル生成を実行
    await tester.scrollUntilVisible(
      find.text('サムネを生成').first,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('サムネを生成').first);
    await tester.pumpAndSettle();

    expect(ai.generateCallCount, 1);
    expect(ai.lastReferencePhotoCount, 1);
    expect(tracker.imageGenCount, 1);

    // レシピを登録
    await tester.tap(find.text('このレシピを登録'));
    await tester.pumpAndSettle();

    expect(repo.createdRecipe?.title, '簡単肉じゃが');
    expect(repo.createdRecipe?.sourceType, RecipeSourceType.web);
    expect(repo.createdRecipe?.sourceUrl, 'https://cookpad.com/jp/recipes/123');
    expect(storage.uploadCount, 1);
    expect(repo.updatedImageUrl, 'https://example.com/recipe_new_1.png');
    expect(find.text('詳細画面:recipe_new_1'), findsOneWidget);
  });

  testWidgets('YouTube URL は AI 抽出経由でレシピを取得できる', (tester) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://www.youtube.com/watch?v=test123',
        site: SupportedRecipeSite.youtube,
        cleanedText: '動画タイトル: 絶品パスタ\n概要欄: パスタ 200g',
        pageTitle: '絶品パスタ',
      ),
    );
    final ai = _FakeRecipeAiService();
    final repo = _FakeRecipeRepository();
    final storage = _FakeRecipeImageStorage();
    final tracker = _FakeAiUsageTracker();

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: ai,
        repository: repo,
        storage: storage,
        tracker: tracker,
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://www.youtube.com/watch?v=test123',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(ai.webExtractCallCount, 1);
    expect(tracker.extractCount, 1);
    await tester.scrollUntilVisible(
      find.text('YouTubeの絶品パスタ'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('AIで抽出'), findsOneWidget);
    expect(find.text('YouTubeの絶品パスタ'), findsOneWidget);
  });

  testWidgets('Lemon8 URL は AI 抽出経由でレシピを取得できる', (tester) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://s.lemon8-app.com/al/GghQkNkpFZR',
        site: SupportedRecipeSite.lemon8,
        cleanedText: '投稿タイトル: 冷やし担々麺\n本文:\n中華麺 2玉',
        pageTitle: '冷やし担々麺',
      ),
    );
    final ai = _FakeRecipeAiService();
    final repo = _FakeRecipeRepository();
    final storage = _FakeRecipeImageStorage();
    final tracker = _FakeAiUsageTracker();

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: ai,
        repository: repo,
        storage: storage,
        tracker: tracker,
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://s.lemon8-app.com/al/GghQkNkpFZR',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(ai.webExtractCallCount, 1);
    expect(tracker.extractCount, 1);
    await tester.scrollUntilVisible(
      find.text('AIで抽出'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('AIで抽出'), findsOneWidget);
  });

  testWidgets('無効なURL入力時はエラーを表示し、クリアボタンで入力を消去できる', (tester) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://example.com',
        site: SupportedRecipeSite.other,
      ),
    );
    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: _FakeRecipeAiService(),
        repository: _FakeRecipeRepository(),
        storage: _FakeRecipeImageStorage(),
        tracker: _FakeAiUsageTracker(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, 'not a url');
    await tester.pump();
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();

    expect(find.text('有効なURL（https://）を入力してください。'), findsOneWidget);
    expect(fetcher.fetchCount, 0);

    await tester.tap(find.byTooltip('クリア'));
    await tester.pump();
    expect(find.text('not a url'), findsNothing);
  });

  testWidgets('WebRecipeExtractorFailure / RecipeAiFailure を表示する', (tester) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://example.com',
        site: SupportedRecipeSite.other,
      ),
      error: const WebRecipeExtractorFailure('アクセスが拒否されました', code: 'access_denied'),
    );
    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: _FakeRecipeAiService(),
        repository: _FakeRecipeRepository(),
        storage: _FakeRecipeImageStorage(),
        tracker: _FakeAiUsageTracker(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, 'https://example.com/r');
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();
    expect(find.text('アクセスが拒否されました'), findsOneWidget);
  });

  testWidgets('参照画像スイッチ OFF 時は遅延取得せず referencePhotos が空になる', (tester) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://cookpad.com/jp/recipes/123',
        site: SupportedRecipeSite.cookpad,
        structuredRecipe: Recipe(
          id: '',
          title: '唐揚げ',
          sourceType: RecipeSourceType.web,
          sourceUrl: 'https://cookpad.com/jp/recipes/123',
          servings: 2,
          ingredients: [Ingredient(id: 'ing_1', name: '鶏もも肉', amount: '300g')],
          steps: [RecipeStep(order: 1, instruction: '揚げる')],
        ),
        previewImageUrl: 'https://img.example.com/karaage.png',
      ),
      referenceImage: RecipePhotoInput(bytes: _tinyPngBytes, mimeType: 'image/png'),
    );
    final ai = _FakeRecipeAiService();

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: ai,
        repository: _FakeRecipeRepository(),
        storage: _FakeRecipeImageStorage(),
        tracker: _FakeAiUsageTracker(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://cookpad.com/jp/recipes/123',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();

    // 抽出完了時にプレビュー表示のため1回だけ先読み取得される
    expect(fetcher.referenceImageFetchCount, 1);

    await tester.scrollUntilVisible(
      find.text('サイト・動画の画像をサムネに使う'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('サイト・動画の画像をサムネに使う'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サイト・動画の画像をサムネに使う'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('サムネを生成').first,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('サムネを生成').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('サムネを生成').first);
    await tester.pumpAndSettle();

    // スイッチ OFF 時は生成時に再取得せず referencePhotos が空になる
    expect(fetcher.referenceImageFetchCount, 1);
    expect(ai.generateCallCount, 1);
    expect(ai.lastReferencePhotoCount, 0);
  });

  testWidgets('再取得ダイアログでキャンセル時は保持し、再取得失敗時は古い結果をクリアする', (tester) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://cookpad.com/jp/recipes/123',
        site: SupportedRecipeSite.cookpad,
        structuredRecipe: Recipe(
          id: '',
          title: '初回レシピ',
          sourceType: RecipeSourceType.web,
          sourceUrl: 'https://cookpad.com/jp/recipes/123',
          servings: 2,
          ingredients: [Ingredient(id: 'ing_1', name: '塩', amount: '少々')],
          steps: [RecipeStep(order: 1, instruction: '混ぜる')],
        ),
      ),
    );
    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: _FakeRecipeAiService(),
        repository: _FakeRecipeRepository(),
        storage: _FakeRecipeImageStorage(),
        tracker: _FakeAiUsageTracker(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://cookpad.com/jp/recipes/123',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();
    expect(find.text('もう一度読み取る'), findsOneWidget);

    // キャンセル
    await tester.tap(find.text('もう一度読み取る'));
    await tester.pumpAndSettle();
    expect(find.text('レシピを再取得しますか？'), findsOneWidget);
    await tester.tap(find.text('キャンセル'));
    await tester.pumpAndSettle();
    expect(fetcher.fetchCount, 1);

    // 再取得して失敗
    fetcher.error = const WebRecipeExtractorFailure('再取得失敗');
    await tester.tap(find.text('もう一度読み取る'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('再取得する'));
    await tester.pumpAndSettle();

    expect(fetcher.fetchCount, 2);
    expect(find.text('再取得失敗'), findsOneWidget);
    // 古い抽出結果がクリアされていること
    expect(find.text('初回レシピ'), findsNothing);
  });

  testWidgets('月次抽出上限警告が警告カードに表示される', (tester) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://www.youtube.com/watch?v=test123',
        site: SupportedRecipeSite.youtube,
        cleanedText: '動画タイトル: パスタ',
      ),
    );
    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: _FakeRecipeAiService(),
        repository: _FakeRecipeRepository(),
        storage: _FakeRecipeImageStorage(),
        tracker: _FakeAiUsageTracker(),
        monthlyAiUsage: MonthlyAiUsage(
          yearMonth: MonthlyAiUsage.currentEmpty().yearMonth,
          extractCount: AiConfig.monthlyExtractSoftLimit,
          imageGenCount: 0,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://www.youtube.com/watch?v=test123',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();

    expect(find.text(AiConfig.extractSoftLimitWarning), findsOneWidget);
  });

  testWidgets('サムネイル生成失敗時にエラーメッセージを表示する', (tester) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://cookpad.com/jp/recipes/123',
        site: SupportedRecipeSite.cookpad,
        structuredRecipe: Recipe(
          id: '',
          title: 'ハンバーグ',
          sourceType: RecipeSourceType.web,
          sourceUrl: 'https://cookpad.com/jp/recipes/123',
          servings: 2,
          ingredients: [Ingredient(id: 'ing_1', name: '合挽き肉', amount: '300g')],
          steps: [RecipeStep(order: 1, instruction: '焼く')],
        ),
      ),
    );
    final ai = _FakeRecipeAiService()
      ..generateError = const RecipeAiFailure('画像生成エラー発生');

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: ai,
        repository: _FakeRecipeRepository(),
        storage: _FakeRecipeImageStorage(),
        tracker: _FakeAiUsageTracker(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://cookpad.com/jp/recipes/123',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('サムネを生成').first,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('サムネを生成').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('サムネを生成').first);
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('画像生成エラー発生'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('画像生成エラー発生'), findsOneWidget);
  });

  testWidgets('http:// URL は即時エラー表示し fetcher を呼ばない', (tester) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://example.com',
        site: SupportedRecipeSite.other,
      ),
    );
    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: _FakeRecipeAiService(),
        repository: _FakeRecipeRepository(),
        storage: _FakeRecipeImageStorage(),
        tracker: _FakeAiUsageTracker(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'http://example.com/recipe',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();

    expect(find.text('安全のため https:// のURLを入力してください。'), findsOneWidget);
    expect(fetcher.fetchCount, 0);
  });

  testWidgets('saveRecipe 失敗時にエラー表示して登録ボタンが再度押せるようになる', (tester) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://cookpad.com/jp/recipes/123',
        site: SupportedRecipeSite.cookpad,
        structuredRecipe: Recipe(
          id: '',
          title: 'カレーライス',
          sourceType: RecipeSourceType.web,
          sourceUrl: 'https://cookpad.com/jp/recipes/123',
          servings: 2,
          ingredients: [Ingredient(id: 'ing_1', name: '玉ねぎ', amount: '1個')],
          steps: [RecipeStep(order: 1, instruction: '炒める')],
        ),
      ),
    );
    final repo = _FakeRecipeRepository()
      ..createError = const RecipeFailure('保存エラーが発生しました');

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: _FakeRecipeAiService(),
        repository: repo,
        storage: _FakeRecipeImageStorage(),
        tracker: _FakeAiUsageTracker(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://cookpad.com/jp/recipes/123',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('このレシピを登録'));
    await tester.pumpAndSettle();

    expect(find.text('保存エラーが発生しました'), findsOneWidget);
    final saveButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'このレシピを登録'),
    );
    expect(saveButton.onPressed, isNotNull);
  });

  testWidgets('サムネアップロード失敗時でもレシピ登録を完了し警告SnackBarを出して遷移する', (tester) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://cookpad.com/jp/recipes/123',
        site: SupportedRecipeSite.cookpad,
        structuredRecipe: Recipe(
          id: '',
          title: '味噌汁',
          sourceType: RecipeSourceType.web,
          sourceUrl: 'https://cookpad.com/jp/recipes/123',
          servings: 2,
          ingredients: [Ingredient(id: 'ing_1', name: '豆腐', amount: '1丁')],
          steps: [RecipeStep(order: 1, instruction: '煮る')],
        ),
      ),
    );
    final storage = _FakeRecipeImageStorage()
      ..uploadError = Exception('upload failed');

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: _FakeRecipeAiService(),
        repository: _FakeRecipeRepository(),
        storage: storage,
        tracker: _FakeAiUsageTracker(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://cookpad.com/jp/recipes/123',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('サムネを生成').first,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('サムネを生成').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('サムネを生成').first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('このレシピを登録'));
    await tester.pumpAndSettle();

    expect(find.text('詳細画面:recipe_new_1'), findsOneWidget);
    expect(
      find.text('レシピを登録しました（サムネ画像の保存に失敗しました。詳細画面から再設定できます）。'),
      findsOneWidget,
    );
  });

  testWidgets('参照画像取得が null を返した際に警告を表示してテキストのみで生成する', (tester) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://cookpad.com/jp/recipes/123',
        site: SupportedRecipeSite.cookpad,
        structuredRecipe: Recipe(
          id: '',
          title: '唐揚げ',
          sourceType: RecipeSourceType.web,
          sourceUrl: 'https://cookpad.com/jp/recipes/123',
          servings: 2,
          ingredients: [Ingredient(id: 'ing_1', name: '鶏もも肉', amount: '300g')],
          steps: [RecipeStep(order: 1, instruction: '揚げる')],
        ),
        previewImageUrl: 'https://img.example.com/missing.png',
      ),
      referenceImage: null,
    );
    final ai = _FakeRecipeAiService();

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: ai,
        repository: _FakeRecipeRepository(),
        storage: _FakeRecipeImageStorage(),
        tracker: _FakeAiUsageTracker(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://cookpad.com/jp/recipes/123',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('サムネを生成').first,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('サムネを生成').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('サムネを生成').first);
    await tester.pumpAndSettle();

    expect(ai.generateCallCount, 1);
    expect(ai.lastReferencePhotoCount, 0);
    await tester.scrollUntilVisible(
      find.text('元ページの画像を取得できなかったため、テキスト情報をもとに生成しました。'),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.text('元ページの画像を取得できなかったため、テキスト情報をもとに生成しました。'),
      findsOneWidget,
    );
  });

  testWidgets('フォームで編集から戻った際に候補を登録済みに更新しサムネを保存する（成功）', (tester) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://cookpad.com/jp/recipes/123',
        site: SupportedRecipeSite.cookpad,
        structuredRecipe: Recipe(
          id: '',
          title: '餃子',
          sourceType: RecipeSourceType.web,
          sourceUrl: 'https://cookpad.com/jp/recipes/123',
          servings: 2,
          ingredients: [Ingredient(id: 'ing_1', name: '豚ひき肉', amount: '200g')],
          steps: [RecipeStep(order: 1, instruction: '包んで焼く')],
        ),
      ),
    );
    final storage = _FakeRecipeImageStorage();
    final repo = _FakeRecipeRepository();

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: _FakeRecipeAiService(),
        repository: repo,
        storage: storage,
        tracker: _FakeAiUsageTracker(),
        createRoutePopValue: 'saved_from_form',
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://cookpad.com/jp/recipes/123',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('サムネを生成').first,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('サムネを生成').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('サムネを生成').first);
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

    await tester.tap(find.text('編集フォーム保存して戻る'));
    await tester.pumpAndSettle();

    expect(find.text('登録済み'), findsWidgets);
    expect(storage.uploadCount, 1);
    expect(repo.updatedImageUrl, 'https://example.com/saved_from_form.png');
  });

  testWidgets('フォームで編集から戻った際のサムネ保存失敗時は警告SnackBarを表示する', (tester) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://cookpad.com/jp/recipes/123',
        site: SupportedRecipeSite.cookpad,
        structuredRecipe: Recipe(
          id: '',
          title: '餃子',
          sourceType: RecipeSourceType.web,
          sourceUrl: 'https://cookpad.com/jp/recipes/123',
          servings: 2,
          ingredients: [Ingredient(id: 'ing_1', name: '豚ひき肉', amount: '200g')],
          steps: [RecipeStep(order: 1, instruction: '包んで焼く')],
        ),
      ),
    );
    final storage = _FakeRecipeImageStorage()
      ..uploadError = Exception('thumb fail');
    final repo = _FakeRecipeRepository();

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: _FakeRecipeAiService(),
        repository: repo,
        storage: storage,
        tracker: _FakeAiUsageTracker(),
        createRoutePopValue: 'saved_from_form',
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://cookpad.com/jp/recipes/123',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('サムネを生成').first,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('サムネを生成').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('サムネを生成').first);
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

    await tester.tap(find.text('編集フォーム保存して戻る'));
    await tester.pumpAndSettle();

    expect(find.text('登録済み'), findsWidgets);
    expect(storage.uploadCount, 1);
    expect(find.textContaining('レシピ詳細画面からサムネを設定できます。'), findsOneWidget);
  });

  testWidgets('クリップボード貼り付けボタンでURLを入力欄へ反映する', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.getData') {
            return <String, dynamic>{
              'text': 'https://cookpad.com/jp/recipes/999',
            };
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: _FakeWebRecipeFetcher(
          result: const FetchedWebRecipeData(
            sourceUrl: 'https://cookpad.com/jp/recipes/999',
            site: SupportedRecipeSite.cookpad,
          ),
        ),
        aiService: _FakeRecipeAiService(),
        repository: _FakeRecipeRepository(),
        storage: _FakeRecipeImageStorage(),
        tracker: _FakeAiUsageTracker(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('貼り付け'));
    await tester.pumpAndSettle();

    expect(find.text('https://cookpad.com/jp/recipes/999'), findsOneWidget);
  });

  testWidgets('抽出中（isBusy）は入力欄と抽出ボタンが無効化される', (tester) async {
    final completer = Completer<FetchedWebRecipeData>();
    final fetcher = _CompleterWebRecipeFetcher(completer.future);

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: _FakeRecipeAiService(),
        repository: _FakeRecipeRepository(),
        storage: _FakeRecipeImageStorage(),
        tracker: _FakeAiUsageTracker(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://cookpad.com/jp/recipes/123',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pump();

    final textField = tester.widget<TextField>(find.byType(TextField).first);
    expect(textField.enabled, isFalse);
    final extractButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'URLからレシピを読み取る'),
    );
    expect(extractButton.onPressed, isNull);

    completer.complete(
      const FetchedWebRecipeData(
        sourceUrl: 'https://cookpad.com/jp/recipes/123',
        site: SupportedRecipeSite.cookpad,
        structuredRecipe: Recipe(
          id: '',
          title: '完了レシピ',
          sourceType: RecipeSourceType.web,
          sourceUrl: 'https://cookpad.com/jp/recipes/123',
          servings: 2,
          ingredients: [Ingredient(id: 'ing_1', name: '塩', amount: '少々')],
          steps: [RecipeStep(order: 1, instruction: '混ぜる')],
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('完了レシピ'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('完了レシピ'), findsOneWidget);
  });

  testWidgets('サムネイル再生成時は取得済み参照画像キャッシュを再利用する', (tester) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://cookpad.com/jp/recipes/777',
        site: SupportedRecipeSite.cookpad,
        previewImageUrl: 'https://example.com/recipe.png',
        structuredRecipe: Recipe(
          id: '',
          title: 'キャッシュ検証レシピ',
          sourceType: RecipeSourceType.web,
          sourceUrl: 'https://cookpad.com/jp/recipes/777',
          servings: 2,
          ingredients: [Ingredient(id: 'ing_1', name: '塩', amount: '少々')],
          steps: [RecipeStep(order: 1, instruction: '混ぜる')],
        ),
      ),
      referenceImage: RecipePhotoInput(
        bytes: _tinyPngBytes,
        mimeType: 'image/png',
      ),
    );
    final aiService = _FakeRecipeAiService();

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: aiService,
        repository: _FakeRecipeRepository(),
        storage: _FakeRecipeImageStorage(),
        tracker: _FakeAiUsageTracker(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://cookpad.com/jp/recipes/777',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();

    final generateBtn = find.text('サムネを生成').first;
    await tester.scrollUntilVisible(
      generateBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(generateBtn);
    await tester.pumpAndSettle();
    await tester.tap(generateBtn);
    await tester.pumpAndSettle();
    expect(fetcher.referenceImageFetchCount, 1);
    expect(aiService.lastReferencePhotoCount, 1);

    final regenerateBtn = find.text('サムネを再生成').first;
    await tester.ensureVisible(regenerateBtn);
    await tester.pumpAndSettle();
    await tester.tap(regenerateBtn);
    await tester.pumpAndSettle();
    expect(fetcher.referenceImageFetchCount, 1);
    expect(aiService.lastReferencePhotoCount, 1);
  });

  testWidgets('AI 構造化待機中に画面を破棄しても完了後に利用回数が記録される', (tester) async {
    final extractCompleter = Completer<ExtractedBookRecipe>();
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://example.com/recipe',
        site: SupportedRecipeSite.other,
        cleanedText: '材料: 玉ねぎ 1個\n手順: 炒める',
        pageTitle: '破棄テストレシピ',
      ),
    );
    final aiService = _CompleterExtractRecipeAiService(extractCompleter.future);
    final tracker = _FakeAiUsageTracker();

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: aiService,
        repository: _FakeRecipeRepository(),
        storage: _FakeRecipeImageStorage(),
        tracker: tracker,
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://example.com/recipe',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pump();
    expect(aiService.webExtractCallCount, 1);

    // AI 構造化完了前に画面を破棄（dispose）
    await tester.pumpWidget(const SizedBox());
    await tester.pump();

    extractCompleter.complete(
      const ExtractedBookRecipe(
        recipe: Recipe(
          id: '',
          title: '破棄後記録テストレシピ',
          sourceType: RecipeSourceType.web,
          sourceUrl: 'https://example.com/recipe',
        ),
      ),
    );
    await tester.pump();

    expect(tracker.extractCount, 1);
  });

  testWidgets('サムネ生成待機中に画面を破棄しても完了後に利用回数が記録される', (tester) async {
    final genCompleter = Completer<GeneratedRecipeImage>();
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://cookpad.com/jp/recipes/123',
        site: SupportedRecipeSite.cookpad,
        structuredRecipe: Recipe(
          id: '',
          title: '破棄テスト餃子',
          sourceType: RecipeSourceType.web,
          sourceUrl: 'https://cookpad.com/jp/recipes/123',
          ingredients: [Ingredient(id: 'ing_1', name: '豚ひき肉', amount: '200g')],
          steps: [RecipeStep(order: 1, instruction: '焼く')],
        ),
      ),
    );
    final aiService = _CompleterGenerateRecipeAiService(genCompleter.future);
    final tracker = _FakeAiUsageTracker();

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: aiService,
        repository: _FakeRecipeRepository(),
        storage: _FakeRecipeImageStorage(),
        tracker: tracker,
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://cookpad.com/jp/recipes/123',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();

    final generateBtn = find.text('サムネを生成').first;
    await tester.ensureVisible(generateBtn);
    await tester.pumpAndSettle();
    await tester.tap(generateBtn);
    await tester.pump();
    expect(aiService.generateCallCount, 1);

    // 画像生成完了前に画面を破棄（dispose）
    await tester.pumpWidget(const SizedBox());
    await tester.pump();

    genCompleter.complete(
      GeneratedRecipeImage(
        bytes: _tinyPngBytes,
        mimeType: 'image/png',
        prompt: 'prompt',
      ),
    );
    await tester.pump();

    expect(tracker.imageGenCount, 1);
  });

  testWidgets('前月のソフトリミット超過データではURL取り込み時に当月警告を表示しない', (tester) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://example.com/recipe',
        site: SupportedRecipeSite.other,
        cleanedText: '材料: 玉ねぎ 1個\n手順: 炒める',
        pageTitle: '前月テストレシピ',
      ),
    );
    final tracker = _FakeAiUsageTracker();

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: _FakeRecipeAiService(),
        repository: _FakeRecipeRepository(),
        storage: _FakeRecipeImageStorage(),
        tracker: tracker,
        monthlyAiUsage: const MonthlyAiUsage(
          yearMonth: '2020-01',
          extractCount: AiConfig.monthlyExtractSoftLimit + 10,
          imageGenCount: AiConfig.monthlyImageGenSoftLimit + 10,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://example.com/recipe',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();

    expect(find.textContaining(AiConfig.extractSoftLimitWarning), findsNothing);
    expect(find.textContaining(AiConfig.imageGenSoftLimitWarning), findsNothing);
  });

  testWidgets('サムネ未生成で登録すると元ページの料理画像が userPhoto として保存される', (tester) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: FetchedWebRecipeData(
        sourceUrl: 'https://example.com/recipe',
        site: SupportedRecipeSite.other,
        previewImageUrl: 'https://example.com/dish.png',
        structuredRecipe: const Recipe(
          id: '',
          title: 'カレー',
          sourceType: RecipeSourceType.web,
          sourceUrl: 'https://example.com/recipe',
          ingredients: [Ingredient(id: 'ing_1', name: '玉ねぎ', amount: '1個')],
          steps: [RecipeStep(order: 1, instruction: '炒めて煮込む')],
        ),
      ),
      referenceImage: RecipePhotoInput(
        bytes: _tinyPngBytes,
        mimeType: 'image/png',
      ),
    );
    final repo = _FakeRecipeRepository();
    final storage = _FakeRecipeImageStorage();

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: _FakeRecipeAiService(),
        repository: repo,
        storage: storage,
        tracker: _FakeAiUsageTracker(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://example.com/recipe',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('このレシピを登録'));
    await tester.pumpAndSettle();

    expect(fetcher.referenceImageFetchCount, 1);
    expect(storage.uploadCount, 1);
    expect(repo.updatedImageSource, RecipeImageSource.userPhoto);
    expect(repo.updatedImageUrl, 'https://example.com/recipe_new_1.png');
  });

  testWidgets('「サイト・動画の画像をサムネに使う」OFFかつサムネ未生成では保存時に再取得・アップロードされない', (tester) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: FetchedWebRecipeData(
        sourceUrl: 'https://example.com/recipe',
        site: SupportedRecipeSite.other,
        previewImageUrl: 'https://example.com/dish.png',
        structuredRecipe: const Recipe(
          id: '',
          title: 'カレー',
          sourceType: RecipeSourceType.web,
          sourceUrl: 'https://example.com/recipe',
          ingredients: [Ingredient(id: 'ing_1', name: '玉ねぎ', amount: '1個')],
          steps: [RecipeStep(order: 1, instruction: '炒めて煮込む')],
        ),
      ),
      referenceImage: RecipePhotoInput(
        bytes: _tinyPngBytes,
        mimeType: 'image/png',
      ),
    );
    final repo = _FakeRecipeRepository();
    final storage = _FakeRecipeImageStorage();

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: _FakeRecipeAiService(),
        repository: repo,
        storage: storage,
        tracker: _FakeAiUsageTracker(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://example.com/recipe',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('サイト・動画の画像をサムネに使う'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('サイト・動画の画像をサムネに使う'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サイト・動画の画像をサムネに使う'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('このレシピを登録'));
    await tester.pumpAndSettle();

    // 抽出時の先読み1回のみで、保存時には再取得・アップロードされない
    expect(fetcher.referenceImageFetchCount, 1);
    expect(storage.uploadCount, 0);
    expect(repo.updatedImageUrl, isNull);
  });

  testWidgets('saveRecipe で元ページ画像取得失敗時はレシピ本体を登録し失敗通知を出す', (tester) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://example.com/recipe',
        site: SupportedRecipeSite.other,
        previewImageUrl: 'https://example.com/dish.png',
        structuredRecipe: Recipe(
          id: '',
          title: 'カレー',
          sourceType: RecipeSourceType.web,
          sourceUrl: 'https://example.com/recipe',
          ingredients: [Ingredient(id: 'ing_1', name: '玉ねぎ', amount: '1個')],
          steps: [RecipeStep(order: 1, instruction: '煮込む')],
        ),
      ),
      referenceImage: null,
    );
    final repo = _FakeRecipeRepository();
    final storage = _FakeRecipeImageStorage();

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: _FakeRecipeAiService(),
        repository: repo,
        storage: storage,
        tracker: _FakeAiUsageTracker(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://example.com/recipe',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('このレシピを登録'));
    await tester.pumpAndSettle();

    expect(repo.createdRecipe?.title, 'カレー');
    expect(storage.uploadCount, 0);
    expect(find.text('詳細画面:recipe_new_1'), findsOneWidget);
    expect(
      find.text('レシピを登録しました（サムネ画像の保存に失敗しました。詳細画面から再設定できます）。'),
      findsOneWidget,
    );
  });

  testWidgets('saveRecipe で AI サムネ生成済みの場合は aiGenerated + prompt が優先される', (
    tester,
  ) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://example.com/recipe',
        site: SupportedRecipeSite.other,
        previewImageUrl: 'https://example.com/dish.png',
        structuredRecipe: Recipe(
          id: '',
          title: '特製カレー',
          sourceType: RecipeSourceType.web,
          sourceUrl: 'https://example.com/recipe',
          ingredients: [Ingredient(id: 'ing_1', name: '玉ねぎ', amount: '1個')],
          steps: [RecipeStep(order: 1, instruction: '煮込む')],
        ),
      ),
      referenceImage: RecipePhotoInput(
        bytes: _tinyPngBytes,
        mimeType: 'image/png',
      ),
    );
    final repo = _FakeRecipeRepository();
    final storage = _FakeRecipeImageStorage();

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: _FakeRecipeAiService(),
        repository: repo,
        storage: storage,
        tracker: _FakeAiUsageTracker(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://example.com/recipe',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();

    final generateBtn = find.text('サムネを生成').first;
    await tester.scrollUntilVisible(
      generateBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(generateBtn);
    await tester.pumpAndSettle();
    await tester.tap(generateBtn);
    await tester.pumpAndSettle();

    await tester.tap(find.text('このレシピを登録'));
    await tester.pumpAndSettle();

    expect(fetcher.referenceImageFetchCount, 1);
    expect(storage.uploadCount, 1);
    expect(repo.updatedImageSource, RecipeImageSource.aiGenerated);
    expect(repo.updatedImagePrompt, 'prompt for 特製カレー');
  });

  testWidgets('フォームで編集経由で戻った際に未生成・スイッチ ON なら元ページ画像が userPhoto で保存される', (
    tester,
  ) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://example.com/recipe',
        site: SupportedRecipeSite.other,
        previewImageUrl: 'https://example.com/dish.png',
        structuredRecipe: Recipe(
          id: '',
          title: 'フォーム保存カレー',
          sourceType: RecipeSourceType.web,
          sourceUrl: 'https://example.com/recipe',
          ingredients: [Ingredient(id: 'ing_1', name: '玉ねぎ', amount: '1個')],
          steps: [RecipeStep(order: 1, instruction: '煮込む')],
        ),
      ),
      referenceImage: RecipePhotoInput(
        bytes: _tinyPngBytes,
        mimeType: 'image/png',
      ),
    );
    final repo = _FakeRecipeRepository();
    final storage = _FakeRecipeImageStorage();

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: _FakeRecipeAiService(),
        repository: repo,
        storage: storage,
        tracker: _FakeAiUsageTracker(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://example.com/recipe',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();

    final editBtn = find.text('フォームで編集');
    await tester.scrollUntilVisible(
      editBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(editBtn);
    await tester.pumpAndSettle();
    await tester.tap(editBtn);
    await tester.pumpAndSettle();

    await tester.tap(find.text('編集フォーム保存して戻る'));
    await tester.pumpAndSettle();

    expect(fetcher.referenceImageFetchCount, 1);
    expect(storage.uploadCount, 1);
    expect(repo.updatedImageSource, RecipeImageSource.userPhoto);
    expect(repo.updatedImagePrompt, isNull);
  });

  testWidgets('フォームで編集経由で戻った際に元ページ画像取得失敗時は SnackBar で通知する', (
    tester,
  ) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://example.com/recipe',
        site: SupportedRecipeSite.other,
        previewImageUrl: 'https://example.com/dish.png',
        structuredRecipe: Recipe(
          id: '',
          title: 'フォーム保存失敗カレー',
          sourceType: RecipeSourceType.web,
          sourceUrl: 'https://example.com/recipe',
          ingredients: [Ingredient(id: 'ing_1', name: '玉ねぎ', amount: '1個')],
          steps: [RecipeStep(order: 1, instruction: '煮込む')],
        ),
      ),
      referenceImage: null,
    );
    final repo = _FakeRecipeRepository();
    final storage = _FakeRecipeImageStorage();

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: _FakeRecipeAiService(),
        repository: repo,
        storage: storage,
        tracker: _FakeAiUsageTracker(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://example.com/recipe',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();

    final editBtn = find.text('フォームで編集');
    await tester.scrollUntilVisible(
      editBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(editBtn);
    await tester.pumpAndSettle();
    await tester.tap(editBtn);
    await tester.pumpAndSettle();

    await tester.tap(find.text('編集フォーム保存して戻る'));
    await tester.pumpAndSettle();

    expect(storage.uploadCount, 0);
    expect(
      find.text('レシピを登録しましたが、元ページの画像を取得できませんでした。 レシピ詳細画面からサムネを設定できます。'),
      findsOneWidget,
    );
  });

  _registerPrefetchAndWidgetTests();
}

class _CompleterGenerateRecipeAiService implements RecipeAiService {
  _CompleterGenerateRecipeAiService(this._generateFuture);

  final Future<GeneratedRecipeImage> _generateFuture;
  int generateCallCount = 0;

  @override
  Future<List<ExtractedBookRecipe>> extractRecipesFromBookPhotos(
    List<RecipePhotoInput> photos, {
    String? bookTitleHint,
    String? bookPageHint,
  }) {
    throw UnimplementedError();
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
    generateCallCount++;
    return _generateFuture;
  }
}

class _CompleterExtractRecipeAiService implements RecipeAiService {
  _CompleterExtractRecipeAiService(this._extractFuture);

  final Future<ExtractedBookRecipe> _extractFuture;
  int webExtractCallCount = 0;

  @override
  Future<List<ExtractedBookRecipe>> extractRecipesFromBookPhotos(
    List<RecipePhotoInput> photos, {
    String? bookTitleHint,
    String? bookPageHint,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<ExtractedBookRecipe> extractRecipeFromWebContent({
    required String sourceUrl,
    required String contentText,
    String? siteName,
    String? pageTitle,
    RecipePhotoInput? referencePhoto,
  }) {
    webExtractCallCount++;
    return _extractFuture;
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

class _CompleterWebRecipeFetcher implements WebRecipeFetcher {
  _CompleterWebRecipeFetcher(this._future);

  final Future<FetchedWebRecipeData> _future;

  @override
  Future<FetchedWebRecipeData> fetchRecipePage(String rawInput) => _future;

  @override
  Future<RecipePhotoInput?> fetchReferenceImage(String imageUrl) async => null;
}

class _ControlledReferenceFetcher implements WebRecipeFetcher {
  _ControlledReferenceFetcher({
    required this.pageByUrl,
    required this.refFetcher,
  });

  final Map<String, FetchedWebRecipeData> pageByUrl;
  final Future<RecipePhotoInput?> Function(String imageUrl) refFetcher;
  int referenceImageFetchCount = 0;

  @override
  Future<FetchedWebRecipeData> fetchRecipePage(String rawInput) async {
    return pageByUrl[rawInput]!;
  }

  @override
  Future<RecipePhotoInput?> fetchReferenceImage(String imageUrl) {
    referenceImageFetchCount++;
    return refFetcher(imageUrl);
  }
}

void _registerPrefetchAndWidgetTests() {
  group('UrlRecipeImportController 非同期先読み / completeFormSave', () {
    FetchedWebRecipeData makeStructuredPage(String url, String imageUrl) {
      return FetchedWebRecipeData(
        sourceUrl: url,
        site: SupportedRecipeSite.other,
        previewImageUrl: imageUrl,
        structuredRecipe: Recipe(
          id: '',
          title: 'カレー',
          sourceType: RecipeSourceType.web,
          sourceUrl: url,
          ingredients: const [Ingredient(id: 'ing_1', name: '玉ねぎ', amount: '1個')],
          steps: const [RecipeStep(order: 1, instruction: '煮込む')],
        ),
      );
    }

    ProviderContainer createContainer({
      required WebRecipeFetcher fetcher,
      required _FakeRecipeRepository repo,
      required _FakeRecipeImageStorage storage,
      RecipeAiService? aiService,
    }) {
      return ProviderContainer(
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          webRecipeFetcherProvider.overrideWithValue(fetcher),
          recipeAiServiceProvider.overrideWithValue(
            aiService ?? _FakeRecipeAiService(),
          ),
          recipeRepositoryProvider.overrideWithValue(repo),
          recipeImageStorageProvider.overrideWithValue(storage),
          recipeImageCompressorProvider.overrideWithValue(
            _FakeRecipeImageCompressor(),
          ),
          aiUsageTrackerProvider.overrideWithValue(_FakeAiUsageTracker()),
        ],
      );
    }

    test('先読み完了前に saveRecipe を呼んでも進行中 Future が共有され二重取得しない', () async {
      final refCompleter = Completer<RecipePhotoInput?>();
      const url = 'https://example.com/recipe1';
      const imgUrl = 'https://example.com/dish1.png';
      final fetcher = _ControlledReferenceFetcher(
        pageByUrl: {url: makeStructuredPage(url, imgUrl)},
        refFetcher: (_) => refCompleter.future,
      );
      final repo = _FakeRecipeRepository();
      final storage = _FakeRecipeImageStorage();
      final container = createContainer(
        fetcher: fetcher,
        repo: repo,
        storage: storage,
      );
      addTearDown(container.dispose);
      container.listen(authStateChangesProvider, (_, _) {});
      await container.read(authStateChangesProvider.future);
      final sub = container.listen(urlRecipeImportControllerProvider, (_, _) {});
      addTearDown(sub.close);

      final controller = container.read(
        urlRecipeImportControllerProvider.notifier,
      );
      await controller.extractFromUrl(url);
      expect(fetcher.referenceImageFetchCount, 1);

      final saveFuture = controller.saveRecipe();
      await Future<void>.delayed(Duration.zero);
      expect(fetcher.referenceImageFetchCount, 1);

      refCompleter.complete(
        RecipePhotoInput(bytes: _tinyPngBytes, mimeType: 'image/png'),
      );
      final result = await saveFuture;
      expect(result?.recipeId, 'recipe_new_1');
      expect(fetcher.referenceImageFetchCount, 1);
      expect(storage.uploadCount, 1);
      expect(repo.updatedImageSource, RecipeImageSource.userPhoto);
    });

    test('URL 再取得時に古い先読みが完了しても新しい state.referenceImage を上書きしない', () async {
      final firstCompleter = Completer<RecipePhotoInput?>();
      final secondCompleter = Completer<RecipePhotoInput?>();
      const url1 = 'https://example.com/recipe1';
      const url2 = 'https://example.com/recipe2';
      const img1 = 'https://example.com/dish1.png';
      const img2 = 'https://example.com/dish2.png';
      final firstBytes = Uint8List.fromList([1, 2, 3, ..._tinyPngBytes]);
      final secondBytes = Uint8List.fromList(_tinyPngBytes);
      final fetcher = _ControlledReferenceFetcher(
        pageByUrl: {
          url1: makeStructuredPage(url1, img1),
          url2: makeStructuredPage(url2, img2),
        },
        refFetcher: (imageUrl) =>
            imageUrl == img1 ? firstCompleter.future : secondCompleter.future,
      );
      final container = createContainer(
        fetcher: fetcher,
        repo: _FakeRecipeRepository(),
        storage: _FakeRecipeImageStorage(),
      );
      addTearDown(container.dispose);
      final sub = container.listen(urlRecipeImportControllerProvider, (_, _) {});
      addTearDown(sub.close);

      final controller = container.read(
        urlRecipeImportControllerProvider.notifier,
      );
      await controller.extractFromUrl(url1);
      await controller.extractFromUrl(url2);

      // 古い先読みを先に完了させても上書きされないこと
      firstCompleter.complete(
        RecipePhotoInput(bytes: firstBytes, mimeType: 'image/png'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(urlRecipeImportControllerProvider).referenceImage,
        isNull,
      );

      secondCompleter.complete(
        RecipePhotoInput(bytes: secondBytes, mimeType: 'image/png'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(urlRecipeImportControllerProvider).referenceImage?.bytes,
        secondBytes,
      );
    });

    test('保存完了後に進行中の先読みが完了しても referenceImage が再格納されない', () async {
      final refCompleter = Completer<RecipePhotoInput?>();
      const url = 'https://example.com/recipe-ai';
      const imgUrl = 'https://example.com/dish-ai.png';
      final fetcher = _ControlledReferenceFetcher(
        pageByUrl: {url: makeStructuredPage(url, imgUrl)},
        refFetcher: (_) => refCompleter.future,
      );
      final repo = _FakeRecipeRepository();
      final storage = _FakeRecipeImageStorage();
      final container = createContainer(
        fetcher: fetcher,
        repo: repo,
        storage: storage,
      );
      addTearDown(container.dispose);
      container.listen(authStateChangesProvider, (_, _) {});
      await container.read(authStateChangesProvider.future);
      final sub = container.listen(urlRecipeImportControllerProvider, (_, _) {});
      addTearDown(sub.close);

      final controller = container.read(
        urlRecipeImportControllerProvider.notifier,
      );
      await controller.extractFromUrl(url);
      controller.setUseSiteImageForThumbnail(false);
      await controller.generateThumbnail(customPrompt: 'テスト');

      final err = await controller.completeFormSave('recipe_form_1');
      expect(err, isNull);
      expect(repo.updatedImageSource, RecipeImageSource.aiGenerated);
      expect(repo.updatedImagePrompt, 'prompt for カレー');

      // 保存後に先読みが完了しても referenceImage は null のまま
      refCompleter.complete(
        RecipePhotoInput(bytes: _tinyPngBytes, mimeType: 'image/png'),
      );
      await Future<void>.delayed(Duration.zero);
      final state = container.read(urlRecipeImportControllerProvider);
      expect(state.candidate?.isSaved, isTrue);
      expect(state.referenceImage, isNull);
    });

    test('先読み失敗後にスイッチを OFF → ON すると再取得が発火する', () async {
      var attempts = 0;
      const url = 'https://example.com/recipe-retry';
      const imgUrl = 'https://example.com/dish-retry.png';
      final fetcher = _ControlledReferenceFetcher(
        pageByUrl: {url: makeStructuredPage(url, imgUrl)},
        refFetcher: (_) async {
          attempts++;
          if (attempts == 1) {
            return null;
          }
          return RecipePhotoInput(bytes: _tinyPngBytes, mimeType: 'image/png');
        },
      );
      final container = createContainer(
        fetcher: fetcher,
        repo: _FakeRecipeRepository(),
        storage: _FakeRecipeImageStorage(),
      );
      addTearDown(container.dispose);
      final sub = container.listen(urlRecipeImportControllerProvider, (_, _) {});
      addTearDown(sub.close);

      final controller = container.read(
        urlRecipeImportControllerProvider.notifier,
      );
      await controller.extractFromUrl(url);
      await Future<void>.delayed(Duration.zero);
      expect(fetcher.referenceImageFetchCount, 1);
      expect(
        container.read(urlRecipeImportControllerProvider).referenceImage,
        isNull,
      );

      controller.setUseSiteImageForThumbnail(false);
      controller.setUseSiteImageForThumbnail(true);
      await Future<void>.delayed(Duration.zero);
      expect(fetcher.referenceImageFetchCount, 2);
      expect(
        container.read(urlRecipeImportControllerProvider).referenceImage,
        isNotNull,
      );
    });
  });

  testWidgets('抽出完了後に元ページ画像プレビューが表示され、スイッチ OFF でプレースホルダーへ切り替わる', (
    tester,
  ) async {
    final fetcher = _FakeWebRecipeFetcher(
      result: const FetchedWebRecipeData(
        sourceUrl: 'https://example.com/recipe',
        site: SupportedRecipeSite.other,
        previewImageUrl: 'https://example.com/dish.png',
        structuredRecipe: Recipe(
          id: '',
          title: 'カレー',
          sourceType: RecipeSourceType.web,
          sourceUrl: 'https://example.com/recipe',
          ingredients: [Ingredient(id: 'ing_1', name: '玉ねぎ', amount: '1個')],
          steps: [RecipeStep(order: 1, instruction: '煮込む')],
        ),
      ),
      referenceImage: RecipePhotoInput(
        bytes: _tinyPngBytes,
        mimeType: 'image/png',
      ),
    );

    await tester.pumpWidget(
      _buildTestApp(
        fetcher: fetcher,
        aiService: _FakeRecipeAiService(),
        repository: _FakeRecipeRepository(),
        storage: _FakeRecipeImageStorage(),
        tracker: _FakeAiUsageTracker(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      'https://example.com/recipe',
    );
    await tester.tap(find.text('URLからレシピを読み取る'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('カレー'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.byType(Image), findsOneWidget);
    expect(find.byIcon(Icons.restaurant_menu_rounded), findsNothing);

    await tester.scrollUntilVisible(
      find.text('サイト・動画の画像をサムネに使う'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('サイト・動画の画像をサムネに使う'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サイト・動画の画像をサムネに使う'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('カレー'),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.byType(Image), findsNothing);
    expect(find.byIcon(Icons.restaurant_menu_rounded), findsOneWidget);
  });
}
