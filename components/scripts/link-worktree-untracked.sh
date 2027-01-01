#!/usr/bin/env bash
# Lazily symlink explicitly requested untracked or ignored paths into a worktree.
set -euo pipefail

CLAUDE_SESSION_PATHS=".claude/hooks/lib/session-paths.sh"
CODEX_SESSION_PATHS=".codex/hooks/lib/session-paths.sh"
MANIFEST_NAME='worktree-untracked-symlinks.txt'
SOURCE_NAME='worktree-untracked-source.txt'
# What a worker cannot do without. principles/ and playbooks/ are left out, because task.md continues
# without them (issue #719).
readonly REQUIRED_ASSETS=(
    commands/task.md commands/docs-sync.md
    templates/pr.md
    hooks/lib/session-paths.sh
    scripts/worktree-status.sh scripts/verify-session-approved.sh
    scripts/check-docs-sync-inputs.sh
)

usage() {
    echo "Usage: $0 prepare <source-working-tree> | link-toolkit | check-toolkit <claude|codex|agy>... | link <relative-path> | venv <relative-path> | unlink" >&2
    exit 1
}

die() {
    printf 'link-worktree-untracked.sh: %s\n' "$*" >&2
    exit 2
}

session_tmp_dir() {
    local script_path session_paths=""
    script_path="${BASH_SOURCE[0]}"
    [ -L "$script_path" ] && script_path="$(readlink -f "$script_path")"

    if [[ -f "$CLAUDE_SESSION_PATHS" ]]; then
        session_paths="$CLAUDE_SESSION_PATHS"
    elif [[ -f "$CODEX_SESSION_PATHS" ]]; then
        session_paths="$CODEX_SESSION_PATHS"
    elif [[ -f "$(dirname "$script_path")/../hooks/lib/session-paths.sh" ]]; then
        session_paths="$(dirname "$script_path")/../hooks/lib/session-paths.sh"
    else
        echo 'session-paths.sh is required for lazy worktree links' >&2
        exit 1
    fi

    bash "$session_paths" session-tmp-dir
}

