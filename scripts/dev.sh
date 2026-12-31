#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

xcodebuild_debug() {
  xcodebuild -project Saturn.xcodeproj -scheme Saturn -configuration Debug "$@"
}

xcodegen generate --quiet

products="$(xcodebuild_debug "$@" -showBuildSettings 2>/dev/null | awk -F ' = ' '$1 ~ /^ *BUILT_PRODUCTS_DIR$/ { print $2 }')"
app="$products/Saturn.app"

if pgrep -f "^$app/Contents/MacOS/Saturn" >/dev/null; then
  echo "dev: Saturn is open. Quit it, then run this again." >&2
  exit 1
fi

xcodebuild_debug "$@" -quiet build
open "$app"
echo "dev: opened $app"
