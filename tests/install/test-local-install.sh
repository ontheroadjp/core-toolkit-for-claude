#!/usr/bin/env bash
set -euo pipefail

TOOLKIT_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

PROJECT_ROOT="$TMP_DIR/project"
TEST_HOME="$TMP_DIR/home"
mkdir -p "$TEST_HOME/.claude/commands"
git init -q "$PROJECT_ROOT"

ln -s "$TOOLKIT_ROOT/components/commands/work.md" "$TEST_HOME/.claude/commands/work.md"
printf '{"hooks":{},"statusLine":{"command":"bash ~/.claude/statusline.sh"}}\n' >"$TEST_HOME/.claude/settings.json"
mkdir -p "$TEST_HOME/.codex"
printf '[tui]\nstatus_line = ["context-used", "used-tokens", "five-hour-limit", "weekly-limit"]\n' >"$TEST_HOME/.codex/config.toml"

if HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" </dev/null >/dev/null 2>&1; then
  printf 'FAIL: installer accepted a non-root invocation\n' >&2
  exit 1
fi

assert_line_count() {
  local file=$1 line=$2 expected=$3 actual
  actual=$(grep -cxF -- "$line" "$file" || true)
  if [ "$actual" != "$expected" ]; then
    printf 'FAIL: expected %s occurrence(s) of %s in %s, got %s\n' "$expected" "$line" "$file" "$actual" >&2
    exit 1
  fi
}

# An existing .gitignore without a trailing newline must keep its last rule intact.
printf 'node_modules/' >"$PROJECT_ROOT/.gitignore"

mkdir -p "$PROJECT_ROOT/.codex/commands" "$PROJECT_ROOT/.codex/hooks/lib" "$PROJECT_ROOT/.codex/scripts" "$PROJECT_ROOT/.codex/skills" "$PROJECT_ROOT/.codex/templates"
ln -s "$TOOLKIT_ROOT/commands/work.md" "$PROJECT_ROOT/.codex/commands/work.md"
ln -s "$TOOLKIT_ROOT/hooks/lib/session-id.sh" "$PROJECT_ROOT/.codex/hooks/lib/session-id.sh"
ln -s "$TOOLKIT_ROOT/scripts/worktree-status.sh" "$PROJECT_ROOT/.codex/scripts/worktree-status.sh"
ln -s "$TOOLKIT_ROOT/skills/work" "$PROJECT_ROOT/.codex/skills/work"
ln -s "$TOOLKIT_ROOT/templates/pr.md" "$PROJECT_ROOT/.codex/templates/pr.md"
ln -s "$TOOLKIT_ROOT/commands/README.md" "$PROJECT_ROOT/.codex/commands/README.md"
ln -s "$TOOLKIT_ROOT/components/templates/README.md" "$PROJECT_ROOT/.codex/templates/README.md"
printf 'user guide\n' > "$TMP_DIR/custom-guide.md"
ln -s "$TMP_DIR/custom-guide.md" "$PROJECT_ROOT/.codex/skills/README.md"
printf '2\n' | (cd "$PROJECT_ROOT" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null)
printf '2\n' | (cd "$PROJECT_ROOT" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null)
test ! -L "$PROJECT_ROOT/.codex/commands/README.md"
test ! -L "$PROJECT_ROOT/.codex/templates/README.md"
test "$(readlink "$PROJECT_ROOT/.codex/skills/README.md")" = "$TMP_DIR/custom-guide.md"
for item in commands/work.md hooks/lib/session-id.sh scripts/worktree-status.sh skills/work templates/pr.md; do
  test "$(readlink "$PROJECT_ROOT/.codex/$item")" = "$TOOLKIT_ROOT/components/$item"
  test -e "$PROJECT_ROOT/.codex/$item"
done

assert_line_count "$PROJECT_ROOT/.gitignore" 'node_modules/' 1
assert_line_count "$PROJECT_ROOT/.gitignore" '# core-toolkit-for-claude (install.sh)' 1
for name in commands hooks scripts skills templates; do
  assert_line_count "$PROJECT_ROOT/.gitignore" ".codex/$name/" 1
