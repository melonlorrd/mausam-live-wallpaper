#!/bin/sh
# Builds the release binary and prints its path on stdout (build output goes to stderr).
set -eu
cd "$(dirname "$0")/.."

swift build -c release >&2
printf '%s/mausam-live-wallpaper\n' "$(swift build -c release --show-bin-path)"
