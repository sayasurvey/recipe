#!/usr/bin/env bash
set -euo pipefail

# ステージング済みのファイル一覧を取得（削除されたファイルは除外）
staged_files=$(git diff --cached --name-only --diff-filter=ACMR)

if [[ -z "$staged_files" ]]; then
  echo "OK: ステージングされたファイルはありません。"
  exit 0
fi

errors=0

# 1. 禁止ファイルパス・拡張子チェック
forbidden_path_regex='(^|/)\.env(\..+)?$|(^|/)\.idea/|(^|/)\.DS_Store$|(^|/)Thumbs\.db$|\.(pem|key|p8|p12|jks|keystore|mobileprovision|log)$|(^|/)key\.properties$|service-account.*\.json$|firebase-adminsdk.*\.json$|(^|/)google-services\.json$|(^|/)GoogleService-Info\.plist$|(^|/)credentials\.json$|(^|/)client_secret.*\.json$'

while IFS= read -r file; do
  # .env.example は許可
  if [[ "$file" =~ (^|/)\.env(\.[^/]+)?\.example$ ]]; then
    continue
  fi
  if [[ "$file" =~ $forbidden_path_regex ]]; then
    echo "ERROR [禁止ファイル]: $file"
    errors=1
  fi
done <<< "$staged_files"

# 2. 差分（追加行）の機密パターンチェック
# よくある API キー・秘密鍵ヘッダ・トークン形式を検出
secret_content_regex='(AIza[0-9A-Za-z_-]{35}|BEGIN (RSA |EC |OPENSSH |DSA )?PRIVATE KEY|gh[pousr]_[0-9A-Za-z]{36}|AKIA[0-9A-Z]{16}|sk-[0-9A-Za-z]{20,})'

added_lines=$(git diff --cached -U0 -- . ':!.agents/skills/safe-git-push/scripts/check_staged.sh' | grep -E '^\+[^+]' || true)
if [[ -n "$added_lines" ]]; then
  matches=$(echo "$added_lines" | grep -En "$secret_content_regex" || true)
  if [[ -n "$matches" ]]; then
    echo "ERROR [機密情報の可能性]: 追加行に秘密鍵・APIキーのパターンが含まれています。"
    echo "$matches"
    errors=1
  fi
fi

if [[ $errors -ne 0 ]]; then
  echo ""
  echo "NG: 不要ファイルまたは機密情報が検出されました。コミットを中断してください。"
  exit 1
fi

echo "OK: ステージング内容に不要ファイル・機密情報は検出されませんでした。"
exit 0
