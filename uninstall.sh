#!/usr/bin/env bash
set -euo pipefail

APP_NAME="TinyASR Cantonese"
DEST="/Applications/${APP_NAME}.app"
DATA_DIR="$HOME/Library/Application Support/TinyASR-Cantonese"

pkill -f "$APP_NAME" 2>/dev/null || true
osascript -e "tell application \"System Events\" to if exists login item \"${APP_NAME}\" then delete login item \"${APP_NAME}\"" 2>/dev/null || true

if [[ -d "$DEST" ]]; then
  rm -rf "$DEST"
  echo "Removed ${DEST}."
else
  echo "${DEST} not found."
fi

echo "Note: local transcript history and logs remain at:"
echo "  ${DATA_DIR}"
echo "Delete that folder manually if you want to remove all saved history."
