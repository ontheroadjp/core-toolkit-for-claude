#!/usr/bin/env bash
# Make GitHub accept changes to the default branch only through PRs (issue #604).
#
# Usage: require-pr-for-main.sh [--apply] [--gate-pr N] OWNER/REPO...
#   (default)     show the planned ruleset; nothing is written
#   --apply       create the ruleset and read it back
#   --gate-pr N   decide from PR N whether the gate check is reported, instead of the last
#                 merged PR. For the PR that introduces the gate; one repository only.
#
# Output per repository (key=value lines on stdout, blocks separated by an empty line):
#   status=planned      not applied; ruleset= holds the settings
#   status=configured   PRs and the gate check are required; read back and confirmed
#   status=pr_only      only PRs are required; ci= says why CI is not
#   status=unchanged    the ruleset already exists with these settings
#   status=differs      the ruleset exists with other settings and was left alone
#   status=unsupported  rulesets are not available for this repository
#   status=failed       reason= holds the error
# Exit 0, 1 when any repository failed, 2 on a usage error.
#
# Run it on the host with the owner's gh login. An existing ruleset is never changed: to
# replace it, run the printed remove= command and then this script again.
set -euo pipefail

# The one required check, with the same name in every repository, so CI jobs can change
# without touching the ruleset. This is the only definition; tests read it from here.
readonly GATE_CHECK=ci-gate
readonly RULESET_NAME='core-toolkit: require PR for default branch'
# The GitHub Actions app: no other source can report the gate as passed.
readonly ACTIONS_APP_ID=15368
# Only the settings this script sends. GitHub adds defaults of its own when read back.
readonly COMPARED='{name, target, enforcement, bypass_actors,
    include: .conditions.ref_name.include, exclude: .conditions.ref_name.exclude,
    rules: [.rules[]? | if .type == "pull_request" then {type, parameters: (.parameters | {
            required_approving_review_count, dismiss_stale_reviews_on_push, require_code_owner_review,
            require_last_push_approval, required_review_thread_resolution})}
        elif .type == "required_status_checks" then {type, parameters: (.parameters | {
            strict_required_status_checks_policy, required_status_checks})}
        else {type} end] | sort_by(.type)}'

usage() {
    printf 'require-pr-for-main.sh: %s\n' "$*" >&2
    printf 'usage: require-pr-for-main.sh [--apply] [--gate-pr N] OWNER/REPO...\n' >&2
    exit 2
}

apply=no gate_pr='' repos=()
while [ $# -gt 0 ]; do
    case "$1" in
        --apply) apply=yes; shift ;;
        --gate-pr)
            [[ "${2:-}" =~ ^[1-9][0-9]*$ ]] || usage '--gate-pr needs a PR number'
            gate_pr=$2; shift 2 ;;
        -*) usage "unknown option: $1" ;;
        *)
            [[ "$1" =~ ^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$ ]] || usage "not OWNER/REPO: $1"
            repos+=("$1"); shift ;;
    esac
done
[ "${#repos[@]}" -gt 0 ] || usage 'no repository given'
[ -z "$gate_pr" ] || [ "${#repos[@]}" -eq 1 ] || usage '--gate-pr works with one repository only'
for tool in gh jq; do
    command -v "$tool" >/dev/null 2>&1 || usage "${tool} is required"
done

work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT
err_file="${work_dir}/err"

