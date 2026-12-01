#!/bin/bash
# Сборка и установка «Музыка Yandex для Mac».
# Нужны только Command Line Tools: xcode-select --install
set -e
cd "$(dirname "$0")"

APP_NAME="Музыка Yandex"
BIN="YandexMusicMac"
BUILD="build"
APP="$BUILD/$APP_NAME.app"

if ! command -v swiftc >/dev/null 2>&1; then
  echo "Нет компилятора Swift. Установите инструменты командой: xcode-select --install"
  exit 1
fi

echo "1/4 Компиляция…"
rm -rf "$BUILD"; mkdir -p "$BUILD"
FLAGS=(-O -parse-as-library -swift-version 5
       -framework AppKit -framework SwiftUI -framework WebKit
       -framework MediaPlayer -framework Carbon -framework ServiceManagement)
swiftc "${FLAGS[@]}" -target arm64-apple-macos13.0  main.swift -o "$BUILD/$BIN-arm64"
if swiftc "${FLAGS[@]}" -target x86_64-apple-macos13.0 main.swift -o "$BUILD/$BIN-x86_64" 2>/dev/null; then
  lipo -create "$BUILD/$BIN-arm64" "$BUILD/$BIN-x86_64" -output "$BUILD/$BIN"
else
  cp "$BUILD/$BIN-arm64" "$BUILD/$BIN"
fi

echo "2/4 Сборка приложения…"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD/$BIN" "$APP/Contents/MacOS/$BIN"
cp Info.plist "$APP/Contents/Info.plist"

ICONSET="$BUILD/AppIcon.iconset"; mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s*2)); sips -z $d $d icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

echo "3/4 Подпись…"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

echo "4/4 Установка…"
DEST="/Applications"
[ -w "$DEST" ] || { DEST="$HOME/Applications"; mkdir -p "$DEST"; }
pkill -x "$BIN" 2>/dev/null || true
rm -rf "$DEST/$APP_NAME.app"
cp -R "$APP" "$DEST/"
xattr -dr com.apple.quarantine "$DEST/$APP_NAME.app" 2>/dev/null || true
open "$DEST/$APP_NAME.app"

echo ""
echo "Готово: $DEST/$APP_NAME.app"
echo "Значок ♪ появился в строке меню. В открывшемся окне войдите в Яндекс один раз."
echo "Реклама: Агентство Добрых Дел - https://dobroe.agency/"
