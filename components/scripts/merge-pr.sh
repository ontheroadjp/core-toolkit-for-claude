#!/usr/bin/env bash
# Shared CI wait, squash merge, local main sync and branch cleanup for /review-merge and
# /concept-maker (issue #599). Approval is the caller's job: this script never judges it.
#
# Usage: merge-pr.sh --pr <PR URL> --head <full SHA> [--merge-commit]
#                    [--wait-seconds N] [--register-seconds N] [--poll-seconds N]
#
# Output (key=value lines on stdout) and exit code:
#   status=merged     0   ci=, merge_commit=, local_main=synced|fetched|unsynced,
#                         branch_cleanup=deleted|kept: <reason>
#   status=ci_failed  3   reason= names the failed checks
#   status=stopped    4   not merged; reason=
#   status=pending    5   checks still running when --wait-seconds ran out; run again
#   status=unconfirmed 6  the merge may have completed but its result is unreadable; run again
#   (usage error)     2   message on stderr
# Callers treat missing output as stopped.
#
# Run the copy extracted from the toolkit's origin/main (see commands/review-merge.md), so
# a change under delivery cannot rewrite its own merge conditions. Keep it self-contained.
set -euo pipefail

readonly CONFIRM_ATTEMPTS=4

usage() {
    printf 'merge-pr.sh: %s\n' "$*" >&2
    exit 2
}

finish() { # <exit code> <status> [key=value...]
    local code=$1
    printf 'status=%s\nhead=%s\n' "$2" "$head"
    shift 2
    [ $# -eq 0 ] || printf '%s\n' "$@"
    exit "$code"
}
stopped() { finish 4 stopped "reason=$1"; }

# Also used by install.sh. Read only workflow data, never code from the PR.
# BaseLoader preserves "on" as a string, including in unquoted GitHub YAML.
inspect_workflows() {
    python3 -I - "$1" <<'PY'
from pathlib import Path
import subprocess
import sys
import yaml

ref = sys.argv[1]
directory = Path(".github/workflows")
if ref:
    paths = subprocess.check_output(
        ["git", "ls-tree", "-z", "--name-only", ref, "--", str(directory) + "/"]
    ).decode().strip("\0").split("\0")
    files = [Path(path) for path in paths]
else:
    files = list(directory.iterdir()) if directory.exists() else []

gate = None
for path in files:
    if path.suffix.lower() not in (".yml", ".yaml"):
        continue
    data = subprocess.check_output(["git", "show", f"{ref}:{path}"]) if ref else path.read_bytes()
    workflow = yaml.load(data, Loader=yaml.BaseLoader)
    events = workflow["on"]
    if isinstance(events, str):
        events = [events]
    jobs = workflow["jobs"]
    if "pull_request_target" in events:
        sys.exit(f"{path}: review pull_request_target separately before installing ci-gate")
    if "pull_request" not in events:
        if "ci-gate" in jobs:
            sys.exit(f"{path}: ci-gate must run on pull_request")
        continue
    if gate or "ci-gate" not in jobs:
        sys.exit(f"{path}: consolidate PR jobs in one workflow and register all jobs in ci-gate.needs")
    job = jobs["ci-gate"]
    needs = job.get("needs", [])
    if isinstance(needs, str):
        needs = [needs]
    if job.get("name", "ci-gate") != "ci-gate" or set(needs) != set(jobs) - {"ci-gate"}:
        sys.exit(f"{path}: name the gate ci-gate and register all other jobs in ci-gate.needs")
    gate = path
if gate:
    print(gate)
PY
}

if [ "$#" -eq 1 ] && [ "$1" = --inspect-workflows ]; then
    inspect_workflows ''
    exit
fi

pr='' head='' use_merge_commit=no
# The default wait stays under the 10-minute limit agents have on one foreground command.
wait_seconds=540 register_seconds=180 poll_seconds=15
while [ $# -gt 0 ]; do
    case "$1" in
        --merge-commit)
            use_merge_commit=yes
            shift
            ;;
        --pr|--head|--wait-seconds|--register-seconds|--poll-seconds)
            [ $# -ge 2 ] || usage "missing value or unknown option: $1"
            case "$1" in
                --pr) pr=$2 ;;
                --head) head=$2 ;;
                --wait-seconds) wait_seconds=$2 ;;
                --register-seconds) register_seconds=$2 ;;
                --poll-seconds) poll_seconds=$2 ;;
            esac
            shift 2
            ;;
        *) usage "missing value or unknown option: $1" ;;
    esac
