#!/bin/bash
# Build LuxKey.app (universal arm64+x86_64), LuxKey.pkg và LuxKey.dmg. Chạy trên macOS có Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")/.."
VER=${VERSION:-1.0.0}
OUT=dist; APP=$OUT/LuxKey.app
rm -rf "$OUT"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build

# 1) Biên dịch
clang++ -std=c++17 -O2 -fobjc-arc -funsigned-char -w -mmacosx-version-min=11.0 \
  -arch arm64 -arch x86_64 -Iukengine -Icore \
  ukengine/*.cpp core/LuxCore.cpp mac/main.mm \
  -framework Cocoa -framework ApplicationServices -o "$APP/Contents/MacOS/LuxKey"
sed "s/<string>1.0.0<\/string>/<string>$VER<\/string>/" mac/Info.plist > "$APP/Contents/Info.plist"

# 2) Biểu tượng
ICONSET=build/AppIcon.iconset; rm -rf $ICONSET; mkdir -p $ICONSET
for s in 16 32 128 256 512; do
  sips -z $s $s mac/Resources/AppIcon.png --out $ICONSET/icon_${s}x${s}.png >/dev/null
  sips -z $((s*2)) $((s*2)) mac/Resources/AppIcon.png --out $ICONSET/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns $ICONSET -o "$APP/Contents/Resources/AppIcon.icns"
cp LICENSE "$APP/Contents/Resources/LICENSE.txt"

# 3) Ký. Có SIGN_ID (Developer ID Application) thì ký chính thống + hardened runtime; không thì ký tạm (ad-hoc).
if [ -n "${SIGN_ID:-}" ]; then
  codesign --force --deep --options runtime --timestamp --sign "$SIGN_ID" "$APP"
else
  codesign --force --deep --sign - "$APP"
fi
codesign --verify --deep --strict "$APP"

# 4) Bộ cài .pkg (cài vào /Applications)
PKG_ARGS=()
[ -n "${INSTALLER_ID:-}" ] && PKG_ARGS=(--sign "$INSTALLER_ID" --timestamp)
pkgbuild --component "$APP" --install-location /Applications --identifier com.luxkey.app --version "$VER" \
  ${PKG_ARGS[@]+"${PKG_ARGS[@]}"} "$OUT/LuxKey-$VER.pkg"

# 5) Ảnh đĩa .dmg (kéo thả)
STAGE=build/dmg; rm -rf $STAGE; mkdir -p $STAGE; cp -R "$APP" $STAGE/; ln -s /Applications $STAGE/Applications
hdiutil create -volname "LuxKey $VER" -srcfolder $STAGE -ov -format UDZO "$OUT/LuxKey-$VER.dmg" >/dev/null
[ -n "${SIGN_ID:-}" ] && codesign --force --sign "$SIGN_ID" --timestamp "$OUT/LuxKey-$VER.dmg"

# 6) Công chứng (notarize) với Apple + đóng dấu (staple), nếu có đủ thông tin
if [ -n "${SIGN_ID:-}" ] && [ -n "${APPLE_ID:-}" ] && [ -n "${APPLE_TEAM_ID:-}" ] && [ -n "${APPLE_APP_PASSWORD:-}" ]; then
  for f in "$OUT/LuxKey-$VER.pkg" "$OUT/LuxKey-$VER.dmg"; do
    xcrun notarytool submit "$f" --apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_APP_PASSWORD" --wait
    xcrun stapler staple "$f"
  done
fi
echo "Xong:"; ls -lh $OUT
