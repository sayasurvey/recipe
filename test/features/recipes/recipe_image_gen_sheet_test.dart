import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:recipe_pocket/core/constants/ai_config.dart';
import 'package:recipe_pocket/features/auth/domain/app_user.dart';
import 'package:recipe_pocket/features/auth/presentation/auth_providers.dart';
import 'package:recipe_pocket/features/recipes/data/ai_usage_tracker.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_ai_service.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_storage.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_image_utils.dart';
import 'package:recipe_pocket/features/recipes/data/recipe_repository.dart';
import 'package:recipe_pocket/features/recipes/domain/recipe.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_ai_providers.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_image_gen_sheet.dart';
import 'package:recipe_pocket/features/recipes/presentation/recipe_providers.dart';

final Uint8List _tinyPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

class _FakeUser extends Fake implements User {
  @override
  String get uid => 'u1';
}

class _FakeImagePicker extends ImagePicker {
  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async {
    return XFile.fromData(
      _tinyPngBytes,
      name: 'ref.png',
      mimeType: 'image/png',
    );
  }
}

class _FakeAiService implements RecipeAiService {
  _FakeAiService({this.shouldFail = false, this.completer});

  final bool shouldFail;
  final Completer<GeneratedRecipeImage>? completer;
  int generateCount = 0;
  int lastReferencePhotoCount = 0;
  RecipeImageStyle? lastStyle;
  String? lastCustomPrompt;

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
  }) async {
    generateCount++;
    lastReferencePhotoCount = referencePhotos.length;
    lastStyle = style;
    lastCustomPrompt = customPrompt;
    if (completer != null) {
      return completer!.future;
    }
    if (shouldFail) {
      throw const RecipeAiFailure('画像生成エラーです。');
    }
    return GeneratedRecipeImage(
      bytes: _tinyPngBytes,
      mimeType: 'image/png',
      prompt: 'generated prompt',
    );
  }
}

class _RecordingCompressor implements RecipeImageCompressor {
  _RecordingCompressor({this.shouldThrow = false});

  final bool shouldThrow;
  final List<int?> maxDimensions = [];
  int callCount = 0;

  @override
  Future<CompressedImageData> compressForUpload({
    required Uint8List bytes,
    required String mimeType,
    int? maxDimension,
  }) async {
    callCount++;
    maxDimensions.add(maxDimension);
    if (shouldThrow) {
      throw Exception('compress failed');
    }
    return CompressedImageData(bytes: bytes, mimeType: mimeType);
  }
}

class _FakeImageStorage implements RecipeImageStorage {
  _FakeImageStorage({this.shouldFailUpload = false, this.completer});

  final bool shouldFailUpload;
  final Completer<UploadedRecipeImage>? completer;

  @override
  Future<UploadedRecipeImage> uploadRecipeImage({
    required String uid,
    required String recipeId,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    if (completer != null) {
      return completer!.future;
    }
    if (shouldFailUpload) {
      throw const RecipeFailure('画像のアップロードに失敗しました。');
    }
    return UploadedRecipeImage(
      downloadUrl: 'https://example.com/$recipeId.jpg',
      storagePath: 'users/$uid/recipes/$recipeId.jpg',
    );
  }

  @override
  Future<void> deleteByPath(
    String storagePath, {
    required String ownerUid,
  }) async {}
}

class _FakeRecipeRepository extends Fake implements RecipeRepository {
  int updateCount = 0;

  @override
  Future<void> updateRecipeImage(
    String uid, {
    required String recipeId,
    required String imageUrl,
    required String imageStoragePath,
    required RecipeImageSource imageSource,
    String? imagePrompt,
  }) async {
    updateCount++;
  }
}

class _NoopAiUsageTracker implements AiUsageTracker {
  final List<int> recordedCounts = [];

  @override
  Future<void> recordExtractUsage(String uid) async {}

