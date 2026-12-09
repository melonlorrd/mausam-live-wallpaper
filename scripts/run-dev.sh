#!/bin/sh
# Runs the app in the foreground with --dev (shader hot reload, frame log on stderr).
# Stops the installed LaunchAgent first so two copies never draw at once.
set -eu
cd "$(dirname "$0")/.."

LABEL=com.example.mausam-live-wallpaper
DOMAIN="gui/$(id -u)"

if launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; then
    echo "Stopping the installed LaunchAgent; scripts/restart.sh starts it again."
    launchctl bootout "$DOMAIN/$LABEL"
fi

# SwiftPM links with --sysroot, from which clang cannot read the SDK version, so the binary records
# sdk = deployment target and AppKit draws the pre-macOS 26 look. Passing -isysroot fixes it.
SDK_FLAGS="-Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc $(xcrun --show-sdk-path)"
# shellcheck disable=SC2086
exec swift run $SDK_FLAGS mausam-live-wallpaper --dev "$@"
