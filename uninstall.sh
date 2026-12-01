#!/bin/bash
# Полное удаление «Музыка Yandex для Mac» вместе с настройками и входом в аккаунт.
pkill -x YandexMusicMac 2>/dev/null || true
rm -rf "/Applications/Музыка Yandex.app" "$HOME/Applications/Музыка Yandex.app"
defaults delete kg.produmano.yandexmusicmac 2>/dev/null || true
rm -rf "$HOME/Library/WebKit/kg.produmano.yandexmusicmac" \
       "$HOME/Library/Caches/kg.produmano.yandexmusicmac" \
       "$HOME/Library/HTTPStorages/kg.produmano.yandexmusicmac"
echo "Удалено."
