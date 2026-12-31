# Googleログイン機能実装ブランチ レビュー結果

- **対象ブランチ**: `feature/5-login`（`main` / `f0dd5ab` からの未コミット変更・新規ファイルを含む）
- **レビュー日**: 2026-12-30
- **レビュー観点**: セキュリティ性 / パフォーマンス性 / 保守性 / テストの網羅性
- **静的解析・テスト結果**:
  - `flutter analyze`: **問題なし（0 errors / 0 warnings）**
  - `flutter test --coverage`: **全18件パス**（全体行カバレッジ **63.2%**: 338 / 535行）

---

## 総合評価

| 観点 | 評価 | サマリー |
| :--- | :---: | :--- |
| **セキュリティ性** | B+ | オーナー限定アクセス・再認証必須の退会処理・`.gitignore` 除外など基本設計は良好。`firestore.rules` の `update` 時バリデーションや `monthlyAiUsage` の改ざん余地、リリース時のログ出力に改善余地あり。 |
| **パフォーマンス性** | A- | `select` による再購読抑止、プロフィール未変更時の書き込みスキップ、Google Sign-In 初期化キャッシュ、400件バッチ削除など配慮されている。ルーター更新条件や大量データ削除時の移行計画が改善ポイント。 |
| **保守性** | A- | Feature-first 構成、DI 対応の `AuthService`、共通化された `AuthController` など見通しが良くコメントも丁寧。仕様書との技術スタック差異（`freezed`）や `AuthService` の責務肥大化防止を今後整理したい。 |
| **テストの網羅性** | C+ | ルーター・画面表示・エラーマッピングはカバーできているが、中核である `AuthService` の実処理（**14.5%**）や `firestore.rules` の自動テストが未実装。 |

---

## 1. セキュリティ性

### 良い点
- **本人限定アクセス制御 (`firestore.rules`)**
  - `isOwner(uid)` により `request.auth != null && request.auth.uid == uid` を徹底しており、末尾の `match /{document=**}` でデフォルト全拒否されている。
  - `users/{uid}` は `hasOnly` / `hasAll` によるスキーマ制限、文字列長制限（`displayName`: 100 / `email`: 254 / `photoUrl`: 2048）、`createdAt` の変更禁止が組み込まれている。
- **退会時の再認証必須フロー (`lib/features/auth/data/auth_service.dart`)**
  - `deleteAccount()` の先頭で `_reauthenticateWithGoogle(user)` を実行し、再認証キャンセル・失敗時は Firestore データを削除せず中断する設計になっている。
- **機密・設定ファイルの Git 追跡除外 (`.gitignore`)**
  - `android/app/google-services.json`, `ios/Runner/GoogleService-Info.plist`, `lib/firebase_options.dart`, `firebase.json` が `.gitignore` に登録されており、`git ls-files` 上も未追跡。
  - `git status` 上も `.env`、秘密鍵、`.DS_Store`、IDE 生成物、`build/` の混入はない。

### 指摘・改善事項

