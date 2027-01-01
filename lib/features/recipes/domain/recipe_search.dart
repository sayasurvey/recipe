import 'package:recipe_pocket/features/recipes/domain/recipe.dart';

/// レシピ検索用の文字列正規化・表記ブレ吸収ヘルパー。
///
/// 主な変換内容:
/// - 半角カタカナ → 全角カタカナ（濁点・半濁点合成を含む）
/// - 全角英数・記号 → 半角、全角スペース → 半角スペース
/// - カタカナ → ひらがな
/// - 英字 → 小文字
/// - 料理・食材・調味料でよく発生する表記ブレ（漢字 / ひらがな / カタカナ / 別表記）を代表表記へ統一
class RecipeSearch {
  RecipeSearch._();

  /// 代表表記（キー）と、同じ意味として扱う別表記（値）の定義。
  ///
  /// 誤爆を防ぐため、1文字のひらがな（例: 「す」=酢）は一般語に衝突しやすいことから
  /// 原則含めない。
  static const Map<String, List<String>> _canonicalSynonyms = {
    // 調味料・油脂
    'しょうゆ': ['醤油', '正油', 'しょう油', 'soy sauce'],
    'さとう': ['砂糖'],
    'しお': ['塩'],
    'みそ': ['味噌'],
    'みりん': ['味醂', '味りん'],
    'りょうりしゅ': ['料理酒'],
    'にほんしゅ': ['日本酒'],
    'ごまあぶら': ['ごま油', '胡麻油'],
    'ごま': ['胡麻'],
    'こしょう': ['胡椒', 'コショー'],
    'さらだゆ': ['サラダ油', 'さらだ油'],
    'おりーぶおいる': ['オリーブオイル', 'オリーブ油'],
    'まよねーず': ['マヨネーズ'],
    'けちゃっぷ': ['ケチャップ'],
    'ばたー': ['バター'],
    'はちみつ': ['蜂蜜', 'ハチミツ'],
    'だし': ['出汁'],
    'めんつゆ': ['麺つゆ', '麺汁'],
    'ぽんず': ['ポン酢', 'ぽん酢'],
    'からし': ['辛子', '芥子'],
    'わさび': ['山葵'],
    'とうばんじゃん': ['豆板醤'],
    'てんめんじゃん': ['甜麺醤'],
    'こちゅじゃん': ['コチュジャン'],

    // 粉類・乳製品・乾物
    'こむぎこ': ['小麦粉'],
    'はくりきこ': ['薄力粉'],
    'きょうりきこ': ['強力粉'],
    'かたくりこ': ['片栗粉'],
    'ぱんこ': ['パン粉'],
    'ぎゅうにゅう': ['牛乳'],
    'なまくりーむ': ['生クリーム'],
    'ちーず': ['チーズ'],
    'よーぐると': ['ヨーグルト'],
    'かつおぶし': ['鰹節', 'かつお節', '花かつお'],
    'こんぶ': ['昆布'],
    'わかめ': ['若布'],
    'のり': ['海苔'],
    'うめぼし': ['梅干し', '梅干'],
    'とうふ': ['豆腐'],
    'あぶらあげ': ['油揚げ', '油あげ'],
    'あつあげ': ['厚揚げ', '厚あげ'],
    'こうやどうふ': ['高野豆腐'],

    // 肉・魚介・卵
    'たまご': ['卵', '玉子'],
    'とりにく': ['鶏肉', 'とり肉', 'チキン'],
    'とりもも': ['鶏もも', '鶏モモ', 'とりモモ'],
    'とりむね': ['鶏むね', '鶏ムネ', 'とりムネ'],
    'ささみ': ['鶏ささみ'],
    'てばもと': ['手羽元'],
    'てばさき': ['手羽先'],
    'ぶたにく': ['豚肉', 'ぶた肉', 'ポーク'],
    'ぶたばら': ['豚バラ', '豚ばら', 'ぶたバラ'],
    'ぶたろーす': ['豚ロース', 'ぶたロース'],
    'ぶたこま': ['豚こま', '豚コマ', '豚小間'],
    'ぎゅうにく': ['牛肉', 'ぎゅう肉', 'ビーフ'],
    'ひきにく': ['ひき肉', '挽肉', '挽き肉', 'ミンチ'],
    'えび': ['海老'],
    'いか': ['烏賊'],
    'たこ': ['蛸'],
    'さけ': ['鮭', 'しゃけ', 'サーモン'],
    'さば': ['鯖'],
    'あじ': ['鯵'],
    'いわし': ['鰯'],
    'まぐろ': ['鮪'],
    'かつお': ['鰹'],
    'ぶり': ['鰤'],
    'あさり': ['浅蜊'],
    'ほたて': ['帆立'],
    'ういんなー': ['ウインナー', 'ウィンナー', 'ソーセージ'],

    // 野菜・きのこ・香味野菜
    'しょうが': ['生姜'],
    'にんにく': ['大蒜', 'ニンニク'],
    'たまねぎ': ['玉ねぎ', '玉葱'],
    'ながねぎ': ['長ねぎ', '長葱', '白ねぎ', '白葱'],
    'こねぎ': ['小ねぎ', '小葱', '万能ねぎ', '万能葱'],
    'にんじん': ['人参'],
    'だいこん': ['大根'],
    'じゃがいも': ['じゃが芋', '馬鈴薯', 'ジャガイモ'],
    'さつまいも': ['さつま芋', '薩摩芋', 'サツマイモ'],
    'さといも': ['里芋'],
    'はくさい': ['白菜'],
    'ほうれんそう': ['ほうれん草', '法蓮草'],
    'こまつな': ['小松菜'],
    'ちんげんさい': ['チンゲン菜', '青梗菜'],
    'きゃべつ': ['キャベツ'],
    'れたす': ['レタス'],
    'きゅうり': ['胡瓜'],
    'なす': ['茄子'],
    'かぼちゃ': ['南瓜'],
    'ごぼう': ['牛蒡'],
    'れんこん': ['蓮根'],
    'ぴーまん': ['ピーマン'],
    'ぱぷりか': ['パプリカ'],
    'とまと': ['トマト'],
    'みにとまと': ['ミニトマト', 'プチトマト'],
    'ぶろっこりー': ['ブロッコリー'],
    'あぼかど': ['アボカド'],
    'しいたけ': ['椎茸'],
    'えのき': ['榎茸', 'えのき茸'],
    'まいたけ': ['舞茸'],
    'えりんぎ': ['エリンギ'],
    'もやし': ['萌やし'],
    'おおば': ['大葉', '青じそ', '青しそ', 'しそ'],
    'みょうが': ['茗荷'],
    'みつば': ['三つ葉'],
    'せろり': ['セロリ'],
    'ぱせり': ['パセリ'],
    'えだまめ': ['枝豆'],
    'おくら': ['オクラ'],
    'にら': ['韮'],
    'とうがらし': ['唐辛子'],
    'たかのつめ': ['鷹の爪'],

    // 麺・ごはん・その他よく使う表記
    'ごはん': ['ご飯', '御飯'],
    'こめ': ['お米'],
    'ぱすた': ['パスタ', 'スパゲッティ', 'スパゲティ'],
    'うどん': ['饂飩'],
    'そば': ['蕎麦'],
    'らーめん': ['ラーメン', '拉麺'],
    'かれー': ['カレー'],
    'しちゅー': ['シチュー'],
    'はんばーぐ': ['ハンバーグ'],
    'からあげ': ['唐揚げ', 'から揚げ', '空揚げ'],
    'とんかつ': ['豚カツ', 'トンカツ'],
    'てりやき': ['照り焼き', '照焼き'],
    'にくじゃが': ['肉じゃが', '肉ジャガ'],
    'おやこどん': ['親子丼'],
    'ぎゅうどん': ['牛丼'],
    'ちゃーはん': ['チャーハン', '炒飯'],
    'おむらいす': ['オムライス'],
    'みそしる': ['味噌汁', 'みそ汁'],
    'とんじる': ['豚汁'],
  };

