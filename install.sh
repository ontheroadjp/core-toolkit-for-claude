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
  for name in link-worktree-untracked.sh verify-session-approved.sh check-delivery-snapshot.sh check-docs-sync-inputs.sh worktree-status.sh container-worker.sh merge-pr.sh list-backlog.sh pending-log.sh implementation-history.py; do
    link_directory "$TOOLKIT_ROOT/components/scripts" "$target/scripts" "$name"
  done
}

# Remove dangling symlinks that point into this toolkit. Symlinks to anywhere else,
# valid symlinks and regular files are never touched. Only direct children are scanned.
remove_broken_toolkit_links() {
  local dir=$1 link target
  [ -d "$dir" ] || return 0
  while IFS= read -r -d '' link; do
    [ -e "$link" ] && continue
    target=$(readlink "$link")
    case "$target" in
      "$TOOLKIT_ROOT"/*)
        rm -f "$link"
        printf '  Removed broken symlink: %s -> %s\n' "$link" "$target" ;;
    esac
  done < <(find "$dir" -mindepth 1 -maxdepth 1 -type l -print0)
}

remove_broken_toolkit_links_in() {
  local agent_dir=$1 name
  for name in commands hooks hooks/lib scripts skills templates playbooks principles; do
    remove_broken_toolkit_links "$agent_dir/$name"
  done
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
  local settings_file=$1 event=$2 matcher=$3 command=$4 current updated
  current="$(cat "$settings_file")"
  if printf '%s' "$current" | jq -e --arg event "$event" --arg command "$command" '[(.hooks[$event] // [])[] | .hooks[]?.command] | any(. == $command)' >/dev/null; then
    # Already registered: only bring the matcher up to date. Groups that also hold other hooks are left alone.
    updated="$(printf '%s' "$current" | jq --arg event "$event" --arg matcher "$matcher" --arg command "$command" \
      '.hooks[$event] |= map(if (.hooks | length) == 1 and .hooks[0].command == $command then .matcher = $matcher else . end)')"
    [ "$updated" = "$(printf '%s' "$current" | jq .)" ] || printf '%s\n' "$updated" >"$settings_file"
    return
  fi
  printf '%s' "$current" | jq --arg event "$event" --arg matcher "$matcher" --arg command "$command" '.hooks[$event] = ((.hooks[$event] // []) + [{"matcher": $matcher, "hooks": [{"type": "command", "command": $command}]}])' >"$settings_file"
}

# Drop one obsolete registration (exact event + command) that earlier installs wrote, and any group it leaves empty.
remove_hook() {
  local settings_file=$1 event=$2 command=$3 current updated
  current="$(cat "$settings_file")"
  updated="$(printf '%s' "$current" | jq --arg event "$event" --arg command "$command" \
    'if .hooks[$event] then .hooks[$event] |= (map(.hooks |= map(select(.command != $command))) | map(select((.hooks | length) > 0))) else . end')"
  [ "$updated" = "$(printf '%s' "$current" | jq .)" ] || printf '%s\n' "$updated" >"$settings_file"
}

# Drop registrations whose hook script no longer exists (e.g. hooks the toolkit stopped shipping).
# $2 is an ERE whose first capture group is the script path relative to PROJECT_ROOT; other commands are left alone.
prune_stale_hooks() {
  local settings_file=$1 pattern=$2 command script stale='[]' tmp="${1}.tmp"
  [ -f "$settings_file" ] || return 0
  while IFS= read -r command; do
    if [[ "$command" =~ $pattern ]]; then
      script="${BASH_REMATCH[1]}"
      [ -e "$PROJECT_ROOT/$script" ] && continue
      stale="$(printf '%s' "$stale" | jq -c --arg c "$command" '. + [$c]')"
      printf '  Removed stale hook registration: %s\n' "$command"
    fi
  done < <(jq -r '(.hooks // {})[] | .[] | .hooks[]?.command // empty' "$settings_file")
  [ "$stale" = '[]' ] && return 0
  jq --argjson stale "$stale" '.hooks |= with_entries(.value |= (map(.hooks |= map(select(.command as $c | $stale | index($c) | not))) | map(select((.hooks | length) > 0))))' "$settings_file" >"$tmp"
  mv "$tmp" "$settings_file"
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
  add_hook "$settings_file" UserPromptSubmit '' "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/tmux-agent-status.sh\" 🔵"
  add_hook "$settings_file" PostToolUse '' "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/tmux-agent-status.sh\" 🔵"
  # idle_prompt fires ~60s after Stop; excluding it by matcher avoids a duplicate Slack message and a ✅ -> 🔴 overwrite.
  local not_idle='^(?!idle_prompt$).*'
  add_hook "$settings_file" Notification "$not_idle" "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/notify-slack.sh\""
  add_hook "$settings_file" Notification "$not_idle" "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/tmux-agent-status.sh\" auto"
  remove_hook "$settings_file" Notification "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/tmux-agent-status.sh\" 🔴"
  add_hook "$settings_file" Stop '' "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/cleanup-session.sh\""
  add_hook "$settings_file" Stop '' "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/notify-slack.sh\""
  add_hook "$settings_file" Stop '' "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/tmux-agent-status.sh\" auto"
  remove_hook "$settings_file" Stop "bash \"\$CLAUDE_PROJECT_DIR/.claude/hooks/tmux-agent-status.sh\" ✅"
  # shellcheck disable=SC2016 # Match the literal $CLAUDE_PROJECT_DIR the registrations contain.
  prune_stale_hooks "$settings_file" '^bash "\$CLAUDE_PROJECT_DIR/(\.claude/hooks/[^"]+\.sh)"'
}

configure_codex_hooks() {
  local settings_file="$PROJECT_ROOT/.codex/hooks.json"
  command -v jq >/dev/null 2>&1 || { printf '%s\n' 'Warning: jq not found; skipped Codex hook registration.' >&2; return; }
  [ -f "$settings_file" ] || printf '{}\n' >"$settings_file"
  add_hook "$settings_file" PermissionRequest '' 'bash .codex/hooks/auto-approve-readonly.sh'
  add_hook "$settings_file" PreToolUse Bash 'bash .codex/hooks/guard-destructive-cmd.sh'
  add_hook "$settings_file" PreToolUse '' 'bash .codex/hooks/tmux-agent-status.sh 🔵'
  add_hook "$settings_file" UserPromptSubmit '' 'bash .codex/hooks/tmux-agent-status.sh 🔵'
  add_hook "$settings_file" PostToolUse '' 'bash .codex/hooks/tmux-agent-status.sh 🔵'
  add_hook "$settings_file" Notification '' 'bash .codex/hooks/notify-slack.sh'
  add_hook "$settings_file" Notification '' 'bash .codex/hooks/tmux-agent-status.sh 🔴'
  add_hook "$settings_file" Stop '' 'bash .codex/hooks/cleanup-session.sh'
  add_hook "$settings_file" Stop '' 'bash .codex/hooks/notify-slack.sh'
  add_hook "$settings_file" Stop '' 'bash .codex/hooks/tmux-agent-status.sh ✅'
  prune_stale_hooks "$settings_file" '^bash (\.codex/hooks/[^ ]+\.sh)'
}

ensure_gitignore_entries() {
  local agent_dir=$1 settings_name=$2 gitignore="$PROJECT_ROOT/.gitignore" marker='# core-toolkit-for-claude (install.sh)' path entry
  for path in .toolkit "$agent_dir/commands" "$agent_dir/hooks" "$agent_dir/scripts" "$agent_dir/skills" "$agent_dir/templates" "$agent_dir/playbooks" "$agent_dir/principles" "$agent_dir/$settings_name"; do
    entry="$path"
    # A trailing slash excludes real directories only (#802).
    [ "$path" != .toolkit ] && [ -d "$PROJECT_ROOT/$path" ] && entry="$path/"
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
  local file_name=$1 target="$PROJECT_ROOT/$1" source="$TOOLKIT_ROOT/components/AGENTS.md" tmp state existed=no
  local begin='<!-- BEGIN core-toolkit-for-claude (install.sh) -->' end='<!-- END core-toolkit-for-claude (install.sh) -->'
  # Each return path reports its own outcome (no state is kept); callers run this last so the report is the final output.
  [ -f "$source" ] || {
    printf 'Warning: %s not found; skipped %s.\n' "$source" "$file_name" >&2
    printf 'ACTION REQUIRED: skipped %s because components/AGENTS.md was not found.\n' "$file_name" >&2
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

migrate_claude_md_to_agents_md() {
  local agents="$PROJECT_ROOT/AGENTS.md" claude="$PROJECT_ROOT/CLAUDE.md"
  local begin='<!-- BEGIN core-toolkit-for-claude (install.sh) -->'
  [ -f "$TOOLKIT_ROOT/components/AGENTS.md" ] || return 0
  # Previous toolkit versions wrote the managed block into CLAUDE.md and linked AGENTS.md -> CLAUDE.md.
  # Promote that setup into a single regular AGENTS.md so Claude Code (v2.1.277+, claude-md-or-agents-md)
  # reads AGENTS.md without being shadowed by CLAUDE.md.
  if [ -L "$agents" ] && [ "$(readlink "$agents")" = CLAUDE.md ]; then
    if [ -f "$claude" ] && [ ! -L "$claude" ]; then
      rm -f "$agents"
      mv "$claude" "$agents"
      printf 'Agent instructions: migrated CLAUDE.md and AGENTS.md symlink into AGENTS.md.\n'
    elif [ ! -e "$claude" ]; then
      rm -f "$agents"
      printf 'Agent instructions: removed dangling AGENTS.md -> CLAUDE.md symlink.\n'
    fi
    return 0
  fi
  if [ ! -e "$agents" ] && [ ! -L "$agents" ] && [ -f "$claude" ] && [ ! -L "$claude" ]; then
    if grep -qF "$begin" "$claude"; then
      mv "$claude" "$agents"
      printf 'Agent instructions: migrated managed CLAUDE.md to AGENTS.md.\n'
    fi
  fi
}

warn_if_claude_md_shadows_agents_md() {
  local claude="$PROJECT_ROOT/CLAUDE.md"
  # Claude Code prioritizes CLAUDE.md over AGENTS.md by default (claude-md-or-agents-md).
  # Skip warning when CLAUDE.md intentionally delegates to AGENTS.md via symlink or @AGENTS.md import.
  if [ ! -e "$claude" ] && [ ! -L "$claude" ]; then
    return 0
  fi
  if [ -L "$claude" ] && [ "$(readlink "$claude")" = AGENTS.md ]; then
    return 0
  fi
  if [ -f "$claude" ] && grep -qF '@AGENTS.md' "$claude"; then
    return 0
  fi
  printf 'ACTION REQUIRED: CLAUDE.md still exists alongside AGENTS.md. Claude Code prioritizes CLAUDE.md and ignores AGENTS.md by default; merge its content into AGENTS.md and remove CLAUDE.md (or import @AGENTS.md from CLAUDE.md).\n' >&2
}

install_claude() {
  local target="$PROJECT_ROOT/.claude"
  remove_broken_toolkit_links_in "$target"
  link_directory "$TOOLKIT_ROOT/components/commands" "$target/commands" '*.md'
  link_directory "$TOOLKIT_ROOT/components/hooks" "$target/hooks" '*.sh'
  link_directory "$TOOLKIT_ROOT/components/hooks/lib" "$target/hooks/lib" '*.sh'
  install_project_scripts "$target"
  link_directory "$TOOLKIT_ROOT/components/skills" "$target/skills" '*'
  link_directory "$TOOLKIT_ROOT/components/templates" "$target/templates" '*.md'
  link_directory "$TOOLKIT_ROOT/components/playbooks" "$target/playbooks" '*.md'
  link_directory "$TOOLKIT_ROOT/components/principles" "$target/principles" '*.md'
  ensure_gitignore_entries .claude settings.local.json
  configure_claude_hooks
}

install_codex() {
  local target="$PROJECT_ROOT/.codex"
  remove_broken_toolkit_links_in "$target"
  link_directory "$TOOLKIT_ROOT/components/commands" "$target/commands" '*.md'
  link_directory "$TOOLKIT_ROOT/components/hooks" "$target/hooks" '*.sh'
  link_directory "$TOOLKIT_ROOT/components/hooks/lib" "$target/hooks/lib" '*.sh'
  install_project_scripts "$target"
  link_directory "$TOOLKIT_ROOT/components/skills" "$target/skills" '*'
  link_directory "$TOOLKIT_ROOT/components/templates" "$target/templates" '*.md'
  link_directory "$TOOLKIT_ROOT/components/playbooks" "$target/playbooks" '*.md'
  link_directory "$TOOLKIT_ROOT/components/principles" "$target/principles" '*.md'
  ensure_gitignore_entries .codex hooks.json
  configure_codex_hooks
}

if [[ -e .toolkit || -L .toolkit ]]; then
  if [[ ! -L .toolkit || ! .toolkit -ef "$TOOLKIT_ROOT/components" ]]; then
    printf 'ERROR: .toolkit conflicts with %s/components\n' "$TOOLKIT_ROOT" >&2
    exit 1
  fi
fi

gate_path="$(bash "$TOOLKIT_ROOT/components/scripts/merge-pr.sh" --inspect-workflows)"
if [ -z "$gate_path" ]; then
  mkdir -p .github/workflows
  # Never replace an existing file, even a workflow with another trigger.
  (set -C; cat "$TOOLKIT_ROOT/components/templates/ci-gate.yml" > .github/workflows/ci-gate.yml)
  printf 'Created .github/workflows/ci-gate.yml\n'
fi

if [[ ! -L .toolkit ]]; then
  ln -s "$TOOLKIT_ROOT/components" .toolkit
fi
install_claude
install_codex
# Run last so the instruction report is the final output before the completion line.
migrate_claude_md_to_agents_md
ensure_agent_instructions AGENTS.md
warn_if_claude_md_shadows_agents_md
printf '%s\n' 'Installation complete.'