done
assert_line_count "$PROJECT_ROOT/.gitignore" '.codex/hooks.json' 1
test -z "$(git -C "$PROJECT_ROOT" status --porcelain --untracked-files=all -- .codex)"

test -L "$PROJECT_ROOT/.codex/commands/work.md"
test -L "$PROJECT_ROOT/.codex/hooks/auto-approve-readonly.sh"
test -L "$PROJECT_ROOT/.codex/skills/work"
test ! -e "$PROJECT_ROOT/.codex/scripts/statusline.sh"
test ! -e "$PROJECT_ROOT/.codex/scripts/setup_statusline_for_codex.sh"
test -f "$PROJECT_ROOT/.codex/hooks.json"
test -f "$TEST_HOME/.codex/config.toml"
test -L "$TEST_HOME/.claude/commands/work.md"
test "$(jq -r '.statusLine.command' "$TEST_HOME/.claude/settings.json")" = 'bash ~/.claude/statusline.sh'
grep -Fq '"context-used"' "$TEST_HOME/.codex/config.toml"

# Claude: hooks move from a shared settings.json registered by earlier installs to the ignored settings.local.json.
CLAUDE_PROJECT="$TMP_DIR/claude-project"
git init -q "$CLAUDE_PROJECT"
mkdir -p "$CLAUDE_PROJECT/.claude/commands" "$CLAUDE_PROJECT/.claude/hooks" "$CLAUDE_PROJECT/.claude/scripts" "$CLAUDE_PROJECT/.claude/skills" "$CLAUDE_PROJECT/.claude/templates"
ln -s "$TOOLKIT_ROOT/commands/work.md" "$CLAUDE_PROJECT/.claude/commands/work.md"
ln -s "$TOOLKIT_ROOT/hooks/auto-approve-readonly.sh" "$CLAUDE_PROJECT/.claude/hooks/auto-approve-readonly.sh"
ln -s "$TOOLKIT_ROOT/scripts/worktree-status.sh" "$CLAUDE_PROJECT/.claude/scripts/worktree-status.sh"
ln -s "$TOOLKIT_ROOT/skills/work" "$CLAUDE_PROJECT/.claude/skills/work"
ln -s "$TOOLKIT_ROOT/templates/pr.md" "$CLAUDE_PROJECT/.claude/templates/pr.md"
ln -s "$TOOLKIT_ROOT/components/commands/README.md" "$CLAUDE_PROJECT/.claude/commands/README.md"
ln -s "$TOOLKIT_ROOT/skills/README.md" "$CLAUDE_PROJECT/.claude/skills/README.md"
ln -s "$TOOLKIT_ROOT/templates/README.md" "$CLAUDE_PROJECT/.claude/templates/README.md"
# shellcheck disable=SC2016 # The literal $CLAUDE_PROJECT_DIR is what earlier installs wrote.
jq -n '{permissions: {allow: ["Bash(ls)"]}, hooks: {Stop: [
  {matcher: "", hooks: [{type: "command", command: "bash \"$CLAUDE_PROJECT_DIR/.claude/hooks/cleanup-session.sh\""}]},
  {matcher: "", hooks: [{type: "command", command: "bash ./my-hook.sh"}]}]}}' >"$CLAUDE_PROJECT/.claude/settings.json"
printf '1\n' | (cd "$CLAUDE_PROJECT" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null)
test ! -L "$CLAUDE_PROJECT/.claude/commands/README.md"
test ! -L "$CLAUDE_PROJECT/.claude/skills/README.md"
test ! -L "$CLAUDE_PROJECT/.claude/templates/README.md"
for item in commands/work.md hooks/auto-approve-readonly.sh scripts/worktree-status.sh skills/work templates/pr.md; do
  test "$(readlink "$CLAUDE_PROJECT/.claude/$item")" = "$TOOLKIT_ROOT/components/$item"
  test -e "$CLAUDE_PROJECT/.claude/$item"
done
for name in commands hooks scripts skills templates; do
  assert_line_count "$CLAUDE_PROJECT/.gitignore" ".claude/$name/" 1