  @override
  Future<void> recordImageGenUsage(String uid, {int count = 1}) async {
    recordedCounts.add(count);
  }
}

void main() {
  testWidgets('生成→再生成→サムネに設定 で true を返して閉じる', (tester) async {
    final ai = _FakeAiService();
    final repo = _FakeRecipeRepository();
    final tracker = _NoopAiUsageTracker();
    bool? sheetResult;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          recipeAiServiceProvider.overrideWithValue(ai),
          recipeImageStorageProvider.overrideWithValue(_FakeImageStorage()),
          recipeRepositoryProvider.overrideWithValue(repo),
          aiUsageTrackerProvider.overrideWithValue(tracker),
          imagePickerProvider.overrideWithValue(_FakeImagePicker()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                ref.watch(authStateChangesProvider);
                return FilledButton(
                  onPressed: () async {
                    sheetResult = await showRecipeImageGenSheet(
                      context,
                      recipe: const Recipe(id: 'r1', title: 'ココアマフィン'),
                    );
                  },
                  child: const Text('開く'),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('開く'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('画像を生成'));
    await tester.tap(find.text('画像を生成'));
    await tester.pumpAndSettle();
    expect(ai.generateCount, 1);

    await tester.ensureVisible(find.text('再生成'));
    await tester.tap(find.text('再生成'));
    await tester.pumpAndSettle();
    expect(ai.generateCount, 2);

    await tester.ensureVisible(find.text('サムネに設定'));
    await tester.tap(find.text('サムネに設定'));
    await tester.pumpAndSettle();

    expect(repo.updateCount, 1);
    expect(tracker.recordedCounts, [1, 1]);
    expect(sheetResult, isTrue);
  });

  testWidgets('生成エラー時はエラーメッセージを表示する', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          recipeAiServiceProvider.overrideWithValue(
            _FakeAiService(shouldFail: true),
          ),
          aiUsageTrackerProvider.overrideWithValue(_NoopAiUsageTracker()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () => showRecipeImageGenSheet(
                  context,
                  recipe: const Recipe(id: 'r1', title: 'ココアマフィン'),
                ),
                child: const Text('開く'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('開く'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('画像を生成'));
    await tester.tap(find.text('画像を生成'));
    await tester.pumpAndSettle();

    expect(find.text('画像生成エラーです。'), findsOneWidget);
  });

  testWidgets('参考写真の選択・削除・スタイル・追加指示が AI へ渡される', (tester) async {
    final ai = _FakeAiService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          recipeAiServiceProvider.overrideWithValue(ai),
          recipeImageStorageProvider.overrideWithValue(_FakeImageStorage()),
          recipeRepositoryProvider.overrideWithValue(_FakeRecipeRepository()),
          aiUsageTrackerProvider.overrideWithValue(_NoopAiUsageTracker()),
          imagePickerProvider.overrideWithValue(_FakeImagePicker()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () => showRecipeImageGenSheet(
                  context,
                  recipe: const Recipe(id: 'r1', title: 'カレー'),
                ),
                child: const Text('開く'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('開く'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text(RecipeImageStyle.cafe.label));
    await tester.tap(find.text(RecipeImageStyle.cafe.label));
    await tester.enterText(find.byType(TextField), '白い皿で');

    await tester.ensureVisible(find.text('参考写真を選択'));
    await tester.tap(find.text('参考写真を選択'));
    await tester.pumpAndSettle();
    expect(find.text('参考写真を使用します'), findsOneWidget);

    await tester.ensureVisible(find.text('画像を生成'));
    await tester.tap(find.text('画像を生成'));
    await tester.pumpAndSettle();

    expect(ai.lastReferencePhotoCount, 1);
    expect(ai.lastStyle, RecipeImageStyle.cafe);
    expect(ai.lastCustomPrompt, '白い皿で');

    await tester.ensureVisible(find.byTooltip('参考写真を外す'));
    await tester.tap(find.byTooltip('参考写真を外す'));
    await tester.pumpAndSettle();
    expect(find.text('参考写真を使用します'), findsNothing);
  });

  testWidgets('保存失敗時はエラーを表示してシートを閉じない・ソフトリミット超過時に警告する', (tester) async {
    final ai = _FakeAiService();
    final overLimitUser = AppUser(
      uid: 'u1',
      monthlyAiUsage: MonthlyAiUsage(
        yearMonth: MonthlyAiUsage.currentEmpty().yearMonth,
        extractCount: 0,
        imageGenCount: AiConfig.monthlyImageGenSoftLimit,
        nutritionCount: 0,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          currentAppUserProvider.overrideWith(
            (ref) => Stream.value(overLimitUser),
          ),
          recipeAiServiceProvider.overrideWithValue(ai),
          recipeImageStorageProvider.overrideWithValue(
            _FakeImageStorage(shouldFailUpload: true),
          ),
          recipeRepositoryProvider.overrideWithValue(_FakeRecipeRepository()),
          aiUsageTrackerProvider.overrideWithValue(_NoopAiUsageTracker()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                ref.watch(authStateChangesProvider);
                ref.watch(currentAppUserProvider);
                return FilledButton(
                  onPressed: () => showRecipeImageGenSheet(
                    context,
                    recipe: const Recipe(id: 'r1', title: 'カレー'),
                  ),
                  child: const Text('開く'),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('開く'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        '今月の画像生成回数が目安上限(${AiConfig.monthlyImageGenSoftLimit}枚)を超えています。',
      ),
      findsOneWidget,
    );

    await tester.ensureVisible(find.text('画像を生成'));
    await tester.tap(find.text('画像を生成'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('サムネに設定'));
    await tester.tap(find.text('サムネに設定'));
    await tester.pumpAndSettle();

    expect(find.text('画像のアップロードに失敗しました。'), findsOneWidget);
    expect(find.text('サムネに設定'), findsOneWidget);
  });

  testWidgets('参考写真選択時と生成結果保持時に compressor が呼ばれ、生成中・保存中はボタンが無効化される', (tester) async {
    final genCompleter = Completer<GeneratedRecipeImage>();
    final uploadCompleter = Completer<UploadedRecipeImage>();
    final compressor = _RecordingCompressor();
    final ai = _FakeAiService(completer: genCompleter);
    final storage = _FakeImageStorage(completer: uploadCompleter);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          recipeAiServiceProvider.overrideWithValue(ai),
          recipeImageStorageProvider.overrideWithValue(storage),
          recipeImageCompressorProvider.overrideWithValue(compressor),
          recipeRepositoryProvider.overrideWithValue(_FakeRecipeRepository()),
          aiUsageTrackerProvider.overrideWithValue(_NoopAiUsageTracker()),
          imagePickerProvider.overrideWithValue(_FakeImagePicker()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                ref.watch(authStateChangesProvider);
                return FilledButton(
                  onPressed: () => showRecipeImageGenSheet(
                    context,
                    recipe: const Recipe(id: 'r1', title: 'カレー'),
                  ),
                  child: const Text('開く'),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('開く'));
    await tester.pumpAndSettle();

    // 参考写真選択で compressor が呼ばれる
    await tester.ensureVisible(find.text('参考写真を選択'));
    await tester.tap(find.text('参考写真を選択'));
    await tester.pumpAndSettle();
    expect(compressor.callCount, 1);

    // 生成中はボタンが無効化される
    await tester.ensureVisible(find.text('画像を生成'));
    await tester.tap(find.text('画像を生成'));
    await tester.pump();
    final generateButton = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('画像を生成'),
        matching: find.byType(FilledButton),
      ),
    );
    expect(generateButton.onPressed, isNull);

    // 生成完了で compressor が再実行される（プレビュー圧縮）
    genCompleter.complete(
      GeneratedRecipeImage(
        bytes: _tinyPngBytes,
        mimeType: 'image/png',
        prompt: 'prompt',
      ),
    );
    await tester.pumpAndSettle();
    expect(compressor.callCount, 2);

    // 保存中は「再生成」「サムネに設定」ともに無効化される
    await tester.ensureVisible(find.text('サムネに設定'));
    await tester.tap(find.text('サムネに設定'));
    await tester.pump();
    final regenerateButton = tester.widget<OutlinedButton>(
      find.ancestor(
        of: find.text('再生成'),
        matching: find.byType(OutlinedButton),
      ),
    );
    final saveButton = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('サムネに設定'),
        matching: find.byType(FilledButton),
      ),
    );
    expect(regenerateButton.onPressed, isNull);
    expect(saveButton.onPressed, isNull);

    uploadCompleter.complete(
      const UploadedRecipeImage(
        downloadUrl: 'https://example.com/r1.jpg',
        storagePath: 'users/u1/recipes/r1.jpg',
      ),
    );
    await tester.pumpAndSettle();
  });

  testWidgets('画像生成待機中にシートを破棄しても完了後に利用回数が記録される', (tester) async {
    final genCompleter = Completer<GeneratedRecipeImage>();
    final ai = _FakeAiService(completer: genCompleter);
    final tracker = _NoopAiUsageTracker();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          recipeAiServiceProvider.overrideWithValue(ai),
          recipeImageStorageProvider.overrideWithValue(_FakeImageStorage()),
          recipeRepositoryProvider.overrideWithValue(_FakeRecipeRepository()),
          aiUsageTrackerProvider.overrideWithValue(tracker),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                ref.watch(authStateChangesProvider);
                return FilledButton(
                  onPressed: () => showRecipeImageGenSheet(
                    context,
                    recipe: const Recipe(id: 'r1', title: 'カレー'),
                  ),
                  child: const Text('開く'),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('開く'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('画像を生成'));
    await tester.tap(find.text('画像を生成'));
    await tester.pump();
    expect(ai.generateCount, 1);

    // AI 生成完了前にウィジェットツリーごと破棄（dispose）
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

    expect(tracker.recordedCounts, [1]);
  });

  testWidgets('AI 生成成功後に画像圧縮が失敗しても利用回数が記録される', (tester) async {
    final ai = _FakeAiService();
    final tracker = _NoopAiUsageTracker();
    final compressor = _RecordingCompressor(shouldThrow: true);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          recipeAiServiceProvider.overrideWithValue(ai),
          recipeImageStorageProvider.overrideWithValue(_FakeImageStorage()),
          recipeImageCompressorProvider.overrideWithValue(compressor),
          recipeRepositoryProvider.overrideWithValue(_FakeRecipeRepository()),
          aiUsageTrackerProvider.overrideWithValue(tracker),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                ref.watch(authStateChangesProvider);
                return FilledButton(
                  onPressed: () => showRecipeImageGenSheet(
                    context,
                    recipe: const Recipe(id: 'r1', title: 'カレー'),
                  ),
                  child: const Text('開く'),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('開く'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('画像を生成'));
    await tester.tap(find.text('画像を生成'));
    await tester.pumpAndSettle();

    expect(ai.generateCount, 1);
    expect(tracker.recordedCounts, [1]);
    expect(find.text('画像の生成に失敗しました。時間をおいて再試行してください。'), findsOneWidget);
  });

  testWidgets('前月のソフトリミット超過データでは当月の警告を表示しない', (tester) async {
    final appUser = AppUser(
      uid: 'u1',
      monthlyAiUsage: const MonthlyAiUsage(
        yearMonth: '2020-01',
        imageGenCount: AiConfig.monthlyImageGenSoftLimit + 10,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateChangesProvider.overrideWith(
            (ref) => Stream.value(_FakeUser()),
          ),
          currentAppUserProvider.overrideWith((ref) => Stream.value(appUser)),
          recipeAiServiceProvider.overrideWithValue(_FakeAiService()),
          recipeImageStorageProvider.overrideWithValue(_FakeImageStorage()),
          recipeRepositoryProvider.overrideWithValue(_FakeRecipeRepository()),
          aiUsageTrackerProvider.overrideWithValue(_NoopAiUsageTracker()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                ref.watch(authStateChangesProvider);
                ref.watch(currentAppUserProvider);
                return FilledButton(
                  onPressed: () => showRecipeImageGenSheet(
                    context,
                    recipe: const Recipe(id: 'r1', title: 'カレー'),
                  ),
                  child: const Text('開く'),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('開く'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        '今月の画像生成回数が目安上限(${AiConfig.monthlyImageGenSoftLimit}枚)を超えています。',
      ),
      findsNothing,
    );
  });
}
