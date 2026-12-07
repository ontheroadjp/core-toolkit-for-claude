#!/usr/bin/env bash
set -euo pipefail
# shellcheck disable=SC2016 # Claude expands CLAUDE_PROJECT_DIR when each hook runs.

TOOLKIT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || true)"

if [ -z "$PROJECT_ROOT" ] || [ "$(pwd -P)" != "$PROJECT_ROOT" ] || [ ! -e .git ]; then
  printf '%s\n' 'ERROR: Run install.sh from a Git repository root.' >&2
  exit 1
fi

link_directory() {
  local source_dir=$1 target_dir=$2 pattern=$3 source name
  mkdir -p "$target_dir"
  for source in "$source_dir"/$pattern; do
    [ -e "$source" ] || continue
    name="$(basename "$source")"
    ln -sfn "$source" "$target_dir/$name"
    printf '  %s -> %s\n' "$target_dir/$name" "$source"
  done
}

install_project_scripts() {
  local target=$1 name
  for name in link-worktree-untracked.sh rename-thread.sh show-token-usage.sh work-run-events.sh worktree-status.sh; do
    link_directory "$TOOLKIT_ROOT/components/scripts" "$target/scripts" "$name"
  done
}

is_obsolete_readme_link() {
  local link=$1 kind=$2 target
  [ -L "$link" ] || return 1
  target=$(readlink "$link")
  case "$target" in
    "$TOOLKIT_ROOT/$kind/README.md"|"$TOOLKIT_ROOT/components/$kind/README.md") return 0 ;;
    *) return 1 ;;
  esac
}

remove_claude_obsolete_readmes() {
  if is_obsolete_readme_link .claude/commands/README.md commands; then rm -f .claude/commands/README.md; fi
  if is_obsolete_readme_link .claude/skills/README.md skills; then rm -f .claude/skills/README.md; fi
  if is_obsolete_readme_link .claude/templates/README.md templates; then rm -f .claude/templates/README.md; fi
}

remove_codex_obsolete_readmes() {
  if is_obsolete_readme_link .codex/commands/README.md commands; then rm -f .codex/commands/README.md; fi
  if is_obsolete_readme_link .codex/skills/README.md skills; then rm -f .codex/skills/README.md; fi
  if is_obsolete_readme_link .codex/templates/README.md templates; then rm -f .codex/templates/README.md; fi
}

remove_hook_registrations() {
  local settings_file=$1 prefix=$2 current tmp
  [ -f "$settings_file" ] || return 0
  command -v jq >/dev/null 2>&1 || return 0
  current="$(cat "$settings_file")"; tmp="${settings_file}.tmp"
  printf '%s' "$current" | jq --arg prefix "$prefix" '.hooks |= with_entries(.value |= map(select([.hooks[]?.command | startswith($prefix)] | any | not)))' >"$tmp"
  mv "$tmp" "$settings_file"
}

add_hook() {
  local settings_file=$1 event=$2 matcher=$3 command=$4 current
  current="$(cat "$settings_file")"
  if printf '%s' "$current" | jq -e --arg event "$event" --arg command "$command" '[(.hooks[$event] // [])[] | .hooks[]?.command] | any(. == $command)' >/dev/null; then return; fi
  printf '%s' "$current" | jq --arg event "$event" --arg matcher "$matcher" --arg command "$command" '.hooks[$event] = ((.hooks[$event] // []) + [{"matcher": $matcher, "hooks": [{"type": "command", "command": $command}]}])' >"$settings_file"
}

configure_claude_hooks() {
  local settings_file="$PROJECT_ROOT/.claude/settings.local.json"
  command -v jq >/dev/null 2>&1 || { printf '%s\n' 'Warning: jq not found; skipped Claude hook registration.' >&2; return; }
  # Earlier installs registered hooks in the shared settings.json; drop only those to avoid double execution.
  # shellcheck disable=SC2016 # Match the literal $CLAUDE_PROJECT_DIR prefix earlier installs wrote.
  remove_hook_registrations "$PROJECT_ROOT/.claude/settings.json" 'bash "$CLAUDE_PROJECT_DIR/.claude/hooks/'
  [ -f "$settings_file" ] || printf '{}\n' >"$settings_file"
  add_hook "$settings_file" PreToolUse '' "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/auto-approve-readonly.sh\""
  add_hook "$settings_file" PreToolUse Bash "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/guard-destructive-cmd.sh\""
  add_hook "$settings_file" PreToolUse '' "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/tmux-agent-status.sh\" 🔵"
  add_hook "$settings_file" UserPromptSubmit '' "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/log-access-prompt.sh\""
  add_hook "$settings_file" UserPromptSubmit '' "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/tmux-agent-status.sh\" 🔵"
  add_hook "$settings_file" PostToolUse '' "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/log-access-tool.sh\""
  add_hook "$settings_file" PostToolUse '' "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/tmux-agent-status.sh\" 🔵"
  add_hook "$settings_file" Notification '' "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/notify-slack.sh\""
  add_hook "$settings_file" Notification '' "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/tmux-agent-status.sh\" 🔴"
  add_hook "$settings_file" Stop '' "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/log-token-usage.sh\""
  add_hook "$settings_file" Stop '' "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/log-access-stop.sh\""
  add_hook "$settings_file" Stop '' "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/cleanup-session.sh\""
  add_hook "$settings_file" Stop '' "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/notify-slack.sh\""
  add_hook "$settings_file" Stop '' "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/tmux-agent-status.sh\" ✅"
}

