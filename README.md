# Recipe Pocket

散らばったお気に入りのレシピをひとつにまとめ、AI で整理・画像生成・栄養素計算を行う Flutter アプリです。

## セットアップ（Firebase 設定ファイルの生成）

セキュリティと環境分離のため、以下の Firebase 設定ファイルは Git 管理外（`.gitignore`）としています。別環境でビルドする場合は FlutterFire CLI で再生成してください。

- `android/app/google-services.json`
- `ios/Runner/GoogleService-Info.plist`（iOS 対応時）
- `lib/firebase_options.dart`
- `firebase.json`

※ `.firebaserc` はデフォルトの Firebase プロジェクト ID のみを含み機密情報を持たないため、チーム共有用として Git 管理対象とします。

```bash
flutterfire configure --project=recipe-pocket-app
```

## 開発・検証コマンド

```bash
flutter analyze
flutter test
```

## 今後の残タスク（認証・基盤関連）

- Firebase App Check（Play Integrity）の有効化
- GCP API キーのパッケージ名 + SHA-1 / SHA-256 制限設定
- Cloud Storage セキュリティルール設定（Phase 3 画像生成前）
- iOS ビルド対応時の `GoogleService-Info.plist` 配置および URL スキーム設定
- 退会時の Cloud Storage 画像削除・Cloud Functions 側での一括削除検討
- `monthlyAiUsage` のサーバー側（Cloud Functions）管理への移行検討