| 重要度 | 対象ファイル | 内容と推奨対応 |
| :---: | :--- | :--- |
| **中** | `firestore.rules` | **`recipes` / `folders` の `update` 時バリデーション不足（Update Bypass / DoS リスク）**<br>`create` / `update` とも `keys().size() <= 40` と `title`（`folders` は `name`）の長さチェックはあるが、`ingredients`, `steps`, `notes`, `tasteMemo`, `imageUrl`, `sourceUrl` 等の型・サイズ上限が未定義。また、`update` 時に既存ドキュメントに `createdAt` が無い場合、非 timestamp 値や任意日時を後から書き込める（`isCreatedAtUnchanged()` が `!('createdAt' in resource.data)` で通過するため）。Phase 2 実装時に型・配列長・文字列長制限と `update` 時の `createdAt is timestamp` チェックを追加すること。 |
| **中** | `firestore.rules` | **`monthlyAiUsage` をクライアントから任意に書き換え可能**<br>現在のルールでは `users/{uid}` の `update` で各カウントを `0` にリセットしたり、任意の `yearMonth` に変更可能。仕様書 6.3 のソフトリミットを厳格に運用する場合は、将来的に Cloud Functions 側でのみ更新する構成（またはルールでの増加のみ許可）を検討すること。 |
| **中** | `lib/features/auth/data/auth_service.dart` | **退会処理の部分失敗によるデータ不整合リスク**<br>`_deleteUserFirestoreData(user.uid)` 完了後に `user.delete()` がネットワーク断等で失敗すると、「Firestore データのみ消失して Firebase Auth アカウントが残る」状態になり得る。コード内の TODO 通り、将来的に Cloud Functions 側での一括削除・再試行へ移行することを推奨。 |
| **中** | `lib/features/auth/data/auth_service.dart` | **予期しない例外の詳細ログ出力**<br>`debugPrint('signInWithGoogle unexpected error: $e\n$st')` などで例外詳細とスタックトレースを出力している。リリースビルドで機密情報やトークン断片がログに出力されないよう、`kDebugMode` でのガードまたはログのサニタイズ、本番向けクラッシュ収集の導入を検討すること。 |
| **中** | `.firebaserc` | **追跡方針の明確化**<br>`.firebaserc`（デフォルトプロジェクト ID を含む）が未追跡かつ `.gitignore` 未登録。チームで共有するならコミットし、ローカル管理にするなら `.gitignore` に追加する方針を決めること。 |
| **低** | `firestore.rules` | **`yearMonth` / `photoUrl` / `timestamp` の検証厳密化**<br>- `yearMonth` の正規表現 `^\\d{4}-\\d{2}$` は `2026-00` や `2026-99` も許可するため、`^(19|20)\\d{2}-(0[1-9]|1[0-2])$` 等に厳密化可能。<br>- `photoUrl` は長さ制限のみで `https://` 等のスキーム制限がない。<br>- `createdAt` / `updatedAt` は `is timestamp` のみのため、必要であれば `== request.time` 検証を追加可能。 |
| **低** | `README.md` | **`.gitignore` 除外ファイル一覧の記載漏れ**<br>`.gitignore` に追加された `firebase.json` が `README.md` の除外ファイル一覧に記載されていない。 |
| **情報** | `android/app/src/main/AndroidManifest.xml` | **Release ビルド時の `INTERNET` パーミッション確認**<br>debug / profile マニフェストには Flutter テンプレートで含まれることが多いが、本体 `AndroidManifest.xml` に `<uses-permission android:name="android.permission.INTERNET" />` が明示されていない。実機 Release ビルドでの通信動作を確認し、必要に応じて明示追記すること。 |
| **情報** | 基盤設定全般（残タスク） | README 記載の **Firebase App Check（Play Integrity）**、**Cloud Storage セキュリティルール**、および **GCP API キーのパッケージ名 + SHA-1/SHA-256 制限** を Phase 3 / リリース前に必ず実施すること。 |

#### `firestore.rules` 監査スコア（参考）
- **スコア**: **3.5 / 5**
  - ユーザー単位のアクセス分離と `users/{uid}` の基本検証は堅牢。
  - 一方で、`recipes` / `folders` のフィールド検証がまだ最小限であること、`monthlyAiUsage` のクライアント改ざん余地があることから減点（現 Phase 1 時点としては妥当なベースライン）。

---

## 2. パフォーマンス性

### 良い点
- **不要な Firestore 再購読の防止 (`lib/features/auth/presentation/auth_providers.dart`)**
  - `currentAppUserProvider` が `authStateChangesProvider.select((asyncUser) => asyncUser.value?.uid)` を使用しており、トークン更新等で同一ユーザーの `User` インスタンスが変わっても再購読されない。
