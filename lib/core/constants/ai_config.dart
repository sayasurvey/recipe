/// Firebase AI Logic（Vertex AI / Agent Platform）の設定定数。
///
/// 仕様書 2.2 に準拠し、将来のモデル更新時に差し替えやすいよう定数を一元管理する。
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

  /// `image_picker` での JPEG 圧縮品質（仕様書 6.3 準拠）。
  static const int pickerImageQuality = 85;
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
