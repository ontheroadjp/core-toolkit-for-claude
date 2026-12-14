#!/usr/bin/env bash
set -euo pipefail

TOOLKIT_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT
TEST_HOME="$TMP_DIR/home"
PROJECT="$TMP_DIR/project"
mkdir -p "$TEST_HOME"
git init -q "$PROJECT"

# Global setup works outside a repository and preserves unrelated settings.
mkdir -p "$TEST_HOME/.claude" "$TEST_HOME/.codex"
printf '{"permissions":{"allow":["Bash(ls)"]}}\n' > "$TEST_HOME/.claude/settings.json"
printf '[other]\nvalue = 1\n' > "$TEST_HOME/.codex/config.toml"
ln -s "$TOOLKIT_ROOT/scripts/statusline.sh" "$TEST_HOME/.claude/statusline.sh"
printf '1\n' | (cd "$TMP_DIR" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install_global.sh" >/dev/null)
printf '2\n' | (cd "$TMP_DIR" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install_global.sh" >/dev/null)
test "$(readlink "$TEST_HOME/.claude/statusline.sh")" = "$TOOLKIT_ROOT/components_global/scripts/statusline.sh"
jq -e '.permissions.allow == ["Bash(ls)"] and .statusLine.command == "bash ~/.claude/statusline.sh"' "$TEST_HOME/.claude/settings.json" >/dev/null
grep -Fq 'value = 1' "$TEST_HOME/.codex/config.toml"
grep -Fq '"context-used"' "$TEST_HOME/.codex/config.toml"

if printf '3\n' | (cd "$TMP_DIR" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install_global.sh") >"$TMP_DIR/invalid-selection.log" 2>&1; then
  printf '%s\n' 'Expected an unsupported selection to fail.' >&2
  exit 1
fi
grep -Fxq 'ERROR: Choose 1 or 2.' "$TMP_DIR/invalid-selection.log"

test -z "$(git -C "$PROJECT" status --porcelain)"

# Local installation never changes existing global status-line configuration.
cp "$TEST_HOME/.claude/settings.json" "$TMP_DIR/claude-settings"
cp "$TEST_HOME/.codex/config.toml" "$TMP_DIR/codex-config"
printf '1\n' | (cd "$PROJECT" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null)
printf '2\n' | (cd "$PROJECT" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null)
cmp -s "$TMP_DIR/claude-settings" "$TEST_HOME/.claude/settings.json"
cmp -s "$TMP_DIR/codex-config" "$TEST_HOME/.codex/config.toml"
test -L "$TEST_HOME/.claude/statusline.sh"

# Reinstalling global components preserves the project-local installation.
printf '1\n' | (cd "$TMP_DIR" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install_global.sh" >/dev/null)
test -e "$PROJECT/.claude/commands/work.md"
test -e "$PROJECT/.codex/commands/work.md"
printf 'Global installer tests passed.\n'
