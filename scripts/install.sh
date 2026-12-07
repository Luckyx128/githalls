#!/usr/bin/env bash
# Builds GitHalls in Release, installs it to /Applications and puts the
# `githalls` command in ~/.local/bin.
#
# Usage: scripts/install.sh [--no-open]
set -euo pipefail

open_after=1
for arg in "$@"; do
    case "$arg" in
        --no-open) open_after=0 ;;
        -h|--help) echo "Usage: $0 [--no-open]"; exit 0 ;;
        *) echo "Unknown option: $arg" >&2; exit 2 ;;
    esac
done

# Work from the repo root no matter where the script is invoked from.
cd "$(dirname "${BASH_SOURCE[0]}")/.."

dest="/Applications/GitHalls.app"
built="build/Build/Products/Release/GitHalls.app"

# A new build number each install: macOS reads a widget extension's list of
# widgets again only when its version changes, so a widget added since the
# last install would otherwise never show up in Edit Widgets.
build_number="$(git rev-list --count HEAD 2>/dev/null || echo 1).$(date +%s)"

echo "Building GitHalls (Release, build $build_number)..."
xcodebuild -scheme GitHalls -configuration Release -destination 'platform=macOS' \
    -derivedDataPath build -quiet build CURRENT_PROJECT_VERSION="$build_number"

[[ -d "$built" ]] || { echo "Build output not found: $built" >&2; exit 1; }

if pgrep -x GitHalls >/dev/null; then
    echo "Quitting running GitHalls..."
    osascript -e 'quit app "GitHalls"' >/dev/null 2>&1 || true
    for _ in $(seq 1 50); do
        pgrep -x GitHalls >/dev/null || break
        sleep 0.2
    done
    if pgrep -x GitHalls >/dev/null; then
        echo "GitHalls did not quit; close it and run again." >&2
        exit 1
    fi
fi

echo "Installing to $dest..."
rm -rf "$dest"
cp -R "$built" "$dest"

# A script, not a symlink: the app finds its bundle from the path it runs at.
cli="$HOME/.local/bin/githalls"
mkdir -p "$(dirname "$cli")"
printf '#!/bin/sh\n[ "$1" = clockify ] || { echo "Usage: githalls clockify <command>" >&2; exit 2; }\nexec "%s/Contents/MacOS/GitHalls" "$@"\n' "$dest" > "$cli"
chmod +x "$cli"

if [[ "$open_after" -eq 1 ]]; then
    open "$dest"
fi
echo "Done."
