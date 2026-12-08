#!/bin/sh
# Stops and removes the installed app and its LaunchAgent. Keeps config, caches and the log
# unless --purge is given. Never uses sudo.
set -eu

NAME=mausam-live-wallpaper
LABEL=com.example.$NAME
DOMAIN="gui/$(id -u)"
INSTALL_DIR="$HOME/.local/share/$NAME"
BIN_LINK="$HOME/.local/bin/$NAME"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/$NAME.log"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/$NAME"
CACHE_DIR="$HOME/Library/Caches/$NAME"

PURGE=false
case "${1:-}" in
    "") ;;
    --purge) PURGE=true ;;
    *) echo "Usage: $0 [--purge]" >&2; exit 64 ;;
esac

launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true

# Put back the user's own system wallpaper (D31) before the binary that knows how is removed.
if [ -x "$INSTALL_DIR/$NAME" ]; then
    status=0
    "$INSTALL_DIR/$NAME" restore-wallpaper >/dev/null 2>&1 || status=$?
    case $status in
        0) echo "Restored your previous wallpaper." ;;
        64) echo "Wallpaper restore not supported by this build; nothing changed." ;;
        *) echo "Could not restore your previous wallpaper (exit $status)." >&2 ;;
    esac
fi

rm -f "$PLIST"
if [ -L "$BIN_LINK" ]; then rm -f "$BIN_LINK"; fi
rm -rf "$INSTALL_DIR"
echo "Removed the app and its LaunchAgent."

if [ "$PURGE" = true ]; then
    rm -rf "$CONFIG_DIR" "$CACHE_DIR"
    rm -f "$LOG"
    echo "Removed config, caches and log."
else
    for kept in "$CONFIG_DIR" "$CACHE_DIR" "$LOG"; do
        if [ -e "$kept" ]; then echo "Kept $kept"; fi
    done
    echo "Use --purge to remove config, caches and log."
fi
