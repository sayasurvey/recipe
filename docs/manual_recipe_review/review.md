# レシピ手動登録機能（`feature/7-create-recipe`）レビュー結果

## 1. レビュー概要

- **対象ブランチ**: `feature/7-create-recipe`（`origin/main` との差分＋現在のワークツリー上の未コミット変更・新規ファイル）
- **レビュー観点**: セキュリティ性 / パフォーマンス性 / 保守性 / テストの網羅性
- **静的解析・既存テスト結果**:
  - `flutter analyze`: **問題なし（0件）**
  - `flutter test`: **全122件パス**

全体として、レイヤー分離（Domain / Data / Presentation）、`RecipeValidator` によるバリデーション一元化、`toEditableFirestoreMap()` による Lost Update 防止、`RecipeFormDraft` による不要な再ビルド抑制・Dirty リスナー解除など、非常に丁寧な設計になっています。

以下では、確認された問題点・改善推奨事項を重要度別にまとめます。

---

## 2. サマリー

| 観点 | 総合評価 | 主な指摘事項 |
| :--- | :---: | :--- |
| セキュリティ性 | 良好（要改善あり） | `firestore.rules` の配列要素検証が先頭 `[0]` のみ、`sourceUrl` 正規表現の緩さ |
| パフォーマンス性 | 良好（軽微な改善余地） | `watchRecipes` の 100件固定上限（ページネーション未実装）、フォーム内エラー行の自動スクロール未対応 |
| 保守性 | 良好（軽微な改善余地） | `Recipe` 定数と `firestore.rules` の二重管理、`buildRecipe()` の長大化、無関係なファイル削除の混入 |
| テストの網羅性 | 一部不足 | `firestore.rules` の自動テスト未整備、`RecipeFormDraft` / `RecipeRatingStars` の単体テスト不足 |

---

## 3. セキュリティ性

