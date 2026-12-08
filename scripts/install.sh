#!/bin/sh
# Builds a release binary and installs it for the current user only: files under ~/.local,
# a LaunchAgent under ~/Library/LaunchAgents. Never uses sudo. Re-running upgrades in place.
set -eu
cd "$(dirname "$0")/.."

if [ "$(id -u)" = 0 ]; then
    echo "Do not run this as root or with sudo; it installs into your home folder." >&2
    exit 1
fi

NAME=mausam-live-wallpaper
LABEL=com.example.$NAME
DOMAIN="gui/$(id -u)"
INSTALL_DIR="$HOME/.local/share/$NAME"
BIN_LINK="$HOME/.local/bin/$NAME"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/$NAME.log"
CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/$NAME/config.json"

# Escapes a value for an XML string and then for a sed replacement using | as delimiter.
escape() {
    printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/[\\|&]/\\&/g'
}

BUILT=$(scripts/build.sh)

# Stop the running copy before replacing its files.
launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true

rm -rf "$INSTALL_DIR"
mkdir -p "$INSTALL_DIR" "$(dirname "$BIN_LINK")" "$(dirname "$PLIST")" "$(dirname "$LOG")"
cp "$BUILT" "$INSTALL_DIR/$NAME"
cp -R Resources "$INSTALL_DIR/Resources"
ln -sfn "$INSTALL_DIR/$NAME" "$BIN_LINK"

sed -e "s|@EXECUTABLE@|$(escape "$INSTALL_DIR/$NAME")|g" -e "s|@LOG@|$(escape "$LOG")|g" \
    packaging/launchagent.plist.template > "$PLIST"
plutil -lint -s "$PLIST"
launchctl bootstrap "$DOMAIN" "$PLIST"

echo "Installed $INSTALL_DIR/$NAME and started it (LaunchAgent $LABEL)."
# `mausam-live-wallpaper check` arrives with task 3.4; run it here once it exists.
echo "Config: $CONFIG"
echo "Log:    $LOG"
case ":$PATH:" in
    *":$HOME/.local/bin:"*) ;;
    *) echo "Note: add \$HOME/.local/bin to PATH to run $NAME from a shell." ;;
esac