  /// 検索クエリの最大文字数（長文入力によるUIスレッド占有を防止）。
  static const int maxQueryLength = 100;

  /// 1パスの正規表現置換で使用する、正規化済み別表記 → 代表表記のマップ。
  static final Map<String, String> _replacementMap = _buildReplacementMap();

  /// 連鎖置換を防ぐため、長い別表記から順に並べた1パス置換用正規表現。
  static final RegExp? _replacementPattern = _buildReplacementPattern();

  static Map<String, String> _buildReplacementMap() {
    final map = <String, String>{};
    for (final entry in _canonicalSynonyms.entries) {
      final canonical = _normalizeCharacters(entry.key);
      for (final variant in entry.value) {
        final normalizedVariant = _normalizeCharacters(variant);
        if (normalizedVariant.isNotEmpty && normalizedVariant != canonical) {
          map[normalizedVariant] = canonical;
        }
      }
    }
    return Map.unmodifiable(map);
  }

  static RegExp? _buildReplacementPattern() {
    if (_replacementMap.isEmpty) {
      return null;
    }
    // 複合語（「長ねぎ」「ごま油」など）を短い語より先にマッチさせるため、長さ降順でソートする。
    final keys = _replacementMap.keys.toList(growable: false)
      ..sort((a, b) => b.length.compareTo(a.length));
    final pattern = keys.map(RegExp.escape).join('|');
    return RegExp(pattern);
  }

