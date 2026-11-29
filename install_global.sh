#!/usr/bin/env bash
set -euo pipefail

TOOLKIT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

install_agy() {
  local target="$HOME/.local/bin/agy-rate-status" settings_file="$HOME/.gemini/antigravity-cli/settings.json" tmp
  mkdir -p "$(dirname "$target")"
  ln -sfn "$TOOLKIT_ROOT/components_global/scripts/setup_statusline_for_agy.sh" "$target"
  printf '  %s -> %s\n' "$target" "$TOOLKIT_ROOT/components_global/scripts/setup_statusline_for_agy.sh"
  if ! command -v jq >/dev/null 2>&1; then
    printf '%s\n' 'Warning: jq not found; configure the Agy statusLine command manually.' >&2
    return
  fi
  mkdir -p "$(dirname "$settings_file")"
  [ -f "$settings_file" ] || printf '{}\n' >"$settings_file"
  tmp="${settings_file}.tmp"
  jq '.statusLine = {type: "command", command: "bash ~/.local/bin/agy-rate-status", enabled: true}' "$settings_file" >"$tmp"
  mv "$tmp" "$settings_file"
}

printf '%s\n' 'Select an agent for global installation:' '  1) Claude Code' '  2) Codex CLI' '  3) Agy'
read -r -p 'Selection: ' selection
case "$selection" in
  1) bash "$TOOLKIT_ROOT/components_global/scripts/setup_statusline_for_claude.sh" ;;
  2) bash "$TOOLKIT_ROOT/components_global/scripts/setup_statusline_for_codex.sh" ;;
  3) install_agy ;;
  *) printf '%s\n' 'ERROR: Choose 1, 2, or 3.' >&2; exit 1 ;;
esac
printf '%s\n' 'Global installation complete.'