# Refuse .git (holds worktree git-dir linkage), .claude (hosts EnterWorktree worktrees,
# so symlinking it creates a self-referential loop), and .claude/* (global .gitignore
# rules can report nested files individually) (PR #304).
reject_unsafe_path() {
    local relative_path=$1

    case "$relative_path" in
        ''|/*|.|..|../*|*/../*|*/..|.git|.git/*|.claude|.claude/*)
            echo "refusing unsafe worktree link path: $relative_path" >&2
            exit 1
            ;;
    esac
}

# Use `git status --porcelain -z --ignored=matching` (NUL-delimited, unescaped) rather
# than `git clean -ndx` so paths with spaces/special chars never mismatch due to quoting (PR #304).
is_linkable_source_path() {
    local source=$1 relative_path=$2 entry status reported_path

    while IFS= read -r -d '' entry; do
        status=${entry:0:2}
        reported_path=${entry:3}
        reported_path=${reported_path%/}

        case "$status" in
            '??'|'!!') ;;
            *) continue ;;
        esac

        if [[ "$relative_path" == "$reported_path" || "$relative_path" == "$reported_path/"* ]]; then
            return 0
        fi
    done < <(git -C "$source" status --porcelain -z --ignored=matching -- "$relative_path")

    return 1
}

append_manifest_path() {
    local manifest=$1 relative_path=$2

    if ! grep -qxF -- "$relative_path" "$manifest"; then
        printf '%s\n' "$relative_path" >> "$manifest"
    fi
}

# check_toolkit_dir <source> <.claude|.codex> <agents that use the other directory>
# Reports on stderr why assets are missing from the current directory; never changes a file.
check_toolkit_dir() {
    local source=$1 dir=$2 other_agents=$3 asset file toolkit_root
    local missing=() missing_in_source=() tracked=()

    # -e follows links, so a dangling link counts as missing.
    for asset in "${REQUIRED_ASSETS[@]}"; do
        [[ -e "$dir/$asset" ]] || missing+=("$dir/$asset")
        [[ -e "$source/$dir/$asset" ]] || missing_in_source+=("$dir/$asset")
    done
    [[ "${#missing[@]}" -gt 0 ]] || return 0

    {
        printf 'toolkit assets are missing in %s:\n' "$PWD"
        printf '  %s\n' "${missing[@]}"
        if [[ "${#missing_in_source[@]}" -gt 0 ]]; then
            toolkit_root="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../.." && pwd -P)"
            printf 'Cause: the installation in %s lacks:\n' "$source"
            printf '  %s\n' "${missing_in_source[@]}"
            printf 'Fix: run %s/install.sh from the root of %s.\n' "$toolkit_root" "$source"
        fi
        if [[ -e "$dir" && ! -L "$dir" ]]; then
            while IFS= read -r -d '' file; do
                tracked+=("$file")
            done < <(git ls-files -z -- "$dir")
            printf 'Cause: %s is a real directory here, so link-toolkit kept it and did not link the toolkit.\n' "$dir"
            if [[ "${#tracked[@]}" -gt 0 ]]; then
                printf 'Git created it for these tracked files:\n'
                printf '  %s\n' "${tracked[@]}"
                printf 'Fix: move them out of %s on main and start again, or' "$dir"
            else
                printf 'Fix: remove it if it is not needed and run link-toolkit again, or'
            fi
            printf ' use a container worker that does not need %s (--agent %s).\n' "$dir" "$other_agents"
        elif [[ ! -L "$dir" && -e "$source/$dir" ]]; then
            printf 'Cause: %s is not linked. Fix: run link-toolkit first.\n' "$dir"
        fi
    } >&2
    return 1
}

if [[ "$#" -lt 1 ]]; then
    usage
fi

tmp_dir="$(session_tmp_dir)"
manifest="${tmp_dir}/${MANIFEST_NAME}"
source_file="${tmp_dir}/${SOURCE_NAME}"

# Resolve the target directory from ${SESSION_TMP_DIR}/work-dir.txt when present (issue #668).
target_dir="$(pwd -P)"
work_dir_file="${tmp_dir}/work-dir.txt"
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

case "$1" in
    prepare)
        [[ "$#" -eq 2 ]] || usage
        source_dir="$(cd "$2" && pwd)"
        git -C "$source_dir" rev-parse --show-toplevel >/dev/null
        mkdir -p "$tmp_dir"

        if [[ -f "$source_file" ]] && [[ "$(<"$source_file")" != "$source_dir" ]]; then
            echo 'lazy worktree linker is already prepared for another source' >&2
            exit 1
        fi

        printf '%s\n' "$source_dir" > "$source_file"
        touch "$manifest"
        ;;
    link-toolkit)
        [[ "$#" -eq 1 ]] || usage
        if [[ ! -f "$source_file" ]]; then
            echo 'lazy worktree linker is not prepared for this session' >&2
            exit 1
        fi
        source_dir="$(<"$source_file")"
        case "$target_dir" in
            "${source_dir}/.claude"|"${source_dir}/.claude/"*)
                echo 'refusing link-toolkit inside source .claude directory' >&2
                exit 1
                ;;
        esac
        cd "$target_dir"
        for toolkit_dir in .claude .codex .toolkit; do
            [[ -e "${source_dir}/${toolkit_dir}" ]] || continue
            if [[ -L "$toolkit_dir" ]]; then
                if [[ "$(readlink "$toolkit_dir")" != "${source_dir}/${toolkit_dir}" ]]; then
                    echo "refusing existing symlink with another target: $toolkit_dir" >&2
                    exit 1
                fi
            elif [[ -e "$toolkit_dir" ]]; then
                # Keep tracked/existing real directories intact without overwriting them.
                continue
            else
                ln -s "${source_dir}/${toolkit_dir}" "$toolkit_dir"
            fi
            append_manifest_path "$manifest" "$toolkit_dir"
        done
        ;;
    # link-toolkit keeps an existing directory and still succeeds, so whether the agents find their
    # toolkit is checked separately, before a worker starts (issue #719).
    check-toolkit)
        shift
        [[ "$#" -ge 1 ]] || usage
        needs_claude=no
        needs_codex=no
        for agent in "$@"; do
            case "$agent" in
                claude) needs_claude=yes ;;
                codex|agy) needs_codex=yes ;; # agy shares the directory of Codex CLI
                *) die "unknown agent: $agent (use claude, codex or agy)" ;;
            esac
        done
        if [[ ! -f "$source_file" ]]; then
            echo 'lazy worktree linker is not prepared for this session' >&2
            exit 1
        fi
        source_dir="$(<"$source_file")"
        toolkit_script="$(readlink -f "${BASH_SOURCE[0]}")"
        cd "$target_dir"
        result=0
        # Installed scripts update before users rerun the installer (#802).
        if [[ ! -e "$source_dir/.toolkit" && ! -L "$source_dir/.toolkit" ]]; then
            echo "Warning: .toolkit is missing; rerun install.sh in $source_dir." >&2
        elif [[ ! -L .toolkit || ! -L "$source_dir/.toolkit" ||
              "$(readlink .toolkit)" != "$source_dir/.toolkit" ||
              ! .toolkit/scripts/link-worktree-untracked.sh -ef "$toolkit_script" ]]; then
            echo "Invalid .toolkit link. Run install.sh in $source_dir and link-toolkit again." >&2
            result=1
        elif [[ ! -r .toolkit/commands/task.md ]]; then
            echo 'Missing or unreadable .toolkit/commands/task.md' >&2
            result=1
        fi
        [[ "$needs_claude" = no ]] || check_toolkit_dir "$source_dir" .claude 'codex or agy' || result=1
        [[ "$needs_codex" = no ]] || check_toolkit_dir "$source_dir" .codex claude || result=1
        exit "$result"
        ;;
    link)
        [[ "$#" -eq 2 ]] || usage
        relative_path=${2%/}
        reject_unsafe_path "$relative_path"
        cd "$target_dir"

        if [[ ! -f "$source_file" ]]; then
            echo 'lazy worktree linker is not prepared for this session' >&2
            exit 1
        fi

        source_dir="$(<"$source_file")"
        if ! is_linkable_source_path "$source_dir" "$relative_path"; then
            echo "refusing path that is not untracked or ignored in source: $relative_path" >&2
            exit 1
        fi

        mkdir -p "$(dirname "$relative_path")"
        if [[ -L "$relative_path" ]]; then
            if [[ "$(readlink "$relative_path")" != "${source_dir}/${relative_path}" ]]; then
                echo "refusing existing symlink with another target: $relative_path" >&2
                exit 1
            fi
        elif [[ -e "$relative_path" ]]; then
            echo "refusing existing non-symlink path: $relative_path" >&2
            exit 1
        else
            ln -s "${source_dir}/${relative_path}" "$relative_path"
        fi

        # Record the real venv in the same manifest so worktree-status.sh excludes it uniformly.
        append_manifest_path "$manifest" "$relative_path"
        ;;
    # Build a per-worktree venv instead of symlinking because `pip install` mutates it and
    # symlink-sharing across parallel worktrees causes write conflicts (issue #374).
    venv)
        [[ "$#" -eq 2 ]] || usage
        relative_path=${2%/}
        reject_unsafe_path "$relative_path"
        cd "$target_dir"

        case "$(basename -- "$relative_path")" in
            venv|.venv) ;;
            *)
                echo "refusing venv build for non-venv path: $relative_path" >&2
                exit 1
                ;;
        esac

        if [[ -e "$relative_path" || -L "$relative_path" ]]; then
            echo "refusing existing path for venv build: $relative_path" >&2
            exit 1
        fi

        # Require .gitignore coverage so the new venv stays `!!` and `git add -A` never stages it;
        # trailing `/` is needed to match directory-only patterns (e.g. `.venv/`) before creation.
        if ! git check-ignore -q -- "${relative_path}/"; then
            echo "refusing venv build for path not covered by .gitignore: $relative_path" >&2
            exit 1
        fi

        mkdir -p "$tmp_dir"
        mkdir -p "$(dirname "$relative_path")"
        if command -v uv >/dev/null 2>&1; then
            uv venv "$relative_path"
        else
            python3 -m venv "$relative_path"
        fi

        # Record the real venv in the same manifest so worktree-status.sh excludes it uniformly.
        append_manifest_path "$manifest" "$relative_path"
        ;;
    unlink)
        [[ "$#" -eq 1 ]] || usage
        if [[ ! -f "$manifest" || ! -f "$source_file" ]]; then
            exit 0
        fi
        source_dir="$(<"$source_file")"
        cd "$target_dir"
        remaining_tmp="${manifest}.tmp.$$"
        : > "$remaining_tmp"
        while IFS= read -r recorded_path; do
            [[ -n "$recorded_path" ]] || continue
            if [[ -L "$recorded_path" && "$(readlink "$recorded_path")" == "${source_dir}/${recorded_path}" ]]; then
                rm -f -- "$recorded_path"
            elif [[ -e "$recorded_path" || -L "$recorded_path" ]]; then
                printf '%s\n' "$recorded_path" >> "$remaining_tmp"
            fi
        done < "$manifest"
        mv -f -- "$remaining_tmp" "$manifest"
        ;;
    *) usage ;;
esac
