#!/bin/zsh
# Builds the Chronicles client for the app (no service worker; Chronicles'
# `npm run build:app -w client`) and copies it into Smith's bundle folder,
# Smith/ChroniclesApp/.
#
# Xcode runs this before every build of Smith (a Run Script phase in project.yml), so
# Cmd+R always bundles the current Chronicles client. It rebuilds only when the client's
# sources are newer than the last build, so an unchanged client costs a second or two.
#
#   scripts/sync-chronicles-app.sh            build if the client changed, then copy
#   scripts/sync-chronicles-app.sh --build    always build, then copy
#   scripts/sync-chronicles-app.sh --no-build copy the last build only
#
# Chronicles is looked for beside Smith (../chronicles); set CHRONICLES_DIR to put it elsewhere.
set -uo pipefail

SMITH_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CHRONICLES_DIR="${CHRONICLES_DIR:-$SMITH_DIR/../chronicles}"
CLIENT_DIR="$CHRONICLES_DIR/client"
SOURCE="$CLIENT_DIR/dist-app"
DESTINATION="$SMITH_DIR/Smith/ChroniclesApp"
MODE="${1:-auto}"

# Xcode shows lines that start with "error:" and "warning:" in its issue list
fail() { echo "error: $*" >&2; exit 1; }
warn() { echo "warning: $*" >&2; }

[[ -d "$CLIENT_DIR" ]] || fail "Chronicles isn't at $CHRONICLES_DIR. Clone it beside Smith, or set CHRONICLES_DIR."

# Does the client need building? Yes when there's no build yet, or a source is newer than it
needs_build() {
  [[ "$MODE" == "--build" ]] && return 0
  [[ "$MODE" == "--no-build" ]] && return 1
  [[ -f "$SOURCE/index.html" ]] || return 0
  local newer
  newer=$(find "$CLIENT_DIR/src" "$CLIENT_DIR/public" "$CLIENT_DIR/index.html" "$CLIENT_DIR/vite.config.ts" \
    "$CLIENT_DIR/package.json" "$CHRONICLES_DIR/package-lock.json" "$CHRONICLES_DIR/shared" \
    -newer "$SOURCE/index.html" -type f -print -quit 2>/dev/null)
  [[ -n "$newer" ]]
}

# Xcode's PATH has no Homebrew or nvm: find node, and put its folder first (npm runs on node)
find_node_folder() {
  local candidate
  for candidate in /opt/homebrew/bin /usr/local/bin $HOME/.nvm/versions/node/*/bin(N) $HOME/.volta/bin $HOME/.asdf/shims; do
    [[ -x "$candidate/node" && -x "$candidate/npm" ]] && { echo "$candidate"; return 0; }
  done
  candidate=$(command -v node 2>/dev/null) && [[ -n "$candidate" ]] && { dirname "$candidate"; return 0; }
  return 1
}

has_earlier_copy() { [[ -f "$SOURCE/index.html" ]]; }

if needs_build; then
  NODE_FOLDER=$(find_node_folder) || fail "Node.js wasn't found (looked in /opt/homebrew/bin, /usr/local/bin, ~/.nvm, ~/.volta and PATH). Install it, e.g. 'brew install node'."
  export PATH="$NODE_FOLDER:$PATH"
  if [[ ! -d "$CHRONICLES_DIR/node_modules" ]]; then
    echo "Installing Chronicles' packages (first build)…"
    (cd "$CHRONICLES_DIR" && npm install --no-audit --no-fund) || fail "npm install failed in $CHRONICLES_DIR."
  fi
  echo "Building the Chronicles app client…"
  if ! (cd "$CHRONICLES_DIR" && npm run build:app -w client); then
    if has_earlier_copy; then
      warn "The Chronicles client didn't build; Smith uses the last build ($SOURCE)."
    else
      fail "The Chronicles client didn't build, and there is no earlier build to use. See the output above."
    fi
  fi
fi

if [[ ! -f "$SOURCE/index.html" ]]; then
  fail "No Chronicles app build at $SOURCE (expected index.html). Run 'npm run build:app -w client' in Chronicles."
fi

# A service worker can't run on smith:// and must never be shipped in the app
if [[ -f "$SOURCE/sw.js" ]] || grep -q "serviceWorker.register" "$SOURCE"/assets/*.js 2>/dev/null; then
  warn "The Chronicles app build still contains a service worker (sw.js or serviceWorker.register)."
fi

mkdir -p "$DESTINATION"
CHANGES=$(rsync -a --delete --itemize-changes --exclude ".DS_Store" --exclude ".gitkeep" "$SOURCE/" "$DESTINATION/")
if [[ -n "$CHANGES" ]]; then
  # A folder reference is copied again only when the folder itself looks changed
  touch "$DESTINATION"
  echo "Copied the Chronicles client into Smith/ChroniclesApp/ ($(find "$DESTINATION" -type f ! -name .gitkeep | wc -l | tr -d ' ') files)."
else
  echo "Smith/ChroniclesApp/ already has the current Chronicles client."
fi
