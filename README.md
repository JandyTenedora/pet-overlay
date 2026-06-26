# Codex Pet Overlay

A macOS overlay that displays an animated pet on your terminal window. The pet reacts to events from Claude Code and Codex CLI sessions -- it runs while tools execute, waves on success, flinches on failures, and can be dragged around.

## Requirements

- macOS 13+
- Xcode Command Line Tools (`xcode-select --install`)
- Python 3 (for the event hook)

## Install

```sh
git clone https://github.com/JandyTenedora/codex-pet-overlay.git
cd codex-pet-overlay
./scripts/install.sh
```

This builds the app, installs it to `~/Applications`, copies the pet sprite, and sets up hooks for both Claude Code (`~/.claude/settings.json`) and Codex (`~/.codex/hooks.json`).

## Run

```sh
open ~/Applications/Codex\ Pet\ Overlay.app
```

Or run the binary directly:

```sh
~/Applications/Codex\ Pet\ Overlay.app/Contents/MacOS/CodexPetOverlay &
```

The pet appears on the bottom-right corner of your frontmost terminal window (iTerm2, Ghostty, or Terminal.app). It hides when no terminal is focused.

## Features

- **Animated reactions**: idle, running, waving, jumping, failed, waiting, review states
- **Draggable**: click and drag the pet to reposition it; it stays put until the terminal window moves
- **Direction-aware drag**: the pet runs left/right matching your drag direction
- **Spritesheet atlas**: supports 8-column x 9-row WebP spritesheets
- **Dual CLI support**: works with both Claude Code and Codex hooks

## Pet sprites

The default pet is Campus Cub ThinkPad Smooth. To use a different pet, place a `spritesheet.webp` and `pet.json` in a directory and update `~/Library/Application Support/CodexPet/config.json`:

```json
{
  "pet": "my-pet",
  "petPath": "/path/to/my-pet"
}
```

The spritesheet should be an 8-column x 9-row grid with rows in this order: idle, running-right, running-left, waving, jumping, failed, approval, working, review.

## How it works

1. Claude Code / Codex fire hook events (PreToolUse, PostToolUse, Stop, etc.)
2. The `bin/codex-pet-event` script writes event data to `~/Library/Application Support/CodexPet/state.json`
3. The overlay app polls `state.json` at ~6fps, maps events to animation states, and renders the sprite

## License

MIT