report() { # <status> [key=value...]
    printf 'status=%s\n' "$1"
    shift
    [ $# -eq 0 ] || printf '%s\n' "$@"
}
failed() { report failed "reason=$1"; return 1; }
gh_failed() { # <what was attempted>: reports the last gh error
    local message
    message="$(tr '\n' ' ' < "$err_file")"
    if [[ "$message" == *'HTTP 403'* && "$message" == *[Uu]'pgrade to GitHub'* ]]; then
        report unsupported "reason=${message}"
        return 0
    fi
    failed "$1: ${message}"
}

# Sets ci= to "required" or to the reason it is not. Requiring a check that PRs do not
# report would block every PR, so only a gate that passed on a real PR counts.
# Returns 1 with err_file filled when GitHub cannot be read: that is never "no CI".
read_gate() { # <repo> <default branch>
    local repo=$1 branch=$2 pr=$gate_pr view checks
    if [ -n "$pr" ]; then
        view="$(gh pr view "$pr" -R "$repo" --json state,isCrossRepository,baseRefName 2>"$err_file")" || return 1
        if ! jq -e --arg branch "$branch" '(.state == "OPEN" or .state == "MERGED")
            and .isCrossRepository == false and .baseRefName == $branch' >/dev/null <<<"$view"; then
            printf 'PR %s must be open or merged, not from a fork, and target %s' "$pr" "$branch" > "$err_file"
            return 1
        fi
    else
        pr="$(gh pr list -R "$repo" --state merged --base "$branch" --limit 100 --json number,mergedAt \
            --jq 'max_by(.mergedAt) | .number // empty' 2>"$err_file")" || return 1
        if [ -z "$pr" ]; then ci='not required: no merged PR shows which checks run'; return 0; fi
    fi

    # A failed or pending check also makes gh exit non-zero, so the output decides.
    checks="$(gh pr checks "$pr" -R "$repo" --json name,event,bucket 2>"$err_file")" || true
    if ! jq -e 'type == "array"' >/dev/null 2>&1 <<<"$checks"; then
        grep -q 'no checks reported' "$err_file" || return 1
        checks='[]'
    fi
    if jq -e --arg gate "$GATE_CHECK" \
        'any(.[]; .name == $gate and .event == "pull_request" and .bucket == "pass")' >/dev/null <<<"$checks"; then
        ci=required
    elif [ "$(jq length <<<"$checks")" -gt 0 ]; then
        ci="not required: PR #${pr} has CI but no passed ${GATE_CHECK} check; add a ${GATE_CHECK} job that needs every PR job (see the toolkit's components/templates/ci-gate.yml), merge it, then run this again"
    else
        ci="not required: PR #${pr} has no CI"
    fi
}

desired_ruleset() { # <ci>
    jq -n --arg name "$RULESET_NAME" --arg gate "$GATE_CHECK" --argjson app "$ACTIONS_APP_ID" --arg ci "$1" '{
        name: $name, target: "branch", enforcement: "active", bypass_actors: [],
        conditions: {ref_name: {include: ["~DEFAULT_BRANCH"], exclude: []}},
        rules: ([{type: "pull_request", parameters: {
            required_approving_review_count: 0, dismiss_stale_reviews_on_push: false,
            require_code_owner_review: false, require_last_push_approval: false,
            required_review_thread_resolution: false}}]
        + if $ci == "required" then [{type: "required_status_checks", parameters: {
            # Not strict: merge-pr.sh never updates a branch that is behind.
            strict_required_status_checks_policy: false,
            required_status_checks: [{context: $gate, integration_id: $app}]}}] else [] end)}'
}
same_settings() { # <desired json> <actual json>
    jq -en --argjson a "$1" --argjson b "$2" "def compared: ${COMPARED}; (\$a | compared) == (\$b | compared)" >/dev/null
}

# Called with ||, which turns errexit off inside, so every step handles its own error.
configure() { # <repo>
    local repo=$1 branch rulesets others id desired actual ci='' remove
    branch="$(gh api "repos/${repo}" --jq .default_branch 2>"$err_file")" || { gh_failed 'cannot read the repository'; return; }
    rulesets="$(gh api "repos/${repo}/rulesets?per_page=100" 2>"$err_file")" || { gh_failed 'cannot read the rulesets'; return; }
    id="$(jq -r --arg name "$RULESET_NAME" \
        'map(select(.name == $name and .source_type == "Repository")) | .[0].id // empty' <<<"$rulesets")" \
        || { failed 'unexpected ruleset list'; return; }
    others="$(jq -r --arg name "$RULESET_NAME" 'map(select(.name != $name) | .name) | join(", ")' <<<"$rulesets")"
    [ -z "$others" ] || printf 'other_rulesets=%s\n' "$others"

    read_gate "$repo" "$branch" || { gh_failed 'cannot read the PR checks'; return; }
    printf 'ci=%s\n' "$ci"
    desired="$(desired_ruleset "$ci")" || { failed 'cannot build the ruleset'; return; }

    if [ -n "$id" ]; then
        remove="remove=gh api -X DELETE repos/${repo}/rulesets/${id}"
        actual="$(gh api "repos/${repo}/rulesets/${id}" 2>"$err_file")" || { gh_failed 'cannot read the ruleset'; return; }
        if same_settings "$desired" "$actual"; then
            report unchanged "$remove"
        else
            report differs 'reason=left as it is; to replace it, remove it and run this again' \
                "$remove" "ruleset=$(jq -c "$COMPARED" <<<"$actual")" "wanted=$(jq -c "$COMPARED" <<<"$desired")"
        fi
        return
    fi
    if [ "$apply" = no ]; then
        report planned "ruleset=$(jq -c . <<<"$desired")"
        return
    fi

    printf '%s\n' "$desired" > "${work_dir}/ruleset.json"
    id="$(gh api -X POST "repos/${repo}/rulesets" --input "${work_dir}/ruleset.json" --jq .id 2>"$err_file")" \
        || { gh_failed 'cannot create the ruleset'; return; }
    printf 'remove=gh api -X DELETE repos/%s/rulesets/%s\n' "$repo" "$id"
    actual="$(gh api "repos/${repo}/rulesets/${id}" 2>"$err_file")" || { gh_failed 'created, but cannot read it back'; return; }
    same_settings "$desired" "$actual" || { failed 'created, but GitHub reports other settings'; return; }
    if [ "$ci" = required ]; then report configured; else report pr_only; fi
}

exit_code=0
for repo in "${repos[@]}"; do
    printf 'repo=%s\n' "$repo"
    configure "$repo" || exit_code=1
    printf '\n'
done
exit "$exit_code"
