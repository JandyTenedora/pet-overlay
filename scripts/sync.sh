#!/bin/sh
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Codex Pet Overlay"
INSTALL_DIR="$HOME/Applications"

echo "==> Killing existing overlay..."
pkill -f "CodexPetOverlay" 2>/dev/null || true
sleep 0.5

echo "==> Building..."
sh "$ROOT/scripts/build.sh"

echo "==> Installing to $INSTALL_DIR..."
mkdir -p "$INSTALL_DIR"
rm -rf "$INSTALL_DIR/$APP_NAME.app"
cp -R "$ROOT/dist/$APP_NAME.app" "$INSTALL_DIR/$APP_NAME.app"

echo "==> Launching..."
"$INSTALL_DIR/$APP_NAME.app/Contents/MacOS/CodexPetOverlay" &
PID=$!
sleep 1

if kill -0 "$PID" 2>/dev/null; then
  echo "Running (PID $PID)"
else
  echo "Failed to start — try running the binary manually"
  exit 1
fi
