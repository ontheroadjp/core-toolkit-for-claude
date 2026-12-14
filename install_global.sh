#!/usr/bin/env bash
set -euo pipefail

TOOLKIT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

printf '%s\n' 'Select an agent for global installation:' '  1) Claude Code' '  2) Codex CLI'
read -r -p 'Selection: ' selection
case "$selection" in
  1) bash "$TOOLKIT_ROOT/components_global/scripts/setup_statusline_for_claude.sh" ;;
  2) bash "$TOOLKIT_ROOT/components_global/scripts/setup_statusline_for_codex.sh" ;;
  *) printf '%s\n' 'ERROR: Choose 1 or 2.' >&2; exit 1 ;;
esac
printf '%s\n' 'Global installation complete.'
