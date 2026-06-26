#!/bin/sh
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Codex Pet Overlay"
INSTALL_DIR="$HOME/Applications"
PET_DIR="$HOME/Library/Application Support/CodexPet"
DEFAULT_PET="campus-cub-thinkpad-smooth"

echo "==> Building..."
sh "$ROOT/scripts/build.sh"

echo "==> Installing app to $INSTALL_DIR..."
mkdir -p "$INSTALL_DIR"
rm -rf "$INSTALL_DIR/$APP_NAME.app"
cp -R "$ROOT/dist/$APP_NAME.app" "$INSTALL_DIR/$APP_NAME.app"

echo "==> Installing pet assets..."
PETS_DIR="$HOME/.codex/pets/$DEFAULT_PET"
mkdir -p "$PETS_DIR"
cp "$ROOT/assets/$DEFAULT_PET/spritesheet.webp" "$PETS_DIR/spritesheet.webp"
cp "$ROOT/assets/$DEFAULT_PET/pet.json" "$PETS_DIR/pet.json"

echo "==> Writing pet config..."
mkdir -p "$PET_DIR"
cat > "$PET_DIR/config.json" <<EOF
{
  "pet": "$DEFAULT_PET",
  "petPath": "$PETS_DIR"
}
EOF

echo "==> Installing event hook..."
HOOK_DIR="$HOME/.codex/codex-pet-overlay/bin"
mkdir -p "$HOOK_DIR"
cp "$ROOT/bin/codex-pet-event" "$HOOK_DIR/codex-pet-event"
chmod +x "$HOOK_DIR/codex-pet-event"

HOOK_CMD="$HOOK_DIR/codex-pet-event"

install_hooks_to_file() {
  local file="$1"
  local tmp

  if [ ! -f "$file" ]; then
    echo "{}" > "$file"
  fi

  tmp=$(mktemp)
  python3 -c "
import json, sys

with open('$file') as f:
    config = json.load(f)

hooks = config.setdefault('hooks', {})

events = [
    'SessionStart', 'UserPromptSubmit', 'PreToolUse', 'PostToolUse',
    'PermissionRequest', 'PreCompact', 'PostCompact',
    'SubagentStart', 'SubagentStop', 'Stop'
]

for event in events:
    entry = {'hooks': [{'command': '$HOOK_CMD ' + event, 'timeout': 2, 'type': 'command'}]}
    existing = hooks.get(event, [])
    already = any('codex-pet-event' in h.get('command', '') for group in existing for h in group.get('hooks', []))
    if not already:
        hooks[event] = existing + [entry]

with open('$tmp', 'w') as f:
    json.dump(config, f, indent=2)
    f.write('\n')
"
  mv "$tmp" "$file"
}

echo "==> Setting up Claude Code hooks..."
install_hooks_to_file "$HOME/.claude/settings.json"

echo "==> Setting up Codex hooks..."
install_hooks_to_file "$HOME/.codex/hooks.json"

echo ""
echo "Done! To run the overlay:"
echo "  open \"$INSTALL_DIR/$APP_NAME.app\""
echo ""
echo "Or run the binary directly:"
echo "  \"$INSTALL_DIR/$APP_NAME.app/Contents/MacOS/CodexPetOverlay\" &"
