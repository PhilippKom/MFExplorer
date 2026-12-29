#!/bin/bash
# Makes the README pictures (light look, dummy files from ~/ExplorerTest, example NAS and iPhone; real devices are never shown).
# Usage: Tools/screenshots.sh   (after a debug build; don't click while it runs)
# Before a release, build with MARKETING_VERSION=<new version> so the title shows it.
set -eu
cd "$(dirname "$0")/.."
OUT="$PWD/docs/screenshots"
TMP="$(mktemp -d)"
DEMO="$HOME/ExplorerTest/Demo"
dns-sd -lo -R "NAS-Wohnzimmer" _smb._tcp local 44445 >/dev/null 2>&1 & DEVICE=$!
disown
# The test app forgets its own column order, so the pictures always look the same.
defaults delete io.github.philippkom.mfexplorer.debug "NSTableView Columns v3 FileListColumns" 2>/dev/null || true
trap 'kill $DEVICE 2>/dev/null; pkill -f build/Debug/MFExplorer.app || true' EXIT
shot() {   # <name> <start folder> [more arguments]
  local name="$1" folder="$2"; shift 2
  for _ in 1 2 3 4 5; do
    open -n build/Debug/MFExplorer.app --args -startPath "$folder" -snapshotPath "$TMP/$name.png" -snapshotWindowFrame YES \
      -debugWindowSize 1500x780 -debugScale 2 -debugNeedsActive YES -NSRequiresAquaSystemAppearance YES -debugDevice NAS-Wohnzimmer -debugSnapDelay 1.5 \
      -sortKey name -sortAscending YES -searchContent NO -showAllExtensions YES \
      -visibleColumns "(modified, added, type, size)" -debugFakeDevice "$DEMO/Urlaub Italien 2026" \
      -favorites "(\"$HOME/Desktop\",\"$HOME/Downloads\")" "$@"
    for _ in $(seq 1 16); do [ -f "$TMP/$name.png" ] && break; sleep 0.5; done
    sleep 0.3; pkill -f build/Debug/MFExplorer.app || true; sleep 0.5
    [ -f "$TMP/$name.png" ] && { cp "$TMP/$name.png" "$OUT/$name.png"; echo "→ $name.png"; return; }
  done
  echo "FEHLT: $name"; exit 1
}
shot details "$DEMO" -AppleLanguages "(de)" -debugSelect Projektplan.txt -debugPreview on -defaultViewMode details
shot geraet "$DEMO" -AppleLanguages "(de)" -debugDevicePath /DCIM/202612_a -debugPreview off -defaultViewMode large
shot papierkorb "$HOME/ExplorerTest/Papierkorb" -AppleLanguages "(de)" -debugTrashRoot "$HOME/ExplorerTest/Papierkorb" -debugPreview off -defaultViewMode details
shot english "$DEMO" -AppleLanguages "(en)" -debugSelect Rechnungen -debugPreview on -defaultViewMode details
