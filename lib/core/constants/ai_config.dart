/// Firebase AI Logic（Vertex AI / Agent Platform）の設定定数。
///
/// 仕様書 2.2 に準拠し、将来のモデル更新時に差し替えやすいよう定数を一元管理する。
/// TODO(config): モデル廃止や切替をアプリ再リリースなしで行えるよう、
/// 将来的に Firebase Remote Config での動的取得への移行を検討する。
class AiConfig {
  AiConfig._();

  /// Firebase AI Logic のリージョン（Agent Platform / Vertex AI バックエンド）。
  static const String location = 'global';

  /// レシピ本写真OCR・構造化抽出に使用するデフォルトモデル（仕様書 2.2）。
  static const String extractModelName = 'gemini-3.5-flash-lite';

  /// 料理サムネイル画像生成に使用するデフォルトモデル（仕様書 2.2）。
  static const String imageGenModelName = 'gemini-nano-banana-2.1';

  /// 1回の写真取り込みで添付できる最大枚数（トークンコストと応答時間の保護）。
  static const int maxBookPhotosPerRequest = 5;

  /// `image_picker` でのリサイズ上限（長辺ピクセル目安・仕様書 6.3 準拠）。
  static const double pickerMaxImageDimension = 1600;

  /// OCR 取り込み時の画像圧縮上限（長辺ピクセル目安・文字認識精度維持のため 1600px）。
  static const int ocrImageMaxDimension = 1600;

  /// `image_picker` での JPEG 圧縮品質（仕様書 6.3 準拠）。
  static const int pickerImageQuality = 85;

  /// Cloud Storage へ保存する際の画像リサイズ上限（長辺ピクセル目安・仕様書 3.5 準拠）。
  static const int uploadImageMaxDimension = 1024;

  /// Cloud Storage へ保存する際の JPEG 圧縮品質（仕様書 3.5 準拠）。
  static const int uploadImageQuality = 85;

  /// Cloud Storage セキュリティルールと一致させた最大アップロードバイト数（5MB）。
  static const int maxUploadImageBytes = 5 * 1024 * 1024;

  /// `image_picker` 選択直後にメモリへ読み込む最大ファイルサイズ（OOM 防止・20MB）。
  static const int maxPickedImageBytes = 20 * 1024 * 1024;

  /// 画像生成リクエストへ添付する参照写真の最大枚数。
  static const int maxReferencePhotosForImageGen = 2;

  /// サムネイル一括生成時の同時並列数上限。
  static const int maxParallelImageGen = 2;

  /// レシピ一括保存時の同時並列数上限。
  static const int maxParallelRecipeSave = 2;

  /// ユーザー入力プロンプト（追加指示）の最大文字数。
  static const int maxCustomPromptLength = 300;

  /// AI 抽出された説明文（画像生成プロンプト用）の最大文字数。
  static const int maxDescriptionLength = 500;

  /// AI 抽出された見た目ヒント（画像生成プロンプト用）の最大文字数。
  static const int maxVisualHintLength = 500;

  /// AI 処理のタイムアウト（レシピ抽出）。
  static const Duration extractTimeout = Duration(seconds: 60);

  /// AI 処理のタイムアウト（画像生成）。
  static const Duration imageGenTimeout = Duration(seconds: 60);

  /// Web ページ HTML 取得のタイムアウト。
  static const Duration webFetchTimeout = Duration(seconds: 15);

  /// Web 参照画像ダウンロードのタイムアウト。
  static const Duration webImageFetchTimeout = Duration(seconds: 10);

  /// Web ページ HTML 読み込みの最大バイト数（4MB・OOM 防止）。
  static const int maxWebHtmlBytes = 4 * 1024 * 1024;

  /// Gemini へ送信する Web 本文テキストの最大文字数（トークンコスト保護）。
  static const int maxWebContentChars = 12000;

  /// Web リダイレクト追跡の最大回数。
  static const int maxWebRedirects = 5;

  /// YouTube oEmbed レスポンス読み込みの最大バイト数（128KB）。
  static const int maxYouTubeOEmbedBytes = 128 * 1024;

  /// レシピ抽出時に人数が不明・不正な場合の既定人数。
  static const double defaultRecipeServings = 2;

  /// 月次画像生成のソフトリミット（仕様書 6.1 想定 45枚/月 に基づく安全目安）。
  static const int monthlyImageGenSoftLimit = 60;

  /// 月次レシピ抽出のソフトリミット。
  static const int monthlyExtractSoftLimit = 60;

  /// 月次抽出回数のソフトリミット超過警告メッセージ。
  static const String extractSoftLimitWarning =
      '今月の抽出回数が目安上限($monthlyExtractSoftLimit回)を超えています';

  /// 月次画像生成回数のソフトリミット超過警告メッセージ。
  static const String imageGenSoftLimitWarning =
      '今月の画像生成回数が目安上限($monthlyImageGenSoftLimit枚)を超えています';
}

/// Gemini 画像生成で選択できるスタイルプリセット（仕様書 3.5）。
enum RecipeImageStyle {
  naturalPhoto(
    id: 'natural_photo',
    label: '自然な料理写真風',
    promptInstruction:
        'Natural food photography shot with a 50mm lens, soft natural daylight '
        'from a window, appetizing realistic texture, shallow depth of field, '
        'clean ceramic tableware on a warm wooden table.',
  ),
  cafe(
    id: 'cafe',
    label: 'おしゃれなカフェ風',
    promptInstruction:
        'Bright stylish cafe food photography, minimalist matte plate, '
        'linen napkin, soft morning light, airy pastel background, '
        'editorial magazine quality.',
  ),
  japanese(
    id: 'japanese',
    label: '和食・小鉢風',
    promptInstruction:
        'Japanese home-cooked food photography, handcrafted stoneware dish, '
        'warm neutral table setting, gentle diffused light, authentic and calm '
        'atmosphere.',
  ),
  illustration(
    id: 'illustration',
    label: 'イラスト風',
    promptInstruction:
        'Warm watercolor cookbook illustration style, soft hand-drawn lines, '
        'cozy and appetizing colors, clean cream background, no text.',
  );

  const RecipeImageStyle({
    required this.id,
    required this.label,
    required this.promptInstruction,
  });

  final String id;
  final String label;
  final String promptInstruction;
}
