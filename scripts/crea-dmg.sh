#!/usr/bin/env bash
# crea-dmg.sh — mette «dist/Riordino Backup.app» in un DMG da scaricare, con il collegamento alla cartella
# Applicazioni, lo sfondo «trascina nella cartella Applicazioni» (disegnato da scripts/disegna.swift), la guida per
# la prima apertura e LEGGIMI.txt. Scrive anche dist/versione.json (come GPU Monitor: file, versione, byte, sha256).
# Solo sul Mac, dopo scripts/crea-app.sh. Uso:  bash scripts/crea-dmg.sh
#
# La disposizione delle icone nella finestra del DMG la fa il Finder (AppleScript). Se il Finder non risponde (sui
# Mac senza schermo delle prove automatiche può capitare) il DMG funziona lo stesso: si vedono le stesse icone,
# senza sfondo né posizioni. Lo script lo dice e va avanti.
set -euo pipefail

RADICE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="$RADICE/dist"
APP="$DIST/Riordino Backup.app"
NOME_DMG="Riordino-Backup-macOS.dmg"
DMG="$DIST/$NOME_DMG"
SCRATCH="$DIST/scratch.dmg"
STAGE="$DIST/dmg-stage"
VOLUME="Riordino Backup"
VERSIONE="$(tr -d '[:space:]' < "$RADICE/VERSIONE")"

if [[ ! -d "$APP" ]]; then
  echo "Manca il programma: lancia prima scripts/crea-app.sh" >&2
  exit 1
fi
if [[ ! -f "$DIST/disegni/sfondo-dmg.png" ]]; then
  swift "$RADICE/scripts/disegna.swift" "$DIST/disegni"
fi
codesign --verify --deep --strict "$APP"

# 1. cosa c'è nel disco
rm -rf "$STAGE" "$DMG" "$SCRATCH"
mkdir -p "$STAGE/.background"
ditto "$APP" "$STAGE/Riordino Backup.app"
ln -s /Applications "$STAGE/Applicazioni"
cp "$RADICE/scripts/dmg/Come aprirlo la prima volta.html" "$STAGE/"
cp "$RADICE/scripts/dmg/LEGGIMI.txt" "$STAGE/"
cp "$DIST/disegni/sfondo-dmg.png" "$STAGE/.background/sfondo.png"

# 2. un disco scrivibile, per sistemare la finestra
if mount | grep -q "/Volumes/$VOLUME "; then hdiutil detach "/Volumes/$VOLUME" -force || true; fi
MEGA=$(( $(du -sm "$STAGE" | cut -f1) + 20 ))   # spazio in più per le impostazioni della finestra (.DS_Store)
hdiutil create -volname "$VOLUME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -size "${MEGA}m" -ov "$SCRATCH"
DISPOSITIVO="$(hdiutil attach -readwrite -noverify -noautoopen "$SCRATCH" | awk '/Apple_HFS/ {print $1; exit}')"
echo "Disco montato: $DISPOSITIVO"

# 3. la finestra: icone grandi, sfondo, posizioni (il Finder; se non risponde si va avanti)
DISPOSTO=no
if command -v osascript > /dev/null; then
  cat > "$DIST/disponi.applescript" <<APPLESCRIPT
tell application "Finder"
  tell disk "$VOLUME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 840, 582}
    set opzioni to the icon view options of container window
    set arrangement of opzioni to not arranged
    set icon size of opzioni to 80
    set text size of opzioni to 13
    set background picture of opzioni to file ".background:sfondo.png"
    set position of item "Riordino Backup.app" of container window to {160, 165}
    set position of item "Applicazioni" of container window to {480, 165}
    set position of item "Come aprirlo la prima volta.html" of container window to {240, 360}
    set position of item "LEGGIMI.txt" of container window to {400, 360}
    close
    open
    update without registering applications
    delay 2
    close
  end tell
end tell
APPLESCRIPT
  # al più due minuti: sui Mac delle prove il Finder a volte non risponde
  osascript "$DIST/disponi.applescript" &
  PID=$!
  for _ in $(seq 1 120); do
    if ! kill -0 "$PID" 2> /dev/null; then break; fi
    sleep 1
  done
  if kill -0 "$PID" 2> /dev/null; then
    kill "$PID" 2> /dev/null || true
    echo "Il Finder non ha risposto: DMG senza sfondo né posizioni (funziona lo stesso)."
  elif wait "$PID"; then
    DISPOSTO=si
    echo "Finestra del DMG sistemata dal Finder."
  else
    echo "Il Finder non ha sistemato la finestra: DMG senza sfondo né posizioni (funziona lo stesso)."
  fi
fi
sync
hdiutil detach "$DISPOSITIVO" || hdiutil detach "$DISPOSITIVO" -force

# 4. il DMG finale, compresso e in sola lettura
hdiutil convert "$SCRATCH" -format UDZO -imagekey zlib-level=9 -o "$DMG"
rm -f "$SCRATCH"
hdiutil verify "$DMG"

# 5. versione.json, come GPU Monitor (il sito lo legge per mostrare versione, peso e impronta)
python3 - "$DMG" "$VERSIONE" "$DISPOSTO" > "$DIST/versione.json" <<'PY'
import hashlib, json, os, sys, datetime
percorso, versione, disposto = sys.argv[1], sys.argv[2], sys.argv[3]
dati = open(percorso, 'rb').read()
info = {
    'compilata': datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),
    'commit': os.environ.get('GITHUB_SHA', '')[:7],
    'mac': {
        'file': os.path.basename(percorso),
        'versione': versione,
        'byte': len(dati),
        'sha256': hashlib.sha256(dati).hexdigest(),
        'macos_minimo': '13.0',
        'architetture': ['arm64', 'x86_64'],
        'finestra_disposta': disposto == 'si',
    },
}
print(json.dumps(info, indent=2, ensure_ascii=False))
PY
cat "$DIST/versione.json"
echo "Pronto: $DMG"
