#!/usr/bin/env bash
#
# 手元のソースからアプリをビルドし、/Applications のアプリと入れ替えて起動する。
#
#   git pull
#   npm run install:mac
#
# 古いアプリは消さずにゴミ箱 (~/.Trash) へ移す。
# アプリ名にバージョンは入らないので、ログイン時の自動起動は常にここで入れた最新版を開く。

set -euo pipefail

APP_NAME="Claude 使用量モニタ"
BUNDLE_ID="dev.jun.cc-usage-monitor"
DEST="/Applications/${APP_NAME}.app"

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
BUILT="${ROOT}/release/mac-arm64/${APP_NAME}.app"

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
fail() { printf '\033[31mエラー: %s\033[0m\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || fail "macOS 専用です"
[ "$(uname -m)" = "arm64" ] || fail "Apple Silicon (arm64) 専用です。ビルド設定が arm64 のみを対象にしています"
command -v npm >/dev/null || fail "npm が見つかりません。Node.js を入れてください"

step "依存パッケージを入れる (npm ci)"
npm ci

# npm 11 以降は依存のインストールスクリプトが既定で止められる。
# ビルドに要る esbuild (ネイティブバイナリ) と electron (本体の展開) だけを明示的に走らせる。
# 古い npm ではすでに実行済みで、もう一度走らせても何も変わらない。
step "esbuild / electron のセットアップ"
while IFS= read -r dir; do
  (cd "$dir" && node install.js >/dev/null) || fail "${dir} のセットアップに失敗しました"
done < <(find node_modules -type f -path '*/esbuild/install.js' -exec dirname {} \;)
(cd node_modules/electron && node install.js >/dev/null) || fail "electron のセットアップに失敗しました"

step "テスト"
npm test

# npm run dist:mac は先に npm run icon で build/icon.png を作り直す。
# 生成結果は Node の版で数バイト変わり、git pull の邪魔になるので、
# ここではコミット済みのアイコンをそのまま使う。
step "ビルド"
npm run build
npx electron-builder --mac --arm64
[ -d "$BUILT" ] || fail "ビルド成果物が見つかりません: ${BUILT}"

step "起動中のアプリを終了する"
if pgrep -f "${DEST}/Contents/MacOS/" >/dev/null; then
  osascript -e "quit app \"${APP_NAME}\"" || true
  for _ in $(seq 1 15); do
    pgrep -f "${DEST}/Contents/MacOS/" >/dev/null || break
    sleep 1
  done
  pgrep -f "${DEST}/Contents/MacOS/" >/dev/null && fail "アプリが終了しません。メニューバーから終了してから、もう一度実行してください"
fi

step "/Applications のアプリを入れ替える"
if [ -d "$DEST" ]; then
  OLD_VER="$(defaults read "${DEST}/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null || echo unknown)"
  TRASHED="${HOME}/.Trash/${APP_NAME}-${OLD_VER}-$(date +%Y%m%d%H%M%S).app"
  mv "$DEST" "$TRASHED"
  echo "旧版 (${OLD_VER}) をゴミ箱へ移しました"
fi
ditto "$BUILT" "$DEST"
NEW_VER="$(defaults read "${DEST}/Contents/Info.plist" CFBundleShortVersionString)"

step "起動する"
open "$DEST"

# /Applications 以外に同じアプリがあると、そちらが開かれて古い版が動くことがある。
OTHERS="$(mdfind "kMDItemCFBundleIdentifier == \"${BUNDLE_ID}\"" 2>/dev/null \
  | grep -v -e "^${DEST}" -e "^${ROOT}/release/" -e "^${HOME}/.Trash/" || true)"

printf '\n\033[32m完了: %s %s を %s に入れました\033[0m\n' "$APP_NAME" "$NEW_VER" "$DEST"
echo "ログイン時の自動起動は既定で ON です (アプリの設定から切り替えられます)"
if [ -n "$OTHERS" ]; then
  printf '\n\033[33m注意: /Applications 以外にも同じアプリがあります。古い版が開かれないよう削除してください:\033[0m\n%s\n' "$OTHERS"
fi
