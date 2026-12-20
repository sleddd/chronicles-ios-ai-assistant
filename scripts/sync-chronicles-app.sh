#!/bin/zsh
# Builds the Chronicles client for the app (no service worker; see Chronicles'
# `npm run build:app -w client`) and copies it into Smith's bundle folder,
# Shell/ChroniclesApp/. Run it before building SmithShell after a Chronicles change.
#
#   scripts/sync-chronicles-app.sh            build, then copy
#   scripts/sync-chronicles-app.sh --no-build copy the last build only
set -euo pipefail

SMITH_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CHRONICLES_DIR="${CHRONICLES_DIR:-$SMITH_DIR/../chronicles}"
SOURCE="$CHRONICLES_DIR/client/dist-app"
DESTINATION="$SMITH_DIR/Shell/ChroniclesApp"

if [[ ! -d "$CHRONICLES_DIR/client" ]]; then
  echo "Chronicles isn't at $CHRONICLES_DIR (set CHRONICLES_DIR)" >&2
  exit 1
fi

if [[ "${1:-}" != "--no-build" ]]; then
  echo "Building the Chronicles app client…"
  (cd "$CHRONICLES_DIR" && npm run build:app -w client)
fi

if [[ ! -f "$SOURCE/index.html" ]]; then
  echo "No app build at $SOURCE (expected index.html). Is 'build:app' in client/package.json?" >&2
  exit 1
fi

# A service worker can't run on smith:// and must never be shipped in the app
if [[ -f "$SOURCE/sw.js" ]] || grep -q "serviceWorker.register" "$SOURCE"/assets/*.js 2>/dev/null; then
  echo "Warning: the app build still contains a service worker (sw.js or serviceWorker.register)." >&2
fi

mkdir -p "$DESTINATION"
rsync -a --delete --exclude ".DS_Store" "$SOURCE/" "$DESTINATION/"
echo "Copied $(find "$DESTINATION" -type f | wc -l | tr -d ' ') files into Shell/ChroniclesApp/."