- **不要な Firestore 書き込みのスキップ (`lib/features/auth/data/auth_service.dart`)**
  - `_upsertUserProfile()` で `displayName` / `email` / `photoUrl` に変化がない場合は `transaction.set` を行わない。
- **Google Sign-In 初期化キャッシュ (`lib/features/auth/data/auth_service.dart`)**
  - `_googleInitFuture` で初期化処理を1回に抑えつつ、失敗時はキャッシュをクリアして再試行できるようにしている。
- **バッチ削除の上限配慮 (`lib/features/auth/data/auth_service.dart`)**
  - `_deleteCollection()` で Firestore のバッチ上限（500件）を下回る `batchSize = 400` でページング削除している。

### 指摘・改善事項

| 重要度 | 対象ファイル | 内容と推奨対応 |
| :---: | :--- | :--- |
| **中** | `lib/features/auth/data/auth_service.dart` | **大量データ退会時の直列バッチ削除負荷**<br>`_deleteCollection()` が `while (true)` で直列に `get` → `batch.commit` を繰り返すため、レシピ・フォルダが数千件規模になると処理時間や途中失敗リスクが増大する。Phase 4 以降の Cloud Functions 移行時に解消するのが望ましい。 |
| **低** | `lib/core/router/app_router.dart` | **`redirect` の不要な再評価**<br>`_AuthRouterRefreshNotifier` が `authStateChangesProvider` 全体を `listen` しているため、トークン更新等でも `notifyListeners()` が発火し得る。`isLoading` と `value?.uid != null` の組のみを `select` して監視すると不要な判定を減らせる。 |
| **低** | `lib/features/auth/data/auth_service.dart` | **ログインごとの Firestore トランザクション読取**<br>`signInWithGoogle()` のたびに必ず1回のトランザクション読取が発生する。個人利用規模では無料枠に対してごく軽微だが、将来ユーザー数が増えた場合は必要性を再評価する余地あり。 |
| **低** | `lib/features/settings/presentation/settings_screen.dart` | **プロフィール画像のキャッシュ未対応**<br>`CircleAvatar` に標準の `NetworkImage` を使用しており、オフライン環境では読み込み失敗のたびに `onForegroundImageError` が発生する可能性がある。Phase 2 で `cached_network_image` 導入時に統一すると良い。 |

---

## 3. 保守性

### 良い点
- **クリーンなディレクトリ構成**
  - `lib/core/{router,theme}` と `lib/features/<feature>/{domain,data,presentation}` に整理されており、今後の Phase 2/3 機能追加に対応しやすい。
- **DI と責務の整理**
  - `AuthService` が `FirebaseAuth`, `FirebaseFirestore`, `GoogleSignIn` をコンストラクタ注入可能になっており、テスト時の差し替えを意識できている。
  - `AuthController._runAuthAction()` でローディング・エラー遷移・`ref.mounted` チェックが共通化されている。
  - `AuthErrorListenerX` 拡張により SnackBar 表示と状態クリアが画面間で統一されている。
- **静的解析・コメント品質**
  - `flutter analyze` がゼロ警告・ゼロエラー。
  - 各クラス・メソッドに日本語のドキュメンテーションコメントが丁寧に記述されている。

### 指摘・改善事項