done
[[ "$pr" =~ ^https://[^/]+/[^/]+/[^/]+/pull/[1-9][0-9]*$ ]] || usage '--pr needs a full PR URL'
[[ "$head" =~ ^([0-9a-f]{40}|[0-9a-f]{64})$ ]] || usage '--head needs a full commit SHA'
for number in "$wait_seconds" "$register_seconds" "$poll_seconds"; do
    [[ "$number" =~ ^[0-9]+$ ]] || usage 'wait options need whole seconds'
done
# Resolve the target directory from ${SESSION_TMP_DIR}/work-dir.txt when present (issue #668).
# merge-pr.sh is often extracted to a temp file from origin/main, so check installed project
# paths first and fall back to the script's own sibling path when available.
resolve_target_dir() {
    local script_path session_paths="" session_tmp work_dir_file work_dir
    script_path="${BASH_SOURCE[0]}"
    [ -L "$script_path" ] && script_path="$(readlink -f "$script_path")"
    if [ -f ".claude/hooks/lib/session-paths.sh" ]; then
        session_paths=".claude/hooks/lib/session-paths.sh"
    elif [ -f ".codex/hooks/lib/session-paths.sh" ]; then
        session_paths=".codex/hooks/lib/session-paths.sh"
    elif [ -f "$(dirname "$script_path")/../hooks/lib/session-paths.sh" ]; then
        session_paths="$(dirname "$script_path")/../hooks/lib/session-paths.sh"
    fi
    if [ -n "$session_paths" ] \
        && session_tmp="$(bash "$session_paths" session-tmp-dir 2>/dev/null)" \
        && [ -n "$session_tmp" ]; then
        work_dir_file="${session_tmp}/work-dir.txt"
        if [ -e "$work_dir_file" ] || [ -L "$work_dir_file" ]; then
            if [ -L "$work_dir_file" ] || [ ! -f "$work_dir_file" ]; then
                usage "work-dir.txt must be a regular file: $work_dir_file"
            fi
            work_dir="$(cat "$work_dir_file")"
            case "$work_dir" in
                ''|*$'\n'*) usage "work-dir.txt must contain a single directory path: $work_dir_file" ;;
            esac
            [ -d "$work_dir" ] || usage "target directory in work-dir.txt not found: $work_dir"
            target_dir="$(cd "$work_dir" && pwd -P)"
            return 0
        fi
    fi
    target_dir="$(pwd -P)"
}

target_dir=''
resolve_target_dir
repo_root="$(git -C "$target_dir" rev-parse --show-toplevel 2>/dev/null)" || usage 'not inside a git repository'
repo_root="$(cd "$repo_root" && pwd -P)"
cd "$repo_root"

git_dir="$(git rev-parse --git-dir 2>/dev/null)" || usage 'cannot resolve git directory'
common_git_dir="$(git rev-parse --git-common-dir 2>/dev/null)" || usage 'cannot resolve common git directory'
git_dir="$(cd "$git_dir" && pwd -P)"
common_git_dir="$(cd "$common_git_dir" && pwd -P)"
is_linked_worktree=no
main_repo_root=''
if [ "$git_dir" != "$common_git_dir" ]; then
    is_linked_worktree=yes
    is_bare="$(git -C "$common_git_dir" rev-parse --is-bare-repository 2>/dev/null || printf 'true')"
    if [ "$is_bare" = false ] && [ "$(basename "$common_git_dir")" = .git ]; then
        main_repo_root="$(cd "$common_git_dir/.." && pwd -P)"
    fi
elif [[ "$repo_root" == */.claude/worktrees/* ]]; then
    is_linked_worktree=yes
fi

git fetch --quiet origin main 2>/dev/null || stopped 'cannot fetch origin/main'
git cat-file -e "${head}^{commit}" 2>/dev/null \
    || git fetch --quiet origin "$head" 2>/dev/null \
    || stopped 'PR head commit is not available locally'

err_file="$(mktemp)"
trap 'rm -f "$err_file"' EXIT
repo=${pr#https://}
host=${repo%%/*}
repo=${repo#*/}
repo=${repo%/pull/*}
gate_path=''

# The PR check supplies the current job link. Verify its origin and attempt
# against Actions, including when the workflow is new in this PR.
read_gate() {
    local checks code=0 link prefix ids run job attempt
    checks="$(gh pr checks "$pr" --json name,event,link,state 2>"$err_file")" || code=$?
    if grep -q 'no checks reported' "$err_file" && [ -z "$checks" ]; then checks='[]'; fi
    case "$code" in 0|1|8) ;; *) stopped 'cannot read CI checks' ;; esac
    gate="$(jq -ce 'select(type == "array") | map(select(.name == "ci-gate")) |
        if length == 0 then {} elif length == 1 then .[0] else error("duplicate gate") end' <<<"$checks")" \
        || stopped 'cannot identify a unique ci-gate'
    [ "$gate" != '{}' ] || return 0
    jq -e '.event == "pull_request"' <<<"$gate" >/dev/null || stopped 'unexpected ci-gate source'
    case "$(jq -r '.state' <<<"$gate")" in
        SUCCESS) ;;
        PENDING|QUEUED|WAITING|REQUESTED|IN_PROGRESS) gate=pending; return ;;
        *) finish 3 ci_failed 'reason=failed checks: ci-gate' ;;
    esac
    link="$(jq -r '.link' <<<"$gate")"
    prefix="https://$host/$repo/actions/runs/"
    ids=${link#"$prefix"}
    [[ "$link" == "$prefix"* && "$ids" =~ ^([0-9]+)/job/([0-9]+)$ ]] || stopped 'unexpected ci-gate link'
    run=${BASH_REMATCH[1]}
    job=${BASH_REMATCH[2]}
    # A reopened PR can still expose its prior successful check while the
    # new run waits for dependencies. Resolve the latest run independently.
    attempt="$(gh api --hostname "$host" "repos/$repo/actions/runs?event=pull_request&head_sha=$head&per_page=100" --paginate --slurp |
        jq -er --arg head "$head" --arg path "$gate_path" --argjson pr "${pr##*/}" --argjson run "$run" '
            [.[].workflow_runs[] | select(.head_sha == $head and .event == "pull_request" and
                .path == $path and any(.pull_requests[]; .number == $pr))] |
            max_by([.created_at, .id]) | select(.id == $run) |
            .run_attempt | select(type == "number" and . > 0)')" || stopped 'cannot verify latest ci-gate run'
    gh api --hostname "$host" "repos/$repo/actions/runs/$run/attempts/$attempt/jobs?per_page=100" --paginate --slurp |
        jq -e --argjson id "$job" --arg head "$head" --argjson attempt "$attempt" '
            [.[].jobs[] | select(.name == "ci-gate")] |
            length == 1 and .[0].id == $id and .[0].head_sha == $head and .[0].run_attempt == $attempt and
            .[0].status == "completed" and .[0].conclusion == "success"' >/dev/null \
        || stopped 'cannot verify current ci-gate job'
}

ci=''
previous=''
SECONDS=0
while :; do
    view="$(gh pr view "$pr" --json state,isDraft,isCrossRepository,baseRefName,headRefOid,mergeable,headRefName 2>/dev/null)" \
        || stopped 'cannot read the PR'
    IFS=$'\t' read -r state draft fork base_name current_head mergeable branch < <(
        jq -r '[.state, .isDraft, .isCrossRepository, .baseRefName, .headRefOid, .mergeable, .headRefName] | map(tostring) | @tsv' <<<"$view"
    ) || stopped 'cannot read the PR'
    [ "$current_head" = "$head" ] || stopped 'PR head moved'
    # An interrupted earlier run may already have merged; only the sync is left.
    if [ "$state" = MERGED ]; then ci='already merged'; break; fi
    [ "$state" = OPEN ] || stopped "PR is ${state}"
    [ "$draft" = false ] || stopped 'PR is a draft'
    [ "$fork" = false ] || stopped 'PR comes from a fork'
    [ "$base_name" = main ] || stopped 'PR base is not main'
    [ "$mergeable" != CONFLICTING ] || stopped 'PR conflicts with main'

    if [ -z "$gate_path" ]; then
        gate_path="$(inspect_workflows "$head")" || stopped 'invalid PR workflow registration'
        [ -n "$gate_path" ] || stopped 'missing ci-gate workflow'
    fi
    read_gate
    if [ "$gate" = '{}' ]; then
        [ "$SECONDS" -lt "$register_seconds" ] || stopped 'ci-gate was not reported'
    elif [ "$gate" != pending ] && [ "$mergeable" = MERGEABLE ] && [ "$gate" = "$previous" ]; then
        ci='passed (ci-gate)'
        break
    fi
    previous=$gate
    [ "$SECONDS" -lt "$wait_seconds" ] || finish 5 pending 'reason=CI or mergeability is not settled yet'
    sleep "$poll_seconds"
done

merge_refused=no
if [ "$state" != MERGED ]; then
    # A failing exit code can still follow a completed merge, so the PR state decides.
    # Default stays squash for /review-merge and /concept-maker; --merge-commit is opt-in
    # for clean-workspace.sh so local logical commits keep their SHAs on main (issue #714).
    if [ "$use_merge_commit" = yes ]; then
        gh pr merge "$pr" --merge --match-head-commit "$head" >/dev/null 2>"$err_file" || merge_refused=yes
    else
        gh pr merge "$pr" --squash --match-head-commit "$head" >/dev/null 2>"$err_file" || merge_refused=yes
    fi
fi
merge_commit=''
state_readable=no
for ((attempt = 1; attempt <= CONFIRM_ATTEMPTS; attempt++)); do
    if merge_commit="$(gh pr view "$pr" --json state,mergeCommit \
        --jq 'select(.state == "MERGED") | .mergeCommit.oid' 2>/dev/null)"; then
        state_readable=yes
        [ -z "$merge_commit" ] || break
    else
        merge_commit='' state_readable=no
    fi
    [ "$attempt" -eq "$CONFIRM_ATTEMPTS" ] || sleep "$poll_seconds"
done
if [ -z "$merge_commit" ]; then
    # Only a refused merge on a PR that reads as unmerged is known not to have merged.
    if [ "$merge_refused" = yes ] && [ "$state_readable" = yes ]; then
        stopped "merge not confirmed: $(tr '\n' ' ' < "$err_file")"
    fi
    finish 6 unconfirmed 'reason=the merge result cannot be read yet'
fi

# The merge is final from here on: a sync problem is reported, never turned into a failure.
# --no-overwrite-ignore prevents newly tracked remote files from clobbering local ignored files,
# and --no-autostash ensures merge.autoStash never stashes working-tree changes silently.
sync_main() {
    git checkout --quiet --no-overwrite-ignore main \
        && git fetch --quiet origin main \
        && git merge --ff-only --no-overwrite-ignore --no-autostash --quiet origin/main \
        && git merge-base --is-ancestor "$merge_commit" main
}
sync_linked_main_repo() {
    local main_status
    [ -n "$main_repo_root" ] || return 1
    [ "$(git -C "$main_repo_root" branch --show-current 2>/dev/null || true)" = main ] || return 1
    main_status="$(git -C "$main_repo_root" status --porcelain 2>/dev/null)" || return 1
    [ -z "$main_status" ] || return 1
    git -C "$main_repo_root" fetch --quiet origin main >/dev/null 2>&1 \
        && git -C "$main_repo_root" merge --ff-only --no-overwrite-ignore --no-autostash --quiet origin/main >/dev/null 2>&1 \
        && git -C "$main_repo_root" merge-base --is-ancestor "$merge_commit" main >/dev/null 2>&1
}
if [ "$is_linked_worktree" = yes ]; then
    # main is checked out elsewhere: refresh origin/main first, then fast-forward the main
    # repository only when it is on main and clean (issue #668).
    if git fetch --quiet origin 2>/dev/null; then
        if sync_linked_main_repo; then
            local_main=synced
        else
            local_main=fetched
        fi
    else
        local_main=unsynced
    fi
else
    if sync_main >/dev/null 2>&1; then local_main=synced; else local_main=unsynced; fi
fi

# Deletes the merged PR's branch, never by force (issue #600). A squash merge leaves the
# branch unmerged for git, so `git branch -d` relies on its upstream origin/<branch>:
# the local branch has to go before the remote one.
cleanup_branch() {
    local ref tip changes ls_check
    # A rerun on an already merged PR skips the fork and base checks above.
    if [ "$fork" != false ] || [ "$base_name" != main ] || [ "$branch" = main ]; then
        echo 'kept: not a work branch of this repository merged into main'; return
    fi
    git fetch --quiet -p origin 2>/dev/null || { echo 'kept: cannot fetch origin'; return; }
    for ref in "refs/heads/${branch}" "refs/remotes/origin/${branch}"; do
        tip="$(git rev-parse --quiet --verify "$ref")" || continue
        [ "$tip" = "$head" ] || { echo "kept: ${ref} is not at the merged head"; return; }
    done
    # Git never deletes a checked-out branch, and a linked worktree cannot switch to main
    # because the main repository holds it, so release the branch by detaching (issue #688).
    if [ "$is_linked_worktree" = yes ] && [ "$(git branch --show-current)" = "$branch" ]; then
        # Untracked files are left out: the toolkit's own .claude/.codex links are untracked,
        # and git refuses the checkout by itself if it would overwrite one.
        changes="$(git status --porcelain --untracked-files=no 2>/dev/null)" \
            || { echo 'kept: cannot read the worktree status'; return; }
        [ -z "$changes" ] || { echo 'kept: the worktree has uncommitted changes'; return; }
        git checkout --quiet --no-overwrite-ignore --detach origin/main >/dev/null 2>&1 \
            || { echo 'kept: the worktree could not be detached from the branch'; return; }
    fi
    if git show-ref --quiet --verify "refs/heads/${branch}"; then
        # Git's own message can hold a worktree path, so it is not repeated here.
        git branch -d -- "$branch" >/dev/null 2>&1 \
            || { echo 'kept: git branch -d refused (checked out, or no matching upstream)'; return; }
    fi
    if git show-ref --quiet --verify "refs/remotes/origin/${branch}"; then
        # --force-with-lease with --delete only checks that the remote tip still equals
        # the merged head before deleting; it never force-updates any branch.
        if ! git push --quiet --force-with-lease="refs/heads/${branch}:${head}" \
            origin --delete "refs/heads/${branch}" >/dev/null 2>&1; then
            if ls_check="$(git ls-remote --heads origin "refs/heads/${branch}" 2>/dev/null)" \
                && [ -z "$ls_check" ]; then
                git update-ref -d "refs/remotes/origin/${branch}" 2>/dev/null || true
            else
                echo 'kept: local branch deleted, but the remote branch could not be deleted'
                return
            fi
        fi
    fi
    echo deleted
}
branch_cleanup="$(cleanup_branch)"
finish 0 merged "ci=${ci}" "merge_commit=${merge_commit}" "local_main=${local_main}" "branch_cleanup=${branch_cleanup}"
