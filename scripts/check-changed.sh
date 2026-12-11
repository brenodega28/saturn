#!/usr/bin/env bash
set -euo pipefail

base="main"
if git rev-parse --verify --quiet "$base" >/dev/null 2>&1; then
    changed=$(git diff --name-only "${base}...HEAD" 2>/dev/null || true)
else
    changed=""
fi
uncommitted=$(git status --porcelain | awk '{print $NF}' || true)
files=$(printf "%s\n%s\n" "$changed" "$uncommitted" | sed '/^$/d' | sort -u)

if [ -z "$files" ]; then
    echo "No changed files detected; skipping targeted build checks."
    exit 0
fi

ran=0

if printf "%s\n" "$files" | grep -q '^Packages/SaturnCore/'; then
    echo "==> Building SaturnCore"
    swift build --package-path Packages/SaturnCore
    ran=1
fi

if printf "%s\n" "$files" | grep -q '^Packages/SaturnUI/'; then
    echo "==> Testing SaturnUI"
    swift test --package-path Packages/SaturnUI
    ran=1
fi

if printf "%s\n" "$files" | grep -q '^web/'; then
    echo "==> Checking web (build + test)"
    (cd web && npm run build && npm test)
    ran=1
fi

if [ "$ran" -eq 0 ]; then
    echo "Changed files outside SaturnCore/SaturnUI/web; no fast deterministic check needed."
fi