| 重要度 | 対象ファイル | 内容と推奨対応 |
| :---: | :--- | :--- |
| **中** | `lib/features/auth/data/auth_service.dart` | **複数責務の集中（SRP）**<br>`AuthService` が Firebase Auth / Google Sign-In / Firestore（`users/{uid}` CRUD・サブコレクション削除）をすべて担当している。Phase 2 以降でユーザー設定等が増えるタイミングで、`UserRepository`（Firestore 側）を分離すると変更影響範囲を抑えやすい。 |
| **中** | `lib/features/auth/domain/app_user.dart` / `docs/specification.md` | **仕様書との技術スタック差異**<br>仕様書 2.1 ではデータモデルに `freezed` / `json_serializable` 採用と記載されているが、`AppUser` / `MonthlyAiUsage` は手書き実装。Phase 2 でレシピ・フォルダ等のモデルを増やす前に、`freezed` へ統一するか手書き方針に変更して仕様書を更新するか決めておくこと。 |
| **低** | `lib/features/auth/data/auth_service.dart` / `lib/firebase_options.dart` | **未サポートプラットフォーム分岐の整合**<br>`auth_service.dart` には `kIsWeb` 分岐があるが、`DefaultFirebaseOptions.currentPlatform` は Android 以外で `UnsupportedError` を投げる。iOS / Web 展開時に設定と結合テストをセットで追加すること。 |
| **低** | `lib/features/home/presentation/home_screen.dart` / `lib/features/settings/presentation/settings_screen.dart` | **表示名フォールバック文言の揺れ**<br>`displayName` が空の場合、ホーム画面では `'ゲスト'`、設定画面では `'Google ユーザー'` と表記が異なる。定数化またはヘルパー化して統一すると UX・保守性ともに向上する。 |
| **低** | `lib/features/auth/data/auth_service.dart` | **コレクション名・バッチサイズ等の定数化**<br>`'users'`, `'recipes'`, `'folders'` や `batchSize = 400` がメソッド内に直書きされている。今後複数リポジトリから参照するタイミングで定数クラスへ集約することを推奨。 |
| **低** | `lib/features/auth/presentation/auth_providers.dart` | **`listenAuthError` での即時 `clearError()`**<br>エラー表示と同時に `AsyncData(null)` に戻すため、将来「エラー状態を画面にインラインで残したい」要件が追加される場合は、イベント通知と永続状態の分離を検討すると良い。 |

---

## 4. テストの網羅性

### カバレッジ計測結果（`flutter test --coverage`）

| ファイル | カバー行数 / 総行数 | 行カバレッジ |
| :--- | :---: | :---: |
| `lib/features/home/presentation/home_screen.dart` | 25 / 25 | **100.0%** |
| `lib/core/theme/app_theme.dart` | 16 / 17 | **94.1%** |
| `lib/core/router/app_router.dart` | 35 / 38 | **92.1%** |
| `lib/features/auth/presentation/login_screen.dart` | 32 / 35 | **91.4%** |
| `lib/features/settings/presentation/settings_screen.dart` | 118 / 135 | **87.4%** |
| `lib/features/home/presentation/main_shell_screen.dart` | 7 / 10 | **70.0%** |
| `lib/features/auth/presentation/auth_providers.dart` | 30 / 43 | **69.8%** |
| `lib/features/auth/domain/app_user.dart` | 53 / 82 | **64.6%** |
| `lib/main.dart` | 5 / 10 | **50.0%** |
| `lib/features/auth/data/auth_service.dart` | **16 / 110** | **14.5%** |
| `lib/features/folders/presentation/folders_screen.dart` | 1 / 17 | **5.9%** |
| `lib/firebase_options.dart` | 0 / 13 | **0.0%** |
| **合計** | **338 / 535** | **63.2%** |

### 不足している主なテストケース（優先度順）

1. **[高] `AuthService` の主要処理ユニットテスト（現在 14.5%）**
   - 現在は `mapFirebaseAuthError` / `mapGoogleSignInError` の変換テストのみ。
   - 追加推奨（`mocktail` / `fake_cloud_firestore` 等の導入を検討）：
     - `signInWithGoogle()`:
       - 初回ログイン時に `users/{uid}` が作成される（`createdAt` / `updatedAt` / `monthlyAiUsage` 含む）
       - 既存ユーザーでプロフィール変更なしなら書き込みがスキップされる
       - 既存ユーザーでプロフィール変更ありなら `createdAt` を保持したまま更新される
       - ユーザーキャンセル時に `null` を返しエラーにならない
       - `idToken` が null / 空のときに `AuthFailure` を投げる
       - `GoogleSignInException` / `FirebaseAuthException` / 予期しない例外が `AuthFailure` に変換される
     - `signOut()`:
       - 正常終了
       - Google 側 `signOut()` が例外を投げても Firebase Auth の `signOut()` が呼ばれる
     - `deleteAccount()`:
       - `currentUser == null` の場合に何もしない
       - 再認証キャンセル時に Firestore 削除・`user.delete()` が実行されない
       - 再認証成功時に「Firestore 削除 → `user.delete()` → `disconnect()`」の順で実行される
       - `batchSize`（400件）を超えるドキュメントが複数バッチで全件削除される
       - `disconnect()` 失敗時でも例外で落ちない
     - `watchAppUser(uid)`: ドキュメント存在時・不存在時
