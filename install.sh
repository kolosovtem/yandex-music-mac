#!/bin/bash
# Установка одной командой:
# curl -fsSL https://raw.githubusercontent.com/kolosovtem/yandex-music-mac/main/install.sh | bash
set -e
REPO="kolosovtem/yandex-music-mac"
TMP="$(mktemp -d)"
echo "Скачиваю ${REPO}..."
curl -fsSL "https://codeload.github.com/${REPO}/zip/refs/heads/main" -o "$TMP/src.zip"
unzip -q "$TMP/src.zip" -d "$TMP"
bash "$TMP"/yandex-music-mac-main/build.sh
rm -rf "$TMP"
