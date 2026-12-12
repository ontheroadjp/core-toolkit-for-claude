#!/usr/bin/env bash
set -euo pipefail

TOOLKIT_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

PROJECT_ROOT="$TMP_DIR/project"
TEST_HOME="$TMP_DIR/home"
# Isolate git from the machine config: HOME alone is not enough because git reads $XDG_CONFIG_HOME/git/ignore first.
export XDG_CONFIG_HOME="$TMP_DIR/xdg"
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_NOSYSTEM=1
mkdir -p "$XDG_CONFIG_HOME"
mkdir -p "$TEST_HOME/.claude/commands"
git init -q "$PROJECT_ROOT"

ln -s "$TOOLKIT_ROOT/components/commands/work.md" "$TEST_HOME/.claude/commands/work.md"
printf '{"hooks":{},"statusLine":{"command":"bash ~/.claude/statusline.sh"}}\n' >"$TEST_HOME/.claude/settings.json"
mkdir -p "$TEST_HOME/.codex"
printf '[tui]\nstatus_line = ["context-used", "used-tokens", "five-hour-limit", "weekly-limit"]\n' >"$TEST_HOME/.codex/config.toml"

# Run from a subdirectory of a repository: the installer must refuse anything but the repository root.
mkdir -p "$PROJECT_ROOT/subdir"
if (cd "$PROJECT_ROOT/subdir" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" </dev/null >/dev/null 2>&1); then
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
(cd "$PROJECT_ROOT" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null)
(cd "$PROJECT_ROOT" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null)
test ! -L "$PROJECT_ROOT/.codex/commands/README.md"
test ! -L "$PROJECT_ROOT/.codex/templates/README.md"
test "$(readlink "$PROJECT_ROOT/.codex/skills/README.md")" = "$TMP_DIR/custom-guide.md"

# Broken toolkit symlinks are removed; everything else is left untouched.
ln -s "$TOOLKIT_ROOT/components/commands/gone.md" "$PROJECT_ROOT/.codex/commands/gone.md"
ln -s "$TOOLKIT_ROOT/components/hooks/lib/gone.sh" "$PROJECT_ROOT/.codex/hooks/lib/gone.sh"
ln -s "$TMP_DIR/not-existing.md" "$PROJECT_ROOT/.codex/commands/foreign-broken.md"
ln -s "$TMP_DIR/custom-guide.md" "$PROJECT_ROOT/.codex/commands/foreign-valid.md"
printf 'plain\n' >"$PROJECT_ROOT/.codex/commands/plain.md"
(cd "$PROJECT_ROOT" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null)
test ! -L "$PROJECT_ROOT/.codex/commands/gone.md"
test ! -L "$PROJECT_ROOT/.codex/hooks/lib/gone.sh"
test "$(readlink "$PROJECT_ROOT/.codex/commands/foreign-broken.md")" = "$TMP_DIR/not-existing.md"
test "$(readlink "$PROJECT_ROOT/.codex/commands/foreign-valid.md")" = "$TMP_DIR/custom-guide.md"
test -f "$PROJECT_ROOT/.codex/commands/plain.md" && test ! -L "$PROJECT_ROOT/.codex/commands/plain.md"
rm -f "$PROJECT_ROOT/.codex/commands/foreign-broken.md" "$PROJECT_ROOT/.codex/commands/foreign-valid.md" "$PROJECT_ROOT/.codex/commands/plain.md"
for item in commands/work.md hooks/lib/session-id.sh scripts/worktree-status.sh scripts/verify-session-approved.sh scripts/check-delivery-snapshot.sh skills/work templates/pr.md; do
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
# A previous install registered hooks the toolkit no longer ships; user hooks must survive pruning.
printf '#!/bin/sh\n' >"$CLAUDE_PROJECT/.claude/hooks/my-live-hook.sh"
# shellcheck disable=SC2016 # The literal $CLAUDE_PROJECT_DIR is what earlier installs wrote.
jq -n '{hooks: {
  PostToolUse: [
    {matcher: "", hooks: [{type: "command", command: "bash \"$CLAUDE_PROJECT_DIR/.claude/hooks/log-access-tool.sh\""}]},
    {matcher: "", hooks: [{type: "command", command: "bash \"$CLAUDE_PROJECT_DIR/.claude/hooks/my-live-hook.sh\""}]}],
  Stop: [
    {matcher: "", hooks: [{type: "command", command: "bash \"$CLAUDE_PROJECT_DIR/.claude/hooks/log-token-usage.sh\""}]},
    {matcher: "", hooks: [{type: "command", command: "bash ./my-hook.sh"}]}]}}' >"$CLAUDE_PROJECT/.claude/settings.local.json"