2. **[高] `firestore.rules` のセキュリティルールテスト**
   - Firebase Emulator Suite（`@firebase/rules-unit-testing`）で以下を自動検証する：
     - 未認証ユーザーの読み書き拒否
     - 他ユーザー配下（`users/{otherUid}/**`）の読み書き拒否
     - `createdAt` の変更・改ざん拒否
     - `monthlyAiUsage` の不正形式・負値・必須キー欠落拒否
     - `displayName` / `email` / `photoUrl` / `title` / `name` の文字数上限超過拒否
3. **[中] `AppUser.fromFirestore` のユニットテスト**
   - `app_user_test.dart` に Firestore スナップショットからの変換（`Timestamp` → `DateTime`、欠損フィールド時のデフォルト値）テストを追加する。
4. **[中] `AuthController` / `currentAppUserProvider` のエッジケーステスト**
   - `signInWithGoogle()` 成功時（非 null の `UserCredential` を返すケース）
   - `signOut()` 失敗時のエラー状態遷移
   - 非同期処理中に Provider が `dispose` された場合の `ref.mounted` ガード
   - `currentAppUserProvider` が `uid == null` のとき `null` を返すこと、同一 `uid` 更新時に再購読しないこと
5. **[中] `SettingsScreen` / `LoginScreen` の操作結合テスト**
   - `SettingsScreen`: 確認ダイアログの「ログアウト」「削除する」押下で実際に `AuthController` の処理が呼ばれること、処理中のオーバーレイ表示・タップ無効化、エラー時の SnackBar 表示、利用規約ダイアログの表示。
   - `LoginScreen`: ボタンタップで `signInWithGoogle()` が呼ばれること、ローディング中のスピナー表示と二重タップ防止、エラー時の SnackBar 表示。
6. **[低] `MainShellScreen` / `FoldersScreen` のテスト**
   - ボトムナビゲーションのタブ切り替え動作（ホーム ↔ フォルダ ↔ 設定）および `FoldersScreen` の表示確認。

---

## 推奨アクションまとめ

### マージ前に実施を推奨
1. `AuthService` の主要フロー（`signInWithGoogle` / `signOut` / `deleteAccount`）のユニットテスト追加
2. `.firebaserc` の追跡方針決定（コミットまたは `.gitignore` 追加）と `README.md` への `firebase.json` 追記
3. `firestore.rules` の `update` 時の `createdAt` チェック強化・`yearMonth` 正規表現厳密化
4. `debugPrint` への `kDebugMode` ガード追加
5. Release ビルドでの `INTERNET` パーミッション動作確認（必要なら `AndroidManifest.xml` に明示追記）

### 次フェーズ（Phase 2〜4）に向けて計画的に対応
1. `firestore.rules` の Emulator 自動テスト整備および `recipes` / `folders` の詳細スキーマ検証追加
2. `UserRepository` 分離と `freezed` 方針（仕様書 2.1 との整合）の決定
3. `monthlyAiUsage` のサーバー側管理・退会処理の Cloud Functions 移行
4. App Check（Play Integrity）・Cloud Storage ルール・API キー制限の設定
5. `cached_network_image` 導入および `AppRouter` の `select` 最適化