  /// 検索クエリとレシピ文字列の両方に適用する正規化処理。
  ///
  /// 1パスの正規表現置換（[RegExp.replaceAllMapped]）を使うことで、
  /// 置換結果が後続ルールに再ヒットする連鎖置換を構造的に防止する。
  static String normalize(String input) {
    final normalized = _normalizeCharacters(input);
    if (normalized.isEmpty) {
      return normalized;
    }
    final pattern = _replacementPattern;
    if (pattern == null) {
      return normalized;
    }
    return normalized.replaceAllMapped(
      pattern,
      (match) => _replacementMap[match[0]!] ?? match[0]!,
    );
  }

  /// 半角/全角・カタカナ/ひらがな・大文字/小文字の揺れを吸収する。
  static String _normalizeCharacters(String input) {
    if (input.isEmpty) {
      return '';
    }
    final convertedHalfWidthKana = _halfWidthKanaToFullWidth(input);
    final buffer = StringBuffer();
    var lastWasSpace = false;

    for (final rune in convertedHalfWidthKana.runes) {
      int normalizedRune = rune;

      // 全角スペースを半角スペースへ変換
      if (normalizedRune == 0x3000) {
        normalizedRune = 0x20;
      } else if (normalizedRune >= 0xFF01 && normalizedRune <= 0xFF5E) {
        // 全角英数・記号を半角へ変換
        normalizedRune -= 0xFEE0;
      }

      // 全角カタカナ（ァ〜ヶ）をひらがな（ぁ〜ゖ）へ変換
      if (normalizedRune >= 0x30A1 && normalizedRune <= 0x30F6) {
        normalizedRune -= 0x60;
      }

      if (normalizedRune == 0x20 ||
          normalizedRune == 0x09 ||
          normalizedRune == 0x0A ||
          normalizedRune == 0x0D) {
        if (!lastWasSpace && buffer.isNotEmpty) {
          buffer.write(' ');
          lastWasSpace = true;
        }
        continue;
      }

      lastWasSpace = false;
      buffer.writeCharCode(normalizedRune);
    }

    return buffer.toString().trim().toLowerCase();
  }

