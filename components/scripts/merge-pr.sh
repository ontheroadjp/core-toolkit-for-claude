#!/usr/bin/env bash
# Shared CI wait, squash merge, local main sync and branch cleanup for /patch-merge, /review-merge and
# /concept-maker (issue #599). Approval is the caller's job: this script never judges it.
#
# Usage: merge-pr.sh --pr <PR URL> --head <full SHA>
#                    [--local-validation <full SHA> | --validation-unavailable]
#                    [--wait-seconds N] [--register-seconds N] [--poll-seconds N]
#   --local-validation        the repository's test command passed at this SHA. Used only
#                             when the repository has neither workflows nor checks.
#   --validation-unavailable  no CI and no test command exist; the caller holds an approval.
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
# Run the copy extracted from the toolkit's origin/main (see commands/patch-merge.md), so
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

pr='' head='' local_validation='' validation_unavailable=no
# The default wait stays under the 10-minute limit agents have on one foreground command.
wait_seconds=540 register_seconds=180 poll_seconds=15
while [ $# -gt 0 ]; do
    case "$1" in
        --validation-unavailable) validation_unavailable=yes; shift; continue ;;
    esac
    [ $# -ge 2 ] || usage "missing value or unknown option: $1"
    case "$1" in
        --pr) pr=$2 ;;
        --head) head=$2 ;;
        --local-validation) local_validation=$2 ;;
        --wait-seconds) wait_seconds=$2 ;;
        --register-seconds) register_seconds=$2 ;;
        --poll-seconds) poll_seconds=$2 ;;
        *) usage "unknown option: $1" ;;
    esac
    shift 2
