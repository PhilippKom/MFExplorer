#!/bin/bash
# Network test: simulates a device and a file server, both only on this Mac, and runs the app against them.
# Usage: Tools/test/network_test.sh <log file>
set -u
LOG="${1:?Protokolldatei fehlt}"
HERE="$(cd "$(dirname "$0")/../.." && pwd)"
ROOT="$HOME/ExplorerTest/_nettest"
PORT=48080
mkdir -p "$ROOT/server/Unterordner"
echo "vom Server" > "$ROOT/server/vomServer.txt"
echo "lokal" > "$ROOT/lokal.txt"
[ -f "$ROOT/server/lokal.txt" ] && mv "$ROOT/server/lokal.txt" "$HOME/.Trash/lokal-$(date +%s).txt" 2>/dev/null
dns-sd -lo -R "MFTest NAS" _smb._tcp local 44445 >/dev/null 2>&1 & DEVICE=$!
python3 "$HERE/Tools/test/webdav_server.py" "$ROOT/server" $PORT & SERVER=$!
trap 'kill $DEVICE $SERVER 2>/dev/null' EXIT
rm -f "$LOG"
open -n "$HERE/build/Debug/MFExplorer.app" --args -startPath "$ROOT" -networkTest "$LOG" -networkTestServer "http://127.0.0.1:$PORT/"
for _ in $(seq 1 200); do [ -f "$LOG" ] && break; sleep 0.5; done
cat "$LOG"
