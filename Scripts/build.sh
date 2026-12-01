#!/bin/bash
# MoleDesk 发布构建：SwiftPM release → .app bundle → ad-hoc 签名 → 校验
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/dist/MoleDesk.app"
ICONSET="$ROOT/.build/AppIcon.iconset"

cd "$ROOT"
echo "▸ 校验语言包"
python3 Scripts/check_locales.py

echo "▸ 编译 release (arm64)"
swift build --disable-sandbox -c release

echo "▸ 生成图标"
mkdir -p "$ICONSET"
swift Scripts/make_icon.swift "$ICONSET"
BASE="$ICONSET/icon_512x512@2x.png"
for spec in \
  "16:icon_16x16.png" "32:icon_16x16@2x.png" \
  "32:icon_32x32.png" "64:icon_32x32@2x.png" \
  "128:icon_128x128.png" "256:icon_128x128@2x.png" \
  "256:icon_256x256.png" "512:icon_256x256@2x.png" \
  "512:icon_512x512.png"; do
  dim="${spec%%:*}"; name="${spec#*:}"
  sips -z "$dim" "$dim" "$BASE" --out "$ICONSET/$name" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$ROOT/Resources/AppIcon.icns"

echo "▸ 组装 .app bundle"
case "$APP" in *"/MoleDesk/dist/MoleDesk.app") ;; *) echo "拒绝清理非预期路径: $APP"; exit 1;; esac
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Locales"
cp .build/release/MoleDesk "$APP/Contents/MacOS/MoleDesk"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# 语言包随 App 分发：新增语言只需往 Resources/Locales 丢一个 JSON，无需改代码
cp Resources/Locales/*.json "$APP/Contents/Resources/Locales/"
echo "  已打包语言包: $(ls "$APP/Contents/Resources/Locales" | tr '\n' ' ')"

echo "▸ ad-hoc 签名"
codesign --force --sign - --identifier com.frank.moledesk "$APP/Contents/MacOS/MoleDesk"
codesign --force --sign - --identifier com.frank.moledesk "$APP"

echo "▸ 校验"
codesign -vv "$APP" 2>&1 | head -6
/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist" >/dev/null
BIN_SIZE=$(stat -f%z "$APP/Contents/MacOS/MoleDesk")
echo "✓ 构建完成：$APP"
echo "  主二进制 $(( BIN_SIZE / 1024 )) KB"
echo "  依赖: $(otool -L "$APP/Contents/MacOS/MoleDesk" | grep -c '/usr/lib\|/System/Library') 个系统库（无 WebView / Electron / Chromium）"