configure_codex_hooks() {
  local settings_file="$PROJECT_ROOT/.codex/hooks.json"
  command -v jq >/dev/null 2>&1 || { printf '%s\n' 'Warning: jq not found; skipped Codex hook registration.' >&2; return; }
  [ -f "$settings_file" ] || printf '{}\n' >"$settings_file"
  add_hook "$settings_file" PermissionRequest '' 'bash .codex/hooks/auto-approve-readonly.sh'
  add_hook "$settings_file" PreToolUse Bash 'bash .codex/hooks/guard-destructive-cmd.sh'
  add_hook "$settings_file" PreToolUse '' 'bash .codex/hooks/tmux-agent-status.sh 🔵'
  add_hook "$settings_file" UserPromptSubmit '' 'bash .codex/hooks/log-access-prompt.sh'
  add_hook "$settings_file" UserPromptSubmit '' 'bash .codex/hooks/tmux-agent-status.sh 🔵'
  add_hook "$settings_file" PostToolUse '' 'bash .codex/hooks/log-access-tool.sh'
  add_hook "$settings_file" PostToolUse '' 'bash .codex/hooks/tmux-agent-status.sh 🔵'
  add_hook "$settings_file" Notification '' 'bash .codex/hooks/notify-slack.sh'
  add_hook "$settings_file" Notification '' 'bash .codex/hooks/tmux-agent-status.sh 🔴'
  add_hook "$settings_file" Stop '' 'bash .codex/hooks/log-token-usage.sh'
  add_hook "$settings_file" Stop '' 'bash .codex/hooks/log-access-stop.sh'
  add_hook "$settings_file" Stop '' 'bash .codex/hooks/cleanup-session.sh'
  add_hook "$settings_file" Stop '' 'bash .codex/hooks/notify-slack.sh'
  add_hook "$settings_file" Stop '' 'bash .codex/hooks/tmux-agent-status.sh ✅'
}

ensure_gitignore_entries() {
  local agent_dir=$1 settings_name=$2 gitignore="$PROJECT_ROOT/.gitignore" marker='# core-toolkit-for-claude (install.sh)' path entry
  for path in "$agent_dir/commands" "$agent_dir/hooks" "$agent_dir/scripts" "$agent_dir/skills" "$agent_dir/templates" "$agent_dir/$settings_name"; do
    entry="$path"
    [ -d "$PROJECT_ROOT/$path" ] && entry="$path/"
    # Skip exact duplicates and paths an existing rule already ignores.
    if [ -f "$gitignore" ] && grep -qxF "$entry" "$gitignore"; then continue; fi
    if git -C "$PROJECT_ROOT" check-ignore -q "$path"; then continue; fi
    if [ -s "$gitignore" ] && [ -n "$(tail -c 1 "$gitignore")" ]; then printf '\n' >>"$gitignore"; fi
    if [ ! -f "$gitignore" ] || ! grep -qxF "$marker" "$gitignore"; then printf '%s\n' "$marker" >>"$gitignore"; fi
    printf '%s\n' "$entry" >>"$gitignore"
    printf '  Added to .gitignore: %s\n' "$entry"
  done
}

