#!/bin/bash
# Cài đặt / gỡ LuxKey trên macOS bằng một lệnh.
#   Cài:  curl -fsSL https://raw.githubusercontent.com/truongnpx/Unikey-MacOS/main/install.sh | bash
#   Gỡ:   curl -fsSL https://raw.githubusercontent.com/truongnpx/Unikey-MacOS/main/install.sh | bash -s -- --uninstall
set -euo pipefail
REPO="truongnpx/Unikey-MacOS"
APP="/Applications/LuxKey.app"

[ "$(uname -s)" = "Darwin" ] || { echo "Script này chỉ dùng cho macOS."; exit 1; }

if [ "${1:-}" = "--uninstall" ]; then
  pkill -x LuxKey 2>/dev/null || true
  rm -rf "$APP" "$HOME/Library/LaunchAgents/com.luxkey.app.plist"
  tccutil reset All com.luxkey.app >/dev/null 2>&1 || true
  echo "Đã gỡ LuxKey."; exit 0
fi

echo "→ Tìm bản mới nhất…"
URL=$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" \
  | grep -o '"browser_download_url": *"[^"]*\.dmg"' | head -1 | sed 's/.*"\(https[^"]*\)"/\1/')
[ -n "$URL" ] || { echo "Không tìm thấy file .dmg trong bản phát hành mới nhất."; exit 1; }

TMP=$(mktemp -d); MNT="$TMP/mnt"
cleanup() { hdiutil detach "$MNT" -quiet 2>/dev/null || true; rm -rf "$TMP"; }
trap cleanup EXIT

echo "→ Đang tải $(basename "$URL")…"
curl -fSL --progress-bar "$URL" -o "$TMP/LuxKey.dmg"     # curl không gắn dấu cách ly nên không bị Gatekeeper chặn
mkdir -p "$MNT"
hdiutil attach "$TMP/LuxKey.dmg" -mountpoint "$MNT" -nobrowse -quiet

pkill -x LuxKey 2>/dev/null || true; sleep 1
echo "→ Cài vào /Applications…"
if [ -w /Applications ]; then rm -rf "$APP"; cp -R "$MNT/LuxKey.app" /Applications/
else sudo rm -rf "$APP"; sudo cp -R "$MNT/LuxKey.app" /Applications/; fi
xattr -cr "$APP" 2>/dev/null || sudo xattr -cr "$APP"

echo "✓ Đã cài xong. Đang mở LuxKey…"
open "$APP"
echo "Lần đầu hãy cấp quyền Trợ năng và Giám sát đầu vào theo cửa sổ hướng dẫn của app."