  /// 半角カタカナ（濁点・半濁点付きを含む）を全角カタカナへ変換する。
  static String _halfWidthKanaToFullWidth(String input) {
    final runes = input.runes.toList(growable: false);
    final buffer = StringBuffer();

    for (var i = 0; i < runes.length; i++) {
      final current = runes[i];
      final fullWidth = _halfWidthKanaMap[current];
      if (fullWidth == null) {
        buffer.writeCharCode(current);
        continue;
      }

      final next = i + 1 < runes.length ? runes[i + 1] : null;
      if (next == 0xFF9E) {
        // 濁点 ﾞ
        final voiced = _voicedKanaMap[fullWidth];
        if (voiced != null) {
          buffer.write(voiced);
          i++;
          continue;
        }
      } else if (next == 0xFF9F) {
        // 半濁点 ﾟ
        final semiVoiced = _semiVoicedKanaMap[fullWidth];
        if (semiVoiced != null) {
          buffer.write(semiVoiced);
          i++;
          continue;
        }
      }

      buffer.write(fullWidth);
    }

    return buffer.toString();
  }

  /// 検索クエリを空白区切りの正規化済みトークン一覧へ分解する。
  ///
  /// 極端に長い入力でメインスレッドが占有されないよう、[maxQueryLength] で切り詰める。
  static List<String> tokenizeQuery(String query) {
    final boundedQuery = _truncateUtf16Safely(query, maxQueryLength);
    final normalized = normalize(boundedQuery);
    if (normalized.isEmpty) {
      return const [];
    }
    return normalized
        .split(' ')
        .where((token) => token.isNotEmpty)
        .toList(growable: false);
  }

  /// サロゲートペアを分断しないよう [maxUnits] 以内で安全に切り詰める。
  static String _truncateUtf16Safely(String input, int maxUnits) {
    if (input.length <= maxUnits) {
      return input;
    }
    var end = maxUnits;
    if (end > 0) {
      final lastCodeUnit = input.codeUnitAt(end - 1);
      // 末尾がハイサロゲート（0xD800〜0xDBFF）の場合は孤立サロゲートを防ぐため1単位手前で切る
      if (lastCodeUnit >= 0xD800 && lastCodeUnit <= 0xDBFF) {
        end -= 1;
      }
    }
    return input.substring(0, end);
  }

  /// [recipe] のタイトル・材料名・備考・味のメモを結合して正規化した検索用文字列を返す。
  static String buildNormalizedHaystack(Recipe recipe) {
    final haystackBuffer = StringBuffer()..write(recipe.title);
    for (final ingredient in recipe.ingredients) {
      haystackBuffer
        ..write(' ')
        ..write(ingredient.name);
    }
    if (recipe.notes != null && recipe.notes!.isNotEmpty) {
      haystackBuffer
        ..write(' ')
        ..write(recipe.notes);
    }
    if (recipe.tasteMemo != null && recipe.tasteMemo!.isNotEmpty) {
      haystackBuffer
        ..write(' ')
        ..write(recipe.tasteMemo);
    }
    return normalize(haystackBuffer.toString());
  }

  /// [recipe] のタイトル・材料名・備考・味のメモに対して検索トークンがすべて一致するか判定する。
  static bool matches(Recipe recipe, List<String> queryTokens) {
    if (queryTokens.isEmpty) {
      return true;
    }
    final normalizedHaystack = buildNormalizedHaystack(recipe);
    for (final token in queryTokens) {
      if (!normalizedHaystack.contains(token)) {
        return false;
      }
    }
    return true;
  }

  /// [recipes] を [query] で絞り込んで返す（AND検索・表記ブレ吸収対応）。
  static List<Recipe> filter(List<Recipe> recipes, String query) {
    final tokens = tokenizeQuery(query);
    if (tokens.isEmpty) {
      return recipes;
    }
    return recipes
        .where((recipe) => matches(recipe, tokens))
        .toList(growable: false);
  }