done
[[ "$pr" =~ ^https://[^/]+/[^/]+/[^/]+/pull/[1-9][0-9]*$ ]] || usage '--pr needs a full PR URL'
[[ "$head" =~ ^([0-9a-f]{40}|[0-9a-f]{64})$ ]] || usage '--head needs a full commit SHA'
for number in "$wait_seconds" "$register_seconds" "$poll_seconds"; do
    [[ "$number" =~ ^[0-9]+$ ]] || usage 'wait options need whole seconds'
done
repo_root="$(git rev-parse --show-toplevel 2>/dev/null)" || usage 'not inside a git repository'
cd "$repo_root"

git fetch --quiet origin main 2>/dev/null || stopped 'cannot fetch origin/main'
git cat-file -e "${head}^{commit}" 2>/dev/null \
    || git fetch --quiet origin "$head" 2>/dev/null \
    || stopped 'PR head commit is not available locally'

has_workflows() {
    local ref files
    for ref in origin/main "$head"; do
        files="$(git ls-tree -r --name-only "$ref" -- .github/workflows)" || stopped "cannot read workflows at ${ref}"
        if grep -qE '\.ya?ml$' <<<"$files"; then return 0; fi
    done
    return 1
}
workflows=no
if has_workflows; then workflows=yes; fi

err_file="$(mktemp)"
trap 'rm -f "$err_file"' EXIT

# `gh pr checks` reports "no checks" as an error, unlike authentication or network failures,
# which must never be read as "this PR has no CI".
read_checks() {
    checks="$(gh pr checks "$pr" --json name,workflow,event,bucket 2>"$err_file")" || true
    if jq -e 'type == "array"' >/dev/null 2>&1 <<<"$checks"; then return 0; fi
    if grep -q 'no checks reported' "$err_file"; then checks='[]'; return 0; fi
    stopped 'cannot read CI checks'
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

    read_checks
    failed="$(jq -r '[.[] | select(.bucket == "fail" or .bucket == "cancel") | .name] | join(", ")' <<<"$checks")"
    [ -z "$failed" ] || finish 3 ci_failed "reason=failed checks: ${failed}"
    total="$(jq 'length' <<<"$checks")"
    passed="$(jq '[.[] | select(.bucket == "pass")] | length' <<<"$checks")"
    unfinished="$(jq '[.[] | select(.bucket != "pass" and .bucket != "skipping")] | length' <<<"$checks")"
    signature="$(jq -c '[.[] | [.workflow, .name, .event, .bucket]] | sort' <<<"$checks")"

    # Workflows register at different times, so one finished check does not mean CI is
    # finished: accept a result only when two polls in a row see the same set.
    if [ "$mergeable" = MERGEABLE ] && [ "$unfinished" -eq 0 ] && [ "$signature" = "$previous" ]; then
        if [ "$passed" -gt 0 ]; then
            ci="passed (${passed} of ${total}, rest skipped)"
            break
        elif [ "$total" -gt 0 ]; then
            stopped 'every check was skipped; at least one must pass'
        elif [ "$workflows" = no ]; then
            if [ "$local_validation" = "$head" ]; then
                ci='none (local validation passed)'
            elif [ "$validation_unavailable" = yes ]; then
                ci='none (no validation available)'
            else
                stopped 'no CI and no local validation for this head'
            fi
            break
        elif [ "$SECONDS" -ge "$register_seconds" ]; then
            stopped 'workflows exist but no check was reported'
        fi
    fi
    previous=$signature
    [ "$SECONDS" -lt "$wait_seconds" ] || finish 5 pending 'reason=CI or mergeability is not settled yet'
    sleep "$poll_seconds"
done

merge_refused=no
if [ "$state" != MERGED ]; then
    # A failing exit code can still follow a completed merge, so the PR state decides.
    gh pr merge "$pr" --squash --match-head-commit "$head" >/dev/null 2>"$err_file" || merge_refused=yes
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
sync_main() {
    git checkout --quiet main && git pull --quiet --ff-only origin main \
        && git merge-base --is-ancestor "$merge_commit" main
}
case "$repo_root" in
    */.claude/worktrees/*)
        # main is checked out elsewhere, so a worktree can only refresh origin/main.
        if git fetch --quiet origin 2>/dev/null; then local_main=fetched; else local_main=unsynced; fi ;;
    *)
        if sync_main >/dev/null 2>&1; then local_main=synced; else local_main=unsynced; fi ;;
esac

# Deletes the merged PR's branch, never by force (issue #600). A squash merge leaves the
# branch unmerged for git, so `git branch -d` relies on its upstream origin/<branch>:
# the local branch has to go before the remote one.
cleanup_branch() {
    local ref tip
    # A rerun on an already merged PR skips the fork and base checks above.
    if [ "$fork" != false ] || [ "$base_name" != main ] || [ "$branch" = main ]; then
        echo 'kept: not a work branch of this repository merged into main'; return
    fi
    git fetch --quiet -p origin 2>/dev/null || { echo 'kept: cannot fetch origin'; return; }
    for ref in "refs/heads/${branch}" "refs/remotes/origin/${branch}"; do
        tip="$(git rev-parse --quiet --verify "$ref")" || continue
        [ "$tip" = "$head" ] || { echo "kept: ${ref} is not at the merged head"; return; }
    done
    if git show-ref --quiet --verify "refs/heads/${branch}"; then
        # Git's own message can hold a worktree path, so it is not repeated here.
        git branch -d -- "$branch" >/dev/null 2>&1 \
            || { echo 'kept: git branch -d refused (checked out, or no matching upstream)'; return; }
    fi
    if git show-ref --quiet --verify "refs/remotes/origin/${branch}"; then
        git push --quiet origin --delete "refs/heads/${branch}" >/dev/null 2>&1 \
            || { echo 'kept: local branch deleted, but the remote branch could not be deleted'; return; }
    fi
    echo deleted
}
branch_cleanup="$(cleanup_branch)"
finish 0 merged "ci=${ci}" "merge_commit=${merge_commit}" "local_main=${local_main}" "branch_cleanup=${branch_cleanup}"
