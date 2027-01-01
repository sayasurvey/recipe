import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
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
  _FakeWebRecipeFetcher({required this.result, this.referenceImage});

  final FetchedWebRecipeData result;
  final RecipePhotoInput? referenceImage;
  int fetchCount = 0;

  @override
  Future<FetchedWebRecipeData> fetchRecipePage(String rawInput) async {
    fetchCount++;
    return result;
  }

  @override
  Future<RecipePhotoInput?> fetchReferenceImage(String imageUrl) async {
    return referenceImage;
  }
}

class _FakeRecipeAiService implements RecipeAiService {
  int webExtractCallCount = 0;
  int generateCallCount = 0;
  int lastReferencePhotoCount = 0;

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

  @override
  Future<UploadedRecipeImage> uploadRecipeImage({
    required String uid,
    required String recipeId,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    uploadCount++;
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

  @override
  Future<String> createRecipe(String uid, Recipe recipe) async {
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
}) {
  final router = GoRouter(
    initialLocation: AppRoutes.recipeUrlImport,
    routes: [
      GoRoute(
        path: AppRoutes.recipeUrlImport,
        builder: (context, state) => const UrlRecipeImportScreen(),
      ),
      GoRoute(
        path: AppRoutes.recipeDetail,
        builder: (context, state) => Scaffold(
          body: Text('詳細画面:${state.pathParameters['id']}'),
        ),
      ),
      GoRoute(
        path: AppRoutes.recipeCreate,
        builder: (context, state) => const Scaffold(
          body: Text('編集フォーム'),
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
            monthlyAiUsage: MonthlyAiUsage.currentEmpty(),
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
      find.text('簡単肉じゃが'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('構造化データから抽出'), findsOneWidget);
    expect(find.text('簡単肉じゃが'), findsOneWidget);
    expect(find.text('サイト・動画の画像を参考にする'), findsOneWidget);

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
}
