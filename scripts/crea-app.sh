#!/usr/bin/env bash
# crea-app.sh — compila il programma per il Mac e lo impacchetta in «dist/Riordino Backup.app».
# Solo sul Mac (serve Xcode o i Command Line Tools). Uso:  bash scripts/crea-app.sh
#
#  - compila in release per i Mac con chip Apple (arm64) e per quelli Intel (x86_64) e li unisce (lipo): un
#    programma solo per tutti e due;
#  - scrive Info.plist (nome, versione dal file VERSIONE, macOS 13 o più recente);
#  - disegna l'icona (scripts/disegna.swift, niente da scaricare) e la converte in .icns;
#  - firma «ad hoc» (codesign -s -): NON è una firma Apple Developer ID e non è autenticata da Apple, quindi al primo
#    avvio il Mac chiede una conferma (vedi scripts/dmg/Come aprirlo la prima volta.html).
set -euo pipefail

RADICE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="$RADICE/dist"
APP="$DIST/Riordino Backup.app"
ESEGUIBILE="RiordinoBackup"
VERSIONE="$(tr -d '[:space:]' < "$RADICE/VERSIONE")"
NUMERO="${GITHUB_RUN_NUMBER:-1}"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Questo script gira solo sul Mac." >&2
  exit 1
fi

# 1. compila per le due architetture e unisci
BINARI=()
for ARCH in arm64 x86_64; do
  swift build --package-path "$RADICE" -c release --product RiordinoBackupApp --arch "$ARCH"
  CARTELLA="$(swift build --package-path "$RADICE" -c release --product RiordinoBackupApp --arch "$ARCH" --show-bin-path)"
  if [[ ! -x "$CARTELLA/RiordinoBackupApp" ]]; then
    echo "Programma non trovato dopo la compilazione: $CARTELLA/RiordinoBackupApp" >&2
    exit 1
  fi
  BINARI+=("$CARTELLA/RiordinoBackupApp")
done

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "${BINARI[@]}" -output "$APP/Contents/MacOS/$ESEGUIBILE"
echo "Architetture: $(lipo -archs "$APP/Contents/MacOS/$ESEGUIBILE")"

# 2. icona
DISEGNI="$DIST/disegni"
rm -rf "$DISEGNI"
swift "$RADICE/scripts/disegna.swift" "$DISEGNI"
ICONSET="$DISEGNI/Icona.iconset"
mkdir -p "$ICONSET"
for MISURA in 16 32 128 256 512; do
  sips -z "$MISURA" "$MISURA" "$DISEGNI/icona-1024.png" --out "$ICONSET/icon_${MISURA}x${MISURA}.png" > /dev/null
  DOPPIA=$((MISURA * 2))
  sips -z "$DOPPIA" "$DOPPIA" "$DISEGNI/icona-1024.png" --out "$ICONSET/icon_${MISURA}x${MISURA}@2x.png" > /dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Icona.icns"

# 3. Info.plist
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>it</string>
  <key>CFBundleLocalizations</key><array><string>it</string></array>
  <key>CFBundleExecutable</key><string>$ESEGUIBILE</string>
  <key>CFBundleIdentifier</key><string>it.tornil.RiordinoBackup</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>Riordino Backup</string>
  <key>CFBundleDisplayName</key><string>Riordino Backup</string>
  <key>CFBundleIconFile</key><string>Icona</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSIONE</string>
  <key>CFBundleVersion</key><string>$NUMERO</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSSupportsAutomaticTermination</key><false/>
  <key>NSSupportsSuddenTermination</key><false/>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist"

# 4. firma ad hoc (controlla l'integrità del pacchetto; non è una firma Apple)
xattr -cr "$APP" || true
codesign --force --deep --sign - --timestamp=none "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

echo "Pronto: $APP (versione $VERSIONE, numero $NUMERO)"
