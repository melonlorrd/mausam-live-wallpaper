#!/bin/sh
# Builds the release binary and prints its path on stdout (build output goes to stderr).
set -eu
cd "$(dirname "$0")/.."

# SwiftPM links with --sysroot, from which clang cannot read the SDK version, so the binary records
# sdk = deployment target and AppKit draws the pre-macOS 26 look. Passing -isysroot fixes it.
SDK_FLAGS="-Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc $(xcrun --show-sdk-path)"

# shellcheck disable=SC2086
swift build -c release $SDK_FLAGS >&2
printf '%s/mausam-live-wallpaper\n' "$(swift build -c release --show-bin-path)"
