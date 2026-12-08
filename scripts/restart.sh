#!/bin/sh
# Starts or restarts the installed app through its LaunchAgent.
set -eu

LABEL=com.example.mausam-live-wallpaper
DOMAIN="gui/$(id -u)"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

if [ ! -f "$PLIST" ]; then
    echo "Not installed: run scripts/install.sh first." >&2
    exit 1
fi
# run-dev.sh unloads the agent; load it again before restarting.
if ! launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; then
    launchctl bootstrap "$DOMAIN" "$PLIST"
fi
launchctl kickstart -k "$DOMAIN/$LABEL"
echo "Restarted $LABEL."