  static const Map<int, String> _halfWidthKanaMap = {
    0xFF61: '。',
    0xFF62: '「',
    0xFF63: '」',
    0xFF64: '、',
    0xFF65: '・',
    0xFF66: 'ヲ',
    0xFF67: 'ァ',
    0xFF68: 'ィ',
    0xFF69: 'ゥ',
    0xFF6A: 'ェ',
    0xFF6B: 'ォ',
    0xFF6C: 'ャ',
    0xFF6D: 'ュ',
    0xFF6E: 'ョ',
    0xFF6F: 'ッ',
    0xFF70: 'ー',
    0xFF71: 'ア',
    0xFF72: 'イ',
    0xFF73: 'ウ',
    0xFF74: 'エ',
    0xFF75: 'オ',
    0xFF76: 'カ',
    0xFF77: 'キ',
    0xFF78: 'ク',
    0xFF79: 'ケ',
    0xFF7A: 'コ',
    0xFF7B: 'サ',
    0xFF7C: 'シ',
    0xFF7D: 'ス',
    0xFF7E: 'セ',
    0xFF7F: 'ソ',
    0xFF80: 'タ',
    0xFF81: 'チ',
    0xFF82: 'ツ',
    0xFF83: 'テ',
    0xFF84: 'ト',
    0xFF85: 'ナ',
    0xFF86: 'ニ',
    0xFF87: 'ヌ',
    0xFF88: 'ネ',
    0xFF89: 'ノ',
    0xFF8A: 'ハ',
    0xFF8B: 'ヒ',
    0xFF8C: 'フ',
    0xFF8D: 'ヘ',
    0xFF8E: 'ホ',
    0xFF8F: 'マ',
    0xFF90: 'ミ',
    0xFF91: 'ム',
    0xFF92: 'メ',
    0xFF93: 'モ',
    0xFF94: 'ヤ',
    0xFF95: 'ユ',
    0xFF96: 'ヨ',
    0xFF97: 'ラ',
    0xFF98: 'リ',
    0xFF99: 'ル',
    0xFF9A: 'レ',
    0xFF9B: 'ロ',
    0xFF9C: 'ワ',
    0xFF9D: 'ン',
    0xFF9E: '゛',
    0xFF9F: '゜',
  };

  static const Map<String, String> _voicedKanaMap = {
    'カ': 'ガ',
    'キ': 'ギ',
    'ク': 'グ',
    'ケ': 'ゲ',
    'コ': 'ゴ',
    'サ': 'ザ',
    'シ': 'ジ',
    'ス': 'ズ',
    'セ': 'ゼ',
    'ソ': 'ゾ',
    'タ': 'ダ',
    'チ': 'ヂ',
    'ツ': 'ヅ',
    'テ': 'デ',
    'ト': 'ド',
    'ハ': 'バ',
    'ヒ': 'ビ',
    'フ': 'ブ',
    'ヘ': 'ベ',
    'ホ': 'ボ',
    'ウ': 'ヴ',
  };

  static const Map<String, String> _semiVoicedKanaMap = {
    'ハ': 'パ',
    'ヒ': 'ピ',
    'フ': 'プ',
    'ヘ': 'ペ',
    'ホ': 'ポ',
  };
}

/// レシピごとの正規化済み検索テキストをキャッシュし、検索時の再正規化を避けるインデックス。
class RecipeSearchIndex {
  RecipeSearchIndex._(this.recipes, this._normalizedHaystacks);

  /// [recipes] から検索インデックスを構築する。
  factory RecipeSearchIndex.fromRecipes(List<Recipe> recipes) {
    final haystacks = List<String>.generate(
      recipes.length,
      (index) => RecipeSearch.buildNormalizedHaystack(recipes[index]),
      growable: false,
    );
    return RecipeSearchIndex._(recipes, haystacks);
  }

  final List<Recipe> recipes;
  final List<String> _normalizedHaystacks;

  /// キャッシュ済みの正規化済み文字列を使って [query] に一致するレシピ一覧を返す。
  List<Recipe> filter(String query) {
    final tokens = RecipeSearch.tokenizeQuery(query);
    if (tokens.isEmpty) {
      return recipes;
    }
    final results = <Recipe>[];
    for (var i = 0; i < recipes.length; i++) {
      final haystack = _normalizedHaystacks[i];
      var matchesAll = true;
      for (final token in tokens) {
        if (!haystack.contains(token)) {
          matchesAll = false;
          break;
        }
      }
      if (matchesAll) {
        results.add(recipes[i]);
      }
    }
    return List.unmodifiable(results);
  }
}