### 3.1 `firestore.rules`: 配列フィールドの検証が先頭要素 `[0]` のみ
- **重要度**: 中（Moderate / Minor）
- **該当箇所**: [firestore.rules](file:///Users/yona/recipe/firestore.rules#L122-L162)
  - `isValidRecipeIngredients`
  - `isValidRecipeSteps`
  - `isValidRecipeFolderIds`
- **内容**:
  Firestore Security Rules は汎用ループを持たないため、配列サイズ上限（`ingredients`/`steps` は 200、`folderIds` は 50）と先頭要素 `[0]` のみ型・文字数・許可キーを検証しています。そのため、正規クライアントを迂回した直接書き込みを行うと、`[1]` 以降の要素に不正な型・巨大文字列・想定外キーを保存でき、ドキュメント上限（1MB）までのリソース消費やデータ破損が可能です。
  現状は `isOwner(uid)` により自分のデータ配下に限定されているため他ユーザーへの影響はありません。
- **対策**:
  - 現フェーズではコメント記載の通り許容範囲ですが、将来より厳格なデータ整合性・不正書き込み防止が必要になった場合は Cloud Functions 経由の書き込みへ移行する。
  - `Recipe.fromMap` 側で不正型要素をスキップする防御は実装済みのため、これを維持する。

#### Firestore Security Rules 監査サマリー（JSON）
```json
{
  "score": 4,
  "summary": "オーナー認可・createdAt 不変・updatedAt の serverTimestamp 強制・id 一致チェックは堅牢に実装されている。一方で配列要素の2件目以降が未検証である点と、一部 URL 正規表現の緩さが残るため 4 点（Minor）と評価。",
  "findings": [
    {
      "check": "Storage Abuse / Type Safety",
      "severity": "minor",
      "issue": "isValidRecipeIngredients / isValidRecipeSteps / isValidRecipeFolderIds が先頭要素 [0] のみ検証しており、[1] 以降に不正型や巨大データを保存可能。",
      "recommendation": "個人利用の現フェーズでは許容しつつ、厳格化が必要なタイミングで Cloud Functions 経由での書き込みへ移行する。"
    },
    {
      "check": "Type Safety",
      "severity": "minor",
      "issue": "isNullableWebUrl の正規表現 '^https?://[^/\\s]+.*' はホスト検証が緩く、Dart 側の Uri.tryParse と完全一致しない。",
      "recommendation": "可能な範囲で正規表現を調整し、URL リンクを開く UI 実装時にも http/https スキーム検証を必須とする。"
    },
    {
      "check": "Business Logic vs. Rules",
      "severity": "minor",
      "issue": "仕様書 5.2 にある nutrition フィールドが recipes の hasOnly リストに含まれていない（Phase 2 時点では問題ないが Phase 3 で忘れやすい）。",
      "recommendation": "栄養計算機能（Phase 3）実装時に firestore.rules と Recipe モデル・バリデータを同時更新する。"
    }
  ]
}
```

### 3.2 `firestore.rules`: `isNullableWebUrl` とクライアント側検証の差異
- **重要度**: 低（Minor）
- **該当箇所**: [firestore.rules](file:///Users/yona/recipe/firestore.rules#L22-L26) / [recipe_validator.dart](file:///Users/yona/recipe/lib/features/recipes/domain/recipe_validator.dart#L82-L97)
- **内容**:
  ルール側は `value.matches('^https?://[^/\\s]+.*')` であり、`javascript:` スキームや空ホストは拒否できますが、ドットを含まない文字列や改行を含む文字列（`.` が改行にマッチするケース等）に対する判定がクライアント側の `Uri.tryParse` と完全には一致しません。
- **対策**:
  - 現状、`RecipeDetailScreen` では `sourceUrl` をテキスト表示のみで起動していないため実害はありません。
  - 将来タップで外部ブラウザ起動を実装する際は、既存コメント（[recipe_detail_screen.dart](file:///Users/yona/recipe/lib/features/recipes/presentation/recipe_detail_screen.dart#L204-L206)）の通り `http` / `https` スキームのみ許可する防御を必ず入れる。

---

## 4. パフォーマンス性

### 4.1 `watchRecipes` が `limit: 100` 固定でページネーション未実装
- **重要度**: 中（Medium）
- **該当箇所**: [recipe_repository.dart](file:///Users/yona/recipe/lib/features/recipes/data/recipe_repository.dart#L23-L49)
- **内容**:
  読み取りコスト抑制のためデフォルト `limit: 100` を適用していますが、ページネーションが未実装のため 101 件目以降の古いレシピがホーム画面から閲覧できなくなります。また、各レシピドキュメントに最大 200 件の材料・手順が含まれるため、件数が増えると一覧画面の初期読み込み・スナップショット更新ペイロードが大きくなる可能性があります。
- **対策**:
  - 次フェーズでカーソルベースページネーション（`startAfterDocument`）および複合クエリ用インデックスを実装する。
  - 将来画像表示を追加する際は、`cached_network_image` とリサイズキャッシュ（`memCacheWidth` 等）を設定する。

### 4.2 フォーム送信時の画面外エラー行へのスクロール未対応
- **重要度**: 低（Low / UX 影響）
- **該当箇所**: [recipe_form_screen.dart](file:///Users/yona/recipe/lib/features/recipes/presentation/recipe_form_screen.dart#L100-L115)
- **内容**:
  `SliverReorderableList` の遅延ビルドにより、材料や手順が多数ある場合、画面外の行で整合性エラーが発生すると `errorIngredientKeyNotifier` / `errorStepKeyNotifier` が更新されて SnackBar は出ますが、該当行まで自動スクロールされません。
- **対策**:
  - エラー発生時に対象インデックスが概算でも画面内に入るよう `ScrollController` でスクロールするか、SnackBar 文言で該当行番号（例:「5番目の材料に材料名を入力してください。」）を案内すると実運用上の操作性が向上します。

### 4.3 `errorIngredientKeyNotifier` / `errorStepKeyNotifier` 更新時のリスト全体再評価
- **重要度**: 低（Low）
- **該当箇所**: [recipe_form_screen.dart](file:///Users/yona/recipe/lib/features/recipes/presentation/recipe_form_screen.dart#L261-L283) / [recipe_form_screen.dart](file:///Users/yona/recipe/lib/features/recipes/presentation/recipe_form_screen.dart#L317-L339)
- **内容**:
  `ValueListenableBuilder<String?>` が `SliverReorderableList` 全体をラップしているため、エラーキーが切り替わるたびに表示中アイテム全体が再ビルドされます。上限 200 件かつ遅延ビルドなので実用上大きな問題はありませんが、将来さらに重くなる場合は行単位で `ValueListenableBuilder` / `ValueListenable<bool>` に絞る余地があります。

---

## 5. 保守性

### 5.1 バリデーション上限値の二重管理（Dart 定数 vs `firestore.rules`）
- **重要度**: 中（Medium）
- **該当箇所**:
  - [recipe.dart](file:///Users/yona/recipe/lib/features/recipes/domain/recipe.dart#L186-L202)
  - [firestore.rules](file:///Users/yona/recipe/firestore.rules#L125-L214)
- **内容**:
  `Recipe.maxTitleLength` などの定数と `firestore.rules` の数値リテラルが手動同期となっています。将来どちらかの値だけを変更すると、クライアント側では保存できるのに Firestore ルールで `permission-denied` になる、またはその逆の不整合が発生します。
- **対策**:
  - コメントで相互参照を明記し、後述の Firestore Rules テストで境界値（上限値ちょうど／上限値+1）を検証する。

### 5.2 `RecipeFormDraft.buildRecipe()` の責務がやや大きい
- **重要度**: 低（Low）
- **該当箇所**: [recipe_form_draft.dart](file:///Users/yona/recipe/lib/features/recipes/presentation/recipe_form_draft.dart#L280-L401)
- **内容**:
  `buildRecipe()` が約 120 行あり、材料の整合性検証・手順の整合性検証・数値パース・`Recipe` 組み立てを 1 メソッドで行っています。
- **対策**:
  - 材料行検証、手順行検証、数値パース等をプライベートメソッドへ軽く分割すると可読性と変更時の安全性が向上します。

### 5.3 本機能と無関係なドキュメント削除が差分に含まれている
- **重要度**: 低（Low / Git 運用）
- **該当箇所**: `git diff --stat origin/main` に `docs/google_login_review/review.md` の削除（183行削除）が含まれています。
- **対策**:
  - 意図した削除かどうかを確認し、別タスクであれば元に戻すかコミットを分離する。

---

## 6. テストの網羅性

現在のテスト（全 122 件）は主要な正常系・異常系・境界値・二重送信防止・Dirty 検知・画面外バリデーションまで幅広くカバーできていますが、以下の領域が不足しています。

### 6.1 `firestore.rules` の自動テストが未整備（優先度: 高）
- **対象**: [firestore.rules](file:///Users/yona/recipe/firestore.rules)
- **不足している検証**:
  - 未認証・別ユーザー（`uid != request.auth.uid`）による読み書き拒否
  - `create` 時の `id != recipeId` / `createdAt != request.time` / `updatedAt != request.time` 拒否
  - `update` 時の `createdAt` 変更・後付け拒否
  - 必須フィールド欠落・文字数／件数上限超過・不正 `sourceType` / `imageSource` / `rating` / `servings` の拒否
  - 定義外コレクション・パスへの読み書き拒否
- **対策**:
  - Firebase Emulator Suite + `@firebase/rules-unit-testing` 等でルールテストを追加する。

### 6.2 `RecipeFormDraft` の直接ユニットテストがない（優先度: 中）
- **対象**: [recipe_form_draft.dart](file:///Users/yona/recipe/lib/features/recipes/presentation/recipe_form_draft.dart)
- **不足している検証**:
  - 既存 `ing_5` 存在時の ID 採番・衝突回避、および削除後の挙動
  - `markDirty()` / `clearDirty()` によるリスナー解除と再通知抑止
  - `removeIngredient` / `removeStep` 実行時に対象行のエラーキーがクリアされること
  - `dispose()` が問題なく全コントローラ・Notifier を解放すること

### 6.3 `RecipeRepository` の異常系テストに一部抜けあり（優先度: 低）
- **対象**: [recipe_repository_test.dart](file:///Users/yona/recipe/test/features/recipes/recipe_repository_test.dart)
- **不足している検証**:
  - `updateRecipe` におけるバリデーション異常系（現在は `createRecipe` 中心）
  - `watchRecipes` / `watchRecipe` のストリームエラー伝播

### 6.4 UI・Widget テストの細部（優先度: 低）
- **不足している検証**:
  - [recipe_rating_stars.dart](file:///Users/yona/recipe/lib/features/recipes/presentation/widgets/recipe_rating_stars.dart) の単体テスト（`rating` 丸め・`clamp(0, 5)`・`showEmptyStars`・`Semantics` ラベル）
  - `RecipeFormScreen` でエラー発生時に対象行が赤枠表示（`hasError: true`）となり、その行を削除するとエラー状態が解除されること
  - `RecipeFormScreen` で引用元種別を `Webサイト` → `手動入力` → `Webサイト` と切り替えた際の入力保持、および `Webサイト` で不正 URL 入力後に `手動入力` へ戻した際の保存成功挙動
  - 編集モードで `notes` / `tasteMemo` を変更して保存した場合の反映確認

---

## 7. 推奨アクション順序

1. **高**: `firestore.rules` の自動テスト環境を導入し、認可・境界値・`createdAt` 不変の回帰テストを追加する。
2. **中**: `docs/google_login_review/review.md` 削除の意図を確認し、必要なら復元／コミット分離する。
3. **中**: `RecipeFormDraft` の直接ユニットテストを追加し、エラー時の UX（対象行番号の案内や自動スクロール）を必要に応じて改善する。
4. **低（次フェーズ可）**: `watchRecipes` のページネーション対応、Phase 3 実装時の `nutrition` ルール追加、`buildRecipe()` の分割。
