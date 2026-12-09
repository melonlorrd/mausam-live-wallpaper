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
exec swift run mausam-live-wallpaper --dev "$@"