done
assert_line_count "$CLAUDE_PROJECT/.gitignore" '.claude/settings.local.json' 1
assert_line_count "$CLAUDE_PROJECT/.gitignore" '.claude/settings.json' 0
test "$(jq -c '[.hooks.Stop[].hooks[].command]' "$CLAUDE_PROJECT/.claude/settings.json")" = '["bash ./my-hook.sh"]'
test "$(jq -r '.permissions.allow[0]' "$CLAUDE_PROJECT/.claude/settings.json")" = 'Bash(ls)'
jq -e '[.hooks.Stop[].hooks[].command] | any(endswith("/.claude/hooks/cleanup-session.sh\""))' "$CLAUDE_PROJECT/.claude/settings.local.json" >/dev/null
test ! -e "$CLAUDE_PROJECT/.claude/scripts/statusline.sh"
test ! -e "$CLAUDE_PROJECT/.claude/scripts/setup_statusline_for_claude.sh"
test "$(git -C "$CLAUDE_PROJECT" status --porcelain --untracked-files=all -- .claude)" = '?? .claude/settings.json'

IGNORED_PROJECT="$TMP_DIR/ignored-project"
git init -q "$IGNORED_PROJECT"
printf '.claude/\n' >"$IGNORED_PROJECT/.gitignore"
printf '1\n' | (cd "$IGNORED_PROJECT" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null)
test "$(cat "$IGNORED_PROJECT/.gitignore")" = '.claude/'

printf 'Local installer tests passed.\n'

# Agent instructions: create, append to an existing file, stay idempotent, keep symlinks.
BEGIN_MARK='<!-- BEGIN core-toolkit-for-claude (install.sh) -->'
END_MARK='<!-- END core-toolkit-for-claude (install.sh) -->'
INSTR_PROJECT="$TMP_DIR/instructions-project"
git init -q "$INSTR_PROJECT"
printf '# Existing rules\nkeep me\n' >"$INSTR_PROJECT/CLAUDE.md"
printf '1\n' | (cd "$INSTR_PROJECT" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null)
printf '1\n' | (cd "$INSTR_PROJECT" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null)
assert_line_count "$INSTR_PROJECT/CLAUDE.md" '# Existing rules' 1
assert_line_count "$INSTR_PROJECT/CLAUDE.md" 'keep me' 1
assert_line_count "$INSTR_PROJECT/CLAUDE.md" "$BEGIN_MARK" 1
assert_line_count "$INSTR_PROJECT/CLAUDE.md" "$END_MARK" 1
grep -Fq '/work' "$INSTR_PROJECT/CLAUDE.md"
test ! -e "$INSTR_PROJECT/AGENTS.md"

# Codex writes AGENTS.md; a symlinked AGENTS.md must stay a symlink to CLAUDE.md.
ln -s CLAUDE.md "$INSTR_PROJECT/AGENTS.md"
printf '2\n' | (cd "$INSTR_PROJECT" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null)
test -L "$INSTR_PROJECT/AGENTS.md"
assert_line_count "$INSTR_PROJECT/CLAUDE.md" "$BEGIN_MARK" 1

# A new project without any instruction file gets one created.
NEW_PROJECT="$TMP_DIR/new-instructions-project"
git init -q "$NEW_PROJECT"
printf '2\n' | (cd "$NEW_PROJECT" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null)
assert_line_count "$NEW_PROJECT/AGENTS.md" "$BEGIN_MARK" 1
test ! -e "$NEW_PROJECT/CLAUDE.md"

# Installed instructions and every skill resolve toolkit commands through agent-local links.
for agent in codex claude; do
  if [ "$agent" = codex ]; then
    project=$PROJECT_ROOT
    instructions=$project/AGENTS.md
  else
    project=$CLAUDE_PROJECT
    instructions=$project/CLAUDE.md
  fi
  grep -Fq ".$agent/commands/<name>.md" "$instructions"
  grep -Fq 'AI エージェントがこのリポジトリで作業する際はここを先に読む。' "$instructions"
  test ! -e "$project/commands/work.md"
  for skill in "$project/.$agent/skills/"*/SKILL.md; do
    grep -Fq ".$agent/commands/<name>.md" "$skill"
  done
  for command in work task patch; do
    test -f "$project/.$agent/commands/$command.md"
    cmp -s "$project/.$agent/commands/$command.md" "$TOOLKIT_ROOT/components/commands/$command.md"
  done
done
