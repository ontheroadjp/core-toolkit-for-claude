#!/usr/bin/env bash
# Print workspace status while excluding symlinks recorded for this worktree session.
set -euo pipefail

WORKTREE_PATH_FRAGMENT='.claude/worktrees/'
CLAUDE_SESSION_PATHS=".claude/hooks/lib/session-paths.sh"
CODEX_SESSION_PATHS=".codex/hooks/lib/session-paths.sh"

die() {
    printf 'worktree-status.sh: %s\n' "$*" >&2
    exit 2
}

_SCRIPT="${BASH_SOURCE[0]}"
[ -L "$_SCRIPT" ] && _SCRIPT="$(readlink -f "$_SCRIPT")"

session_paths=""
if [[ -f "$CLAUDE_SESSION_PATHS" ]]; then
    session_paths="$CLAUDE_SESSION_PATHS"
elif [[ -f "$CODEX_SESSION_PATHS" ]]; then
    session_paths="$CODEX_SESSION_PATHS"
elif [[ -f "$(dirname "$_SCRIPT")/../hooks/lib/session-paths.sh" ]]; then
    session_paths="$(dirname "$_SCRIPT")/../hooks/lib/session-paths.sh"
fi

session_tmp_dir=""
if [[ -n "$session_paths" ]]; then
    session_tmp_dir="$(bash "$session_paths" session-tmp-dir 2>/dev/null || true)"
fi

# Resolve the target directory from ${SESSION_TMP_DIR}/work-dir.txt when present (issue #668).
target_dir="$(pwd -P)"
if [[ -n "$session_tmp_dir" ]]; then
    work_dir_file="${session_tmp_dir}/work-dir.txt"
    if [[ -e "$work_dir_file" || -L "$work_dir_file" ]]; then
        if [[ -L "$work_dir_file" || ! -f "$work_dir_file" ]]; then
            die "work-dir.txt must be a regular file: $work_dir_file"
        fi
        work_dir="$(cat "$work_dir_file")"
        case "$work_dir" in
            ''|*$'\n'*) die "work-dir.txt must contain a single directory path: $work_dir_file" ;;
        esac
        [[ -d "$work_dir" ]] || die "target directory in work-dir.txt not found: $work_dir"
        target_dir="$(cd "$work_dir" && pwd -P)"
    fi
fi

# Fall back to unfiltered `git status --porcelain` whenever not inside a managed worktree
# or when session-paths.sh / manifest is unavailable, so standalone /work and older installs
# are unaffected (issues #318, #668).
repo_root="$(git -C "$target_dir" rev-parse --show-toplevel)"
git_dir="$(git -C "$target_dir" rev-parse --git-dir)"
common_git_dir="$(git -C "$target_dir" rev-parse --git-common-dir)"
git_dir="$(cd "$target_dir" && cd "$git_dir" && pwd -P)"
common_git_dir="$(cd "$target_dir" && cd "$common_git_dir" && pwd -P)"
is_managed_worktree=no
if [[ "$git_dir" != "$common_git_dir" || "$repo_root" == *"$WORKTREE_PATH_FRAGMENT"* ]]; then
    is_managed_worktree=yes
fi

if [[ "$is_managed_worktree" != yes || -z "$session_tmp_dir" ]]; then
    git -C "$target_dir" status --porcelain
    exit 0
fi

manifest="${session_tmp_dir}/worktree-untracked-symlinks.txt"
if [[ ! -f "$manifest" ]]; then
    git -C "$target_dir" status --porcelain
    exit 0
fi

# Filter only untracked (??) and ignored (!!) entries — never tracked modifications — so
# real edits are never hidden even if a path overlaps with a manifest entry (issue #318).
is_recorded_symlink_status() {
    local entry=$1
    local status=${entry:0:2}
    local path=${entry:3}
    local recorded_path

    case "$status" in
        '??'|'!!') ;;
        *) return 1 ;;
    esac

    path=${path%/}

    while IFS= read -r recorded_path; do
        if [[ "$path" == "$recorded_path" || "$recorded_path" == "$path/"* ]]; then
            return 0
        fi
    done < "$manifest"

    return 1
}

while IFS= read -r -d '' entry; do
    if ! is_recorded_symlink_status "$entry"; then
        printf '%s\n' "$entry"
    fi
done < <(git -C "$target_dir" status --porcelain -z --ignored=matching)
