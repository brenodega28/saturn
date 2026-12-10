#!/bin/bash
# Seeds this worktree's package checkouts from another checkout (default: the main checkout) with APFS clones,
# so SwiftPM and xcodebuild resolve dependencies offline in seconds.
#   scripts/warm-worktree.sh [<source-checkout>]
# The source needs resolved packages to seed: run `swift package --package-path Packages/SaturnCore resolve`
# (and the same for Packages/SaturnUI) once in it; Xcode's are found in its DerivedData.
# Compiled output is not cloned: SwiftPM .build and DerivedData record absolute paths, so a copy in another
# worktree rebuilds from scratch. Compiled Xcode work is shared through the compilation cache in the agent build:
#   xcodebuild -scheme Saturn build CODE_SIGNING_ALLOWED=NO -derivedDataPath .build/DerivedData \
#     COMPILATION_CACHE_ENABLE_CACHING=YES COMPILATION_CACHE_CAS_PATH="$HOME/Library/Developer/Xcode/DerivedData/CompilationCache.noindex"
set -euo pipefail

ROOT="$(cd "$(git rev-parse --show-toplevel)" && pwd -P)"
SOURCE="${1:-$(git worktree list --porcelain | awk '/^worktree /{print substr($0, 10); exit}')}"
SOURCE="$(cd "$SOURCE" && pwd -P)"

if [ "$ROOT" = "$SOURCE" ]; then echo "warm-worktree: this is the source checkout, nothing to do"; exit 0; fi

seed() {
  local from=$1 to=$2 name=$3; shift 3
  [ -d "$from/checkouts" ] || return 0
  [ -d "$to/checkouts" ] && { echo "warm-worktree: $name already seeded"; return 0; }
  rm -rf "$to.partial"
  mkdir -p "$to.partial" "$(dirname "$to")"
  local item
  for item in "$@"; do
    if [ -e "$from/$item" ]; then /bin/cp -c -R -p "$from/$item" "$to.partial/"; fi
  done
  mkdir -p "$to"
  for item in "$to.partial"/*; do mv "$item" "$to/"; done
  rmdir "$to.partial"
  echo "warm-worktree: seeded $name from $from"
}

xcode_packages() {
  if [ -d "$SOURCE/.build/DerivedData/SourcePackages" ]; then echo "$SOURCE/.build/DerivedData/SourcePackages"; return; fi
  local dir
  for dir in "$HOME"/Library/Developer/Xcode/DerivedData/Saturn-*; do
    if [ "$(/usr/bin/plutil -extract WorkspacePath raw "$dir/info.plist" 2>/dev/null)" = "$SOURCE/Saturn.xcodeproj" ]; then
      echo "$dir/SourcePackages"; return
    fi
  done
  return 0
}

for package in SaturnCore SaturnUI; do
  seed "$SOURCE/Packages/$package/.build" "$ROOT/Packages/$package/.build" "$package packages" \
    checkouts repositories artifacts workspace-state.json
done

XCODE_PACKAGES="$(xcode_packages)"
if [ -n "$XCODE_PACKAGES" ]; then
  seed "$XCODE_PACKAGES" "$ROOT/.build/DerivedData/SourcePackages" "Xcode packages" \
    checkouts repositories artifacts workspace-state.json
fi