ensure_agent_instructions() {
  local file_name=$1 target="$PROJECT_ROOT/$1" source="$TOOLKIT_ROOT/components/CLAUDE.md" tmp state existed=no
  local begin='<!-- BEGIN core-toolkit-for-claude (install.sh) -->' end='<!-- END core-toolkit-for-claude (install.sh) -->'
  # Each return path reports its own outcome (no state is kept); callers run this last so the report is the final output.
  [ -f "$source" ] || {
    printf 'Warning: %s not found; skipped %s.\n' "$source" "$file_name" >&2
    printf 'ACTION REQUIRED: skipped %s because components/CLAUDE.md was not found.\n' "$file_name" >&2
    return
  }
  # Classify the managed markers (CR and trailing whitespace tolerated):
  # "none" = not installed, "ok" = exactly one BEGIN followed by one END, otherwise malformed.
  state=none
  if [ -f "$target" ]; then
    existed=yes
    state="$(awk -v begin="$begin" -v end="$end" '
      { sub(/[ \t\r]+$/, "") }
      $0 == begin { nb++; if (!bl) bl = NR }
      $0 == end { ne++; if (!el) el = NR }
      END {
        if (nb == 0 && ne == 0) print "none"
        else if (nb == 1 && ne == 1 && bl < el) print "ok"
        else printf "malformed: BEGIN=%d END=%d%s\n", nb, ne, (bl && el && el < bl) ? " (END before BEGIN)" : ""
      }
    ' "$target")"
  fi
  case "$state" in
    malformed*)
      printf 'Warning: %s has inconsistent core-toolkit-for-claude markers (%s); left untouched. Fix it manually so it has exactly one BEGIN and one END (in that order), then re-run install.sh.\n' "$target" "${state#malformed: }" >&2
      printf 'ACTION REQUIRED: %s was NOT modified because the markers are inconsistent (%s). Fix it manually so it has exactly one BEGIN and one END (in that order), then re-run install.sh.\n' "$file_name" "${state#malformed: }" >&2
      return ;;
  esac
  tmp="$(mktemp)"
  if [ "$state" = ok ]; then
    # Replace only the managed block, keeping everything around it.
    awk -v begin="$begin" -v end="$end" -v src="$source" '
      { key = $0; sub(/[ \t\r]+$/, "", key) }
      key == begin { print begin; while ((getline line < src) > 0) print line; skipping = 1; next }
      skipping && key == end { skipping = 0; print end; next }
      !skipping { print }
    ' "$target" >"$tmp"
  else
    if [ -s "$target" ]; then cat "$target" >"$tmp"; [ -z "$(tail -c 1 "$target")" ] || printf '\n' >>"$tmp"; printf '\n' >>"$tmp"; fi
    { printf '%s\n' "$begin"; cat "$source"; printf '%s\n' "$end"; } >>"$tmp"
  fi
  if [ -f "$target" ] && cmp -s "$tmp" "$target"; then
    rm -f "$tmp"
    printf 'Agent instructions: %s already up to date; no changes made.\n' "$file_name"
    return
  fi
  # Write in place (not mv) so a symlinked CLAUDE.md/AGENTS.md keeps pointing at its target.
  cat "$tmp" >"$target"
  rm -f "$tmp"
  case "$state" in
    ok) printf 'Agent instructions: updated the core-toolkit-for-claude block in %s (markers found).\n' "$file_name" ;;
    *) if [ "$existed" = yes ]; then
         printf 'Agent instructions: appended the core-toolkit-for-claude block to the end of %s (no markers found).\n' "$file_name"
       else
         printf 'Agent instructions: created %s with the core-toolkit-for-claude block (no markers found).\n' "$file_name"
       fi ;;
  esac
}

install_claude() {
  local target="$PROJECT_ROOT/.claude"
  remove_claude_obsolete_readmes
  link_directory "$TOOLKIT_ROOT/components/commands" "$target/commands" '*.md'
  link_directory "$TOOLKIT_ROOT/components/hooks" "$target/hooks" '*.sh'
  link_directory "$TOOLKIT_ROOT/components/hooks/lib" "$target/hooks/lib" '*.sh'
  install_project_scripts "$target"
  link_directory "$TOOLKIT_ROOT/components/skills" "$target/skills" '*'
  link_directory "$TOOLKIT_ROOT/components/templates" "$target/templates" '*.md'
  ensure_gitignore_entries .claude settings.local.json
  configure_claude_hooks
  ensure_agent_instructions CLAUDE.md
}

install_codex() {
  local target="$PROJECT_ROOT/.codex"
  remove_codex_obsolete_readmes
  link_directory "$TOOLKIT_ROOT/components/commands" "$target/commands" '*.md'
  link_directory "$TOOLKIT_ROOT/components/hooks" "$target/hooks" '*.sh'
  link_directory "$TOOLKIT_ROOT/components/hooks/lib" "$target/hooks/lib" '*.sh'
  install_project_scripts "$target"
  link_directory "$TOOLKIT_ROOT/components/skills" "$target/skills" '*'
  link_directory "$TOOLKIT_ROOT/components/templates" "$target/templates" '*.md'
  ensure_gitignore_entries .codex hooks.json
  configure_codex_hooks
  ensure_agent_instructions AGENTS.md
}

printf '%s\n' 'Select an agent to install:' '  1) Claude Code' '  2) Codex CLI'
read -r -p 'Selection: ' selection
case "$selection" in
  1) install_claude ;;
  2) install_codex ;;
  *) printf '%s\n' 'ERROR: Choose 1 or 2.' >&2; exit 1 ;;
esac
printf '%s\n' 'Installation complete.'
