---
name: safe-git-push
description: >-
  Use this skill before running git commit, git push, or creating/updating a pull request
  to ensure no unwanted files (e.g., .idea/, .DS_Store, build/) or secrets (e.g., .env,
  API keys, private keys, Firebase credentials) are staged or committed.
---

# Safe Git Push（不要ファイル・機密情報チェック）

コミット・プッシュ・PR 作成を行う前に、不要なファイルや機密情報が誤って含まれていないかを検証する手順。

## チェック手順

1. **ステージング済み・未追跡ファイルの状態を確認する**
   ```bash
   git status --short
   ```
   `.idea/`、`.DS_Store`、ビルド生成物、`*.log`、`.env` などの意図しないファイルが含まれていないか確認する。

2. **自動チェックスクリプトを実行する**
   [check_staged.sh](./scripts/check_staged.sh) を実行し、ステージングされたファイル名と差分内容に禁止パターンがないか検証する。
   ```bash
   bash .agents/skills/safe-git-push/scripts/check_staged.sh
   ```
   - 終了コード `0`: 問題なし（次のステップへ進んでよい）。
   - 終了コード `1`: 禁止ファイルまたは機密情報の疑いあり（コミット・プッシュを中断し、下記「検出時の対処」を実施する）。

3. **差分を最終確認する**
   ```bash
   git diff --cached --stat
   ```
   意図した変更ファイルのみが含まれていること、異常に行数が多い自動生成ファイルが混ざっていないことを確認する。

## 検出時の対処

### 不要ファイル（`.idea/` 等）が検出された場合
1. `.gitignore` に該当パターンがなければ追記する。
2. すでに Git の追跡対象になっている場合は、ローカルファイルを残したまま追跡のみ解除する。
   ```bash
   git rm -r --cached <path>
   ```
3. 再度 `bash .agents/skills/safe-git-push/scripts/check_staged.sh` を実行し、終了コード `0` を確認する。

### 機密情報（`.env`、API キー、秘密鍵等）が検出された場合
1. ステージング解除し、`.gitignore` に追記する。
   ```bash
   git reset HEAD <path>
   ```
2. すでにリモートへプッシュ済みの場合は、履歴の削除だけでなく **該当キーの即時ローテーション（無効化・再発行）** をユーザーに強く推奨する。

## 検証完了条件

- `bash .agents/skills/safe-git-push/scripts/check_staged.sh` が終了コード `0` で終了すること。
- `git diff --cached --stat` に不要ファイルや機密情報が含まれていないこと。
