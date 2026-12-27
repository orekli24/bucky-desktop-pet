#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

echo "🐾 Bucky — Mac masaüstü kedin"
echo ""
if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Bu kurulum yalnızca macOS içindir."
  exit 1
fi
MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
if [[ "$MAJOR" -lt 13 ]]; then
  echo "macOS Ventura (13) veya daha yenisi gerekiyor."
  exit 1
fi
if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Apple Swift araçları gerekli. Terminal'de xcode-select --install komutunu çalıştır;"
  echo "kurulum bitince bu dosyayı tekrar çalıştır."
  exit 1
fi

if pgrep -x Bucky >/dev/null 2>&1; then
  echo "Önce menü çubuğundan Bucky'yi kapat, sonra kurulumu yeniden çalıştır."
  exit 1
fi
BASE="$HOME/Applications"
DEST="$BASE/Bucky.app"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
APP="$TMP/Bucky.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$BASE"
cp Info.plist "$APP/Contents/Info.plist"
cp Assets/*.png Assets/meow.wav "$APP/Contents/Resources/"
echo "Bucky Mac'ine uygun olarak derleniyor..."
xcrun swiftc -swift-version 5 -O -target "$(uname -m)-apple-macosx13.0" \
  -framework AppKit -framework CoreGraphics -framework ServiceManagement \
  Bucky.swift -o "$APP/Contents/MacOS/Bucky"
# Icon generation is optional; Bucky still runs if iconutil is unavailable.
if command -v sips >/dev/null && command -v iconutil >/dev/null; then
  mkdir -p "$TMP/Bucky.iconset"
  for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Assets/icon.png --out "$TMP/Bucky.iconset/icon_${size}x${size}.png" >/dev/null
    double=$((size*2))
    sips -z "$double" "$double" Assets/icon.png --out "$TMP/Bucky.iconset/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns "$TMP/Bucky.iconset" -o "$APP/Contents/Resources/Bucky.icns" || true
fi
codesign --force --sign - "$APP" >/dev/null
codesign --verify "$APP"
if [[ -e "$DEST" ]]; then
  BACKUP="$BASE/Bucky-backup-$(date +%Y%m%d-%H%M%S).app"
  mv "$DEST" "$BACKUP"
  echo "Eski sürüm yedeklendi: $BACKUP"
fi
ditto "$APP" "$DEST"
open "$DEST"
echo ""
echo "Bucky hazır! Üst menü çubuğunda küçük pati simgesini bul."
echo "Otomatik açılış için macOS onay isterse: Sistem Ayarları > Genel > Giriş Öğeleri."
echo "Uygulama: $DEST"