PRUNE_OUT=$( (cd "$CLAUDE_PROJECT" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh") )
# shellcheck disable=SC2016 # Match the literal $CLAUDE_PROJECT_DIR in the reported command.
grep -Fq 'Removed stale hook registration: bash "$CLAUDE_PROJECT_DIR/.claude/hooks/log-access-tool.sh"' <<<"$PRUNE_OUT"
# shellcheck disable=SC2016
grep -Fq 'Removed stale hook registration: bash "$CLAUDE_PROJECT_DIR/.claude/hooks/log-token-usage.sh"' <<<"$PRUNE_OUT"
if jq -e '[.hooks[][].hooks[].command] | any(contains("log-access-tool.sh") or contains("log-token-usage.sh"))' "$CLAUDE_PROJECT/.claude/settings.local.json" >/dev/null; then
  printf 'FAIL: stale hook registrations were kept\n' >&2
  exit 1
fi
jq -e '[.hooks.PostToolUse[].hooks[].command] | any(endswith("/.claude/hooks/my-live-hook.sh\""))' "$CLAUDE_PROJECT/.claude/settings.local.json" >/dev/null
jq -e '[.hooks.Stop[].hooks[].command] | any(. == "bash ./my-hook.sh")' "$CLAUDE_PROJECT/.claude/settings.local.json" >/dev/null
jq -e '[.hooks.PostToolUse[].hooks[].command] | any(contains("tmux-agent-status.sh"))' "$CLAUDE_PROJECT/.claude/settings.local.json" >/dev/null
# A second run neither prunes nor changes anything.
cp "$CLAUDE_PROJECT/.claude/settings.local.json" "$TMP_DIR/settings.local.before"
RERUN_OUT=$( (cd "$CLAUDE_PROJECT" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh") )
cmp -s "$TMP_DIR/settings.local.before" "$CLAUDE_PROJECT/.claude/settings.local.json"
if grep -Fq 'Removed stale hook registration' <<<"$RERUN_OUT"; then
  printf 'FAIL: rerun reported stale hook removal\n' >&2
  exit 1
fi
test ! -L "$CLAUDE_PROJECT/.claude/commands/README.md"
test ! -L "$CLAUDE_PROJECT/.claude/skills/README.md"
test ! -L "$CLAUDE_PROJECT/.claude/templates/README.md"
for item in commands/work.md hooks/auto-approve-readonly.sh scripts/worktree-status.sh scripts/verify-session-approved.sh scripts/check-delivery-snapshot.sh skills/work templates/pr.md; do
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
(cd "$IGNORED_PROJECT" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null)
# Already-ignored .claude paths add nothing; only the Codex entries are appended.
test "$(head -n 1 "$IGNORED_PROJECT/.gitignore")" = '.claude/'
if grep -q '^\.claude/' <(tail -n +2 "$IGNORED_PROJECT/.gitignore"); then printf 'FAIL: .claude entries were added to an ignored project\n' >&2; exit 1; fi

printf 'Local installer tests passed.\n'

# Agent instructions: create, append to an existing file, stay idempotent, keep symlinks.
BEGIN_MARK='<!-- BEGIN core-toolkit-for-claude (install.sh) -->'
END_MARK='<!-- END core-toolkit-for-claude (install.sh) -->'
INSTR_PROJECT="$TMP_DIR/instructions-project"
git init -q "$INSTR_PROJECT"
printf '# Existing rules\nkeep me\n' >"$INSTR_PROJECT/CLAUDE.md"
(cd "$INSTR_PROJECT" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null)
(cd "$INSTR_PROJECT" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null)
assert_line_count "$INSTR_PROJECT/CLAUDE.md" '# Existing rules' 1
assert_line_count "$INSTR_PROJECT/CLAUDE.md" 'keep me' 1
assert_line_count "$INSTR_PROJECT/CLAUDE.md" "$BEGIN_MARK" 1
assert_line_count "$INSTR_PROJECT/CLAUDE.md" "$END_MARK" 1
grep -Fq '/work' "$INSTR_PROJECT/CLAUDE.md"
# Both agents are installed; AGENTS.md is created as a symlink to CLAUDE.md and never holds its own block.
test -L "$INSTR_PROJECT/AGENTS.md"
test "$(readlink "$INSTR_PROJECT/AGENTS.md")" = CLAUDE.md
test -d "$INSTR_PROJECT/.claude/commands" && test -d "$INSTR_PROJECT/.codex/commands"
assert_line_count "$INSTR_PROJECT/CLAUDE.md" "$BEGIN_MARK" 1

# A new project without any instruction file gets CLAUDE.md created and AGENTS.md linked to it.
NEW_PROJECT="$TMP_DIR/new-instructions-project"
git init -q "$NEW_PROJECT"
(cd "$NEW_PROJECT" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null)
assert_line_count "$NEW_PROJECT/CLAUDE.md" "$BEGIN_MARK" 1
test "$(readlink "$NEW_PROJECT/AGENTS.md")" = CLAUDE.md

# An existing regular-file AGENTS.md and a foreign symlink are left untouched with ACTION REQUIRED.
REG_PROJECT="$TMP_DIR/regular-agents-project"
git init -q "$REG_PROJECT"
printf 'own agents rules\n' >"$REG_PROJECT/AGENTS.md"
(cd "$REG_PROJECT" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" 2>"$REG_PROJECT/stderr.log" >/dev/null)
test ! -L "$REG_PROJECT/AGENTS.md"
test "$(cat "$REG_PROJECT/AGENTS.md")" = 'own agents rules'
grep -Fq 'ACTION REQUIRED: AGENTS.md is a regular file' "$REG_PROJECT/stderr.log"
FOREIGN_PROJECT="$TMP_DIR/foreign-agents-project"
git init -q "$FOREIGN_PROJECT"
ln -s other.md "$FOREIGN_PROJECT/AGENTS.md"
(cd "$FOREIGN_PROJECT" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" 2>"$FOREIGN_PROJECT/stderr.log" >/dev/null)
test "$(readlink "$FOREIGN_PROJECT/AGENTS.md")" = other.md
grep -Fq 'ACTION REQUIRED: AGENTS.md is a symlink to other.md' "$FOREIGN_PROJECT/stderr.log"

# Idempotency matrix: every case is installed twice and must not change after the first run.
# Malformed marker layouts must stay byte-identical to the input and only warn.
instr_install() { (cd "$1" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" 2>"$1/stderr.log" >"$1/stdout.log"); }
fresh_project() { local d="$TMP_DIR/$1"; git init -q "$d"; printf '%s' "$d"; }
BLOCK_FILE="$TMP_DIR/block.md"
{ printf '%s\n' "$BEGIN_MARK"; cat "$TOOLKIT_ROOT/components/CLAUDE.md"; printf '%s\n' "$END_MARK"; } >"$BLOCK_FILE"

check_idempotent() { # name initial-content-file expected(ok|malformed)
  local dir f before after1 after2
  dir=$(fresh_project "idem-$1"); f=$dir/CLAUDE.md
  if [ -n "$2" ]; then cp "$2" "$f"; fi
  before=none; if [ -f "$f" ]; then before=$(md5sum <"$f"); fi
  instr_install "$dir"; after1=$(md5sum <"$f")
  instr_install "$dir"; after2=$(md5sum <"$f")
  if [ "$after1" != "$after2" ]; then printf 'FAIL: %s not idempotent\n' "$1" >&2; exit 1; fi
  if [ "$3" = malformed ]; then
    if [ "$before" != "$after1" ]; then printf 'FAIL: %s was modified\n' "$1" >&2; exit 1; fi
    grep -q 'inconsistent' "$dir/stderr.log" || { printf 'FAIL: %s did not warn\n' "$1" >&2; exit 1; }
    test -f "$dir/.claude/commands/work.md" # install continues
  fi
}

# Report helpers: the outcome line must land on the expected stream and stay the last report before completion.
assert_report() { # dir stream(stdout|stderr) fixed-text
  grep -Fq -- "$3" "$1/$2.log" || { printf 'FAIL: %s missing in %s.log of %s\n' "$3" "$2" "$1" >&2; exit 1; }
}
assert_no_report() { # dir stream fixed-text
  if grep -Fq -- "$3" "$1/$2.log"; then printf 'FAIL: unexpected %s in %s.log of %s\n' "$3" "$2" "$1" >&2; exit 1; fi
}

check_idempotent new ''  ok
printf 'user top\n\n' >"$TMP_DIR/pre.md"; cat "$BLOCK_FILE" >>"$TMP_DIR/pre.md"; printf '\nuser bottom\n' >>"$TMP_DIR/pre.md"
check_idempotent marked "$TMP_DIR/pre.md" ok
# Marked block is refreshed and user text around it is kept.
d=$(fresh_project idem-refresh); { printf 'top\n%s\nstale\n%s\nbottom\n' "$BEGIN_MARK" "$END_MARK"; } >"$d/CLAUDE.md"
instr_install "$d"
assert_line_count "$d/CLAUDE.md" stale 0; assert_line_count "$d/CLAUDE.md" top 1; assert_line_count "$d/CLAUDE.md" bottom 1
# Legacy unmarked copy: documented limitation, block is appended once and then stable.
grep -v -e "^$BEGIN_MARK\$" -e "^$END_MARK\$" "$BLOCK_FILE" >"$TMP_DIR/legacy.md"
check_idempotent legacy "$TMP_DIR/legacy.md" ok
assert_line_count "$TMP_DIR/idem-legacy/CLAUDE.md" "$BEGIN_MARK" 1
# CRLF / trailing-whitespace markers are recognised, so no second block appears.
sed 's/$/\r/' "$BLOCK_FILE" >"$TMP_DIR/crlf.md"
check_idempotent crlf "$TMP_DIR/crlf.md" ok
test "$(grep -c 'BEGIN core-toolkit-for-claude' "$TMP_DIR/idem-crlf/CLAUDE.md")" = 1
sed -e "s/^\($BEGIN_MARK\)\$/\1  /" -e "s/^\($END_MARK\)\$/\1\t/" "$BLOCK_FILE" >"$TMP_DIR/trail.md"
check_idempotent trailing "$TMP_DIR/trail.md" ok
test "$(grep -c 'BEGIN core-toolkit-for-claude' "$TMP_DIR/idem-trailing/CLAUDE.md")" = 1
# Malformed layouts: untouched + warning.
{ printf 'top\n%s\nbody\nuser tail\n' "$BEGIN_MARK"; } >"$TMP_DIR/noend.md"
check_idempotent no-end "$TMP_DIR/noend.md" malformed
{ printf 'top\n%s\nmid\n%s\nbottom\n' "$END_MARK" "$BEGIN_MARK"; } >"$TMP_DIR/reversed.md"
check_idempotent end-before-begin "$TMP_DIR/reversed.md" malformed
cat "$BLOCK_FILE" "$BLOCK_FILE" >"$TMP_DIR/two.md"
check_idempotent two-blocks "$TMP_DIR/two.md" malformed
{ printf '%s\n%s\n%s\n%s\n' "$BEGIN_MARK" "$BEGIN_MARK" "$END_MARK" "$END_MARK"; } >"$TMP_DIR/nested.md"
check_idempotent nested "$TMP_DIR/nested.md" malformed
# Symlinked AGENTS.md -> CLAUDE.md: both agents installed twice, one block, link kept.
d=$(fresh_project idem-symlink); printf 'x\n' >"$d/CLAUDE.md"; ln -s CLAUDE.md "$d/AGENTS.md"
for _ in 1 2 3 4; do (cd "$d" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null 2>&1); done
test -L "$d/AGENTS.md"; assert_line_count "$d/CLAUDE.md" "$BEGIN_MARK" 1
# Hooks and .gitignore stay idempotent across reinstalls.
for f in "$d/.gitignore" "$d/.claude/settings.local.json" "$d/.codex/hooks.json"; do
  a=$(md5sum <"$f"); (cd "$d" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null 2>&1); (cd "$d" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null 2>&1)
  test "$a" = "$(md5sum <"$f")" || { printf 'FAIL: %s changed on reinstall\n' "$f" >&2; exit 1; }
done

# Notification hooks skip idle_prompt, tmux status uses auto, and older registrations are migrated once.
NOT_IDLE='^(?!idle_prompt$).*'
# shellcheck disable=SC2016 # The literal $CLAUDE_PROJECT_DIR is what the registrations contain.
SLACK_CMD='bash "$CLAUDE_PROJECT_DIR/.claude/hooks/notify-slack.sh"'
# shellcheck disable=SC2016
TMUX_AUTO_CMD='bash "$CLAUDE_PROJECT_DIR/.claude/hooks/tmux-agent-status.sh" auto'
# shellcheck disable=SC2016
OLD_BELL_CMD='bash "$CLAUDE_PROJECT_DIR/.claude/hooks/tmux-agent-status.sh" 🔴'
# shellcheck disable=SC2016
OLD_DONE_CMD='bash "$CLAUDE_PROJECT_DIR/.claude/hooks/tmux-agent-status.sh" ✅'
assert_hook_matcher() { # settings file, event, command, expected matcher
  jq -e --arg e "$2" --arg c "$3" --arg m "$4" '[.hooks[$e][] | select(.hooks[0].command == $c) | .matcher] == [$m]' "$1" >/dev/null \
    || { printf 'FAIL: %s %s matcher is not %s in %s\n' "$2" "$3" "$4" "$1" >&2; exit 1; }
}
assert_hook_absent() { # settings file, event, command
  if jq -e --arg e "$2" --arg c "$3" '[(.hooks[$e] // [])[].hooks[].command] | any(. == $c)' "$1" >/dev/null; then
    printf 'FAIL: %s still registers %s in %s\n' "$2" "$3" "$1" >&2; exit 1
  fi
}
# The matcher is a JavaScript regex in Claude Code: it must skip idle_prompt and keep every other type.
jq -en --arg m "$NOT_IDLE" '("idle_prompt" | test($m)) == false and ("permission_prompt" | test($m)) and ("elicitation_dialog" | test($m)) and ("idle_prompt_x" | test($m))' >/dev/null \
  || { printf 'FAIL: idle_prompt matcher does not select the intended notification types\n' >&2; exit 1; }
d=$(fresh_project hook-matchers); (cd "$d" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null 2>&1)
settings="$d/.claude/settings.local.json"
assert_hook_matcher "$settings" Notification "$SLACK_CMD" "$NOT_IDLE"
assert_hook_matcher "$settings" Notification "$TMUX_AUTO_CMD" "$NOT_IDLE"
assert_hook_matcher "$settings" Stop "$TMUX_AUTO_CMD" ''
assert_hook_matcher "$settings" Stop "$SLACK_CMD" ''
assert_hook_absent "$settings" Notification "$OLD_BELL_CMD"
assert_hook_absent "$settings" Stop "$OLD_DONE_CMD"
# Codex keeps its explicit icons and the catch-all matcher.
assert_hook_matcher "$d/.codex/hooks.json" Notification 'bash .codex/hooks/notify-slack.sh' ''
assert_hook_matcher "$d/.codex/hooks.json" Notification 'bash .codex/hooks/tmux-agent-status.sh 🔴' ''
assert_hook_matcher "$d/.codex/hooks.json" Stop 'bash .codex/hooks/tmux-agent-status.sh ✅' ''
# An install from before this change (catch-all matcher, explicit 🔴 / ✅) is migrated; user hooks stay.
jq --arg slack "$SLACK_CMD" --arg bell "$OLD_BELL_CMD" --arg finished "$OLD_DONE_CMD" '
  .hooks.Notification = [
    {matcher: "", hooks: [{type: "command", command: $slack}]},
    {matcher: "", hooks: [{type: "command", command: $bell}]},
    {matcher: "custom", hooks: [{type: "command", command: "bash ./my-notify.sh"}]}]
  | .hooks.Stop |= (map(select(.hooks[0].command | contains("tmux-agent-status.sh") | not))
      + [{matcher: "", hooks: [{type: "command", command: $finished}]}])' "$settings" >"$settings.new" && mv "$settings.new" "$settings"
(cd "$d" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null 2>&1)
assert_hook_matcher "$settings" Notification "$SLACK_CMD" "$NOT_IDLE"
assert_hook_matcher "$settings" Notification "$TMUX_AUTO_CMD" "$NOT_IDLE"
assert_hook_matcher "$settings" Notification 'bash ./my-notify.sh' 'custom'
assert_hook_matcher "$settings" Stop "$TMUX_AUTO_CMD" ''
assert_hook_absent "$settings" Notification "$OLD_BELL_CMD"
assert_hook_absent "$settings" Stop "$OLD_DONE_CMD"
cp "$settings" "$TMP_DIR/settings.migrated"
(cd "$d" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null 2>&1)
cmp -s "$TMP_DIR/settings.migrated" "$settings" || { printf 'FAIL: migrated hooks changed on rerun\n' >&2; exit 1; }
# A matcher update never touches a group that also holds another hook.
jq --arg slack "$SLACK_CMD" '.hooks.Notification += [{matcher: "shared", hooks: [{type: "command", command: "bash ./other.sh"}, {type: "command", command: $slack}]}]' "$settings" >"$settings.new" && mv "$settings.new" "$settings"
(cd "$d" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" >/dev/null 2>&1)
jq -e '[.hooks.Notification[] | select(.matcher == "shared")] | length == 1' "$settings" >/dev/null \
  || { printf 'FAIL: a shared hook group was rewritten\n' >&2; exit 1; }

# End-of-install report: each outcome appears on the expected stream and Installation complete. stays last.
assert_last_line() { test "$(tail -n 1 "$1/stdout.log")" = 'Installation complete.' || { printf 'FAIL: completion is not the last line in %s\n' "$1" >&2; exit 1; }; }
report_case() { # name initial-file selection
  local dir; dir=$(fresh_project "report-$1")
  if [ -n "$2" ]; then cp "$2" "$dir/CLAUDE.md"; fi
  instr_install "$dir"; printf '%s' "$dir"
}
d=$(report_case created ''); assert_report "$d" stdout 'Agent instructions: created CLAUDE.md with the core-toolkit-for-claude block (no markers found).'; assert_last_line "$d"
assert_no_report "$d" stderr 'ACTION REQUIRED'
instr_install "$d"; assert_report "$d" stdout 'Agent instructions: CLAUDE.md already up to date; no changes made.'
d=$(report_case appended "$TMP_DIR/legacy.md"); assert_report "$d" stdout 'Agent instructions: appended the core-toolkit-for-claude block to the end of CLAUDE.md (no markers found).'
printf 'top\n%s\nstale\n%s\n' "$BEGIN_MARK" "$END_MARK" >"$TMP_DIR/stale.md"
d=$(report_case updated "$TMP_DIR/stale.md"); assert_report "$d" stdout 'Agent instructions: updated the core-toolkit-for-claude block in CLAUDE.md (markers found).'
assert_last_line "$d"
d=$(report_case inconsistent "$TMP_DIR/noend.md")
assert_report "$d" stderr 'ACTION REQUIRED: CLAUDE.md was NOT modified because the markers are inconsistent'
assert_report "$d" stderr 'Fix it manually'
assert_no_report "$d" stdout 'the core-toolkit-for-claude block'; assert_last_line "$d"
# The AGENTS.md symlink creation is reported too.
d=$(fresh_project report-codex); (cd "$d" && HOME="$TEST_HOME" bash "$TOOLKIT_ROOT/install.sh" 2>"$d/stderr.log" >"$d/stdout.log")
assert_report "$d" stdout 'Agent instructions: created AGENTS.md as a symlink to CLAUDE.md.'
# Missing components/CLAUDE.md: skipped with ACTION REQUIRED, exit code stays 0.
FAKE_TOOLKIT="$TMP_DIR/fake-toolkit"; mkdir -p "$FAKE_TOOLKIT/components"
cp "$TOOLKIT_ROOT/install.sh" "$FAKE_TOOLKIT/install.sh"
for item in "$TOOLKIT_ROOT"/components/*; do
  [ "$(basename "$item")" = CLAUDE.md ] || ln -s "$item" "$FAKE_TOOLKIT/components/$(basename "$item")"
done
d=$(fresh_project report-skipped)
(cd "$d" && HOME="$TEST_HOME" bash "$FAKE_TOOLKIT/install.sh" 2>"$d/stderr.log" >"$d/stdout.log")
assert_report "$d" stderr 'ACTION REQUIRED: skipped CLAUDE.md because components/CLAUDE.md was not found.'
test ! -e "$d/CLAUDE.md"; assert_last_line "$d"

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
