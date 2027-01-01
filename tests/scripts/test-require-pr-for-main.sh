#!/usr/bin/env bash
# Every GitHub call goes to a fake gh, so no real setting is read or changed.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
ln -s "$REPO_DIR/components" "$TMP_DIR/.toolkit"
SCRIPT="$TMP_DIR/.toolkit/scripts/admin/require-pr-for-main.sh"
failures=0
pass() { printf 'PASS: %s\n' "$1"; }
fail() { printf 'FAIL: %s\n' "$1"; failures=$((failures + 1)); }

mkdir -p "${TMP_DIR}/bin"
# Fake gh. Each repository is a directory: rulesets (JSON array of full rulesets), merged
# (pr list answer), view, checks.<PR>. A file that starts with "error:" fails with that text.
cat > "${TMP_DIR}/bin/gh" <<'GH'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$FAKE/calls"
filter=. repo='' input='' method=GET path='' previous=''
for arg in "$@"; do
    case "$previous" in
        --jq) filter=$arg ;;
        -R) repo=$arg ;;
        --input) input=$arg ;;
        -X) method=$arg ;;
    esac
    case "$arg" in repos/*) path=${arg%%\?*} ;; esac
    previous=$arg
done
answer() {
    if [ ! -f "$1" ] || grep -q '^error:' "$1"; then sed 's/^error://' "$1" >&2; exit 1; fi
    jq -r "$filter" "$1"
}
case "$1 $2" in
    'pr list') answer "$FAKE/$repo/merged" ;;
    'pr view') answer "$FAKE/$repo/view" ;;
    'pr checks')
        answer "$FAKE/$repo/checks.$3"
        # Like the real gh: a pending check prints its JSON and still exits non-zero.
        ! grep -q '"pending"' "$FAKE/$repo/checks.$3" || exit 8 ;;
    api\ *)
        IFS=/ read -r _ owner name kind id <<<"$path"
        dir="$FAKE/$owner/$name"
        case "$method:$kind:$id" in
            GET::) answer "$dir/repo" ;;
            GET:rulesets:) answer "$dir/rulesets" ;;
            GET:rulesets:*) filter=".[] | select(.id == $id)"; answer "$dir/rulesets" ;;
            POST:rulesets:)
                if [ -f "$dir/post_error" ]; then cat "$dir/post_error" >&2; exit 1; fi
                # GitHub stores more than it was sent.
                jq --slurpfile new "$input" --argjson change "$(cat "$dir/stored_change" 2>/dev/null || echo '{}')" \
                    '. + [$new[0] + {id: 77, source_type: "Repository"}
                      | (.rules[] | select(.type == "pull_request") | .parameters.allowed_merge_methods) = ["merge", "squash", "rebase"]
                      | . + $change]' "$dir/rulesets" > "$dir/rulesets.new"
                mv "$dir/rulesets.new" "$dir/rulesets"
                jq -r '.[-1].id' "$dir/rulesets" ;;
            *) echo "unexpected call: $*" >&2; exit 1 ;;
        esac ;;
    *) echo "unexpected call: $*" >&2; exit 1 ;;
esac
GH
chmod +x "${TMP_DIR}/bin/gh"
export PATH="${TMP_DIR}/bin:${PATH}"

GATE='[{"name":"unit","event":"pull_request","bucket":"pass"},{"name":"ci-gate","event":"pull_request","bucket":"pass"}]'
UPGRADE='error:gh: Upgrade to GitHub Pro or make this repository public to enable this feature. (HTTP 403)'

case_number=0
start() { case_number=$((case_number + 1)); export FAKE="${TMP_DIR}/case-${case_number}"; mkdir -p "$FAKE"; : > "$FAKE/calls"; }
# add_repo <repo> <checks of merged PR 5>
add_repo() {
    local dir="$FAKE/$1"
    mkdir -p "$dir"
    printf '{"default_branch":"main"}\n' > "$dir/repo"
    printf '[]\n' > "$dir/rulesets"
    # The last merged PR is not the one with the highest number.
    printf '[{"number":9,"mergedAt":"2026-01-01T00:00:00Z"},{"number":5,"mergedAt":"2026-02-01T00:00:00Z"}]\n' > "$dir/merged"
    printf 'error:PR 9 must not be used\n' > "$dir/checks.9"
    printf '%s\n' "$2" > "$dir/checks.5"
}
run() { RC=0; OUT="$(bash "$SCRIPT" "$@" 2>&1)" || RC=$?; }
expect() { # <exit code> <description> <line or text>...
    local code=$1 description=$2 text
    shift 2
    if [ "$RC" -ne "$code" ]; then fail "$description (exit $RC): $OUT"; return; fi
    for text in "$@"; do
        if [[ "$OUT" != *"$text"* ]]; then fail "$description (missing: $text): $OUT"; return; fi
    done
    pass "$description"
}
writes() { # <expected count> <description>
    local count
    count="$(grep -cE -- '-X ' "$FAKE/calls")" || true
    if [ "$count" -eq "$1" ]; then pass "$2"; else fail "$2 ($count writes)"; fi
}
stored() { # <jq condition> <description>
    if jq -e "$1" "$FAKE/acme/app/rulesets" >/dev/null; then pass "$2"; else fail "$2: $(cat "$FAKE/acme/app/rulesets")"; fi
}
checks_of() { jq -c '[.[0].rules[] | select(.type == "required_status_checks")]' "$FAKE/acme/app/rulesets"; }

# Creating the ruleset
start; add_repo acme/app "$GATE"
run acme/app
expect 0 'the default run only shows the plan' 'status=planned' 'ci=required' '"context":"ci-gate"'
writes 0 'the default run writes nothing'
run --apply acme/app
expect 0 'a repository with the gate is configured' 'status=configured' 'ci=required' 'remove=gh api -X DELETE repos/acme/app/rulesets/77'
stored '.[0] | .enforcement == "active" and .bypass_actors == [] and .conditions.ref_name.include == ["~DEFAULT_BRANCH"]' 'the ruleset covers the default branch without bypass'
stored '.[0].rules[] | select(.type == "pull_request") | .parameters.required_approving_review_count == 0' 'a PR is required with zero approvals'
stored '[.[0].rules[] | select(.type == "required_status_checks") | .parameters.required_status_checks[]] == [{context: "ci-gate", integration_id: 15368}]' 'the gate is the only required check'
: > "$FAKE/calls"
run --apply acme/app
expect 0 'a second run changes nothing' 'status=unchanged'
writes 0 'a second run writes nothing'

start; add_repo acme/app "$GATE"; printf '{"enforcement":"disabled"}\n' > "$FAKE/acme/app/stored_change"
run --apply acme/app
expect 1 'a readback mismatch fails' 'status=failed' 'remove=gh api -X DELETE'

# When the gate is not reported by PRs, only the PR requirement is configured
pr_only() { # <checks> <expected ci text> <description>
    start; add_repo acme/app "$1"
    run --apply acme/app
    expect 0 "$3" 'status=pr_only' "ci=not required: $2"
    if [ "$(checks_of)" = '[]' ]; then pass "$3: no check is required"; else fail "$3: no check is required"; fi
}
pr_only '[{"name":"unit","event":"pull_request","bucket":"pass"}]' 'PR #5 has CI but no passed ci-gate' 'CI without the gate'
pr_only '[{"name":"ci-gate","event":"push","bucket":"pass"}]' 'PR #5 has CI but no passed ci-gate' 'a gate that does not run on pull requests'
pr_only '[{"name":"ci-gate","event":"pull_request","bucket":"skipping"}]' 'PR #5 has CI but no passed ci-gate' 'a skipped gate'
pr_only "error:no checks reported on the 'x' branch" 'PR #5 has no CI' 'a repository without CI'

start; add_repo acme/app "$GATE"; printf '[]\n' > "$FAKE/acme/app/merged"
run --apply acme/app
expect 0 'a repository without merged PRs' 'status=pr_only' 'ci=not required: no merged PR'

start; add_repo acme/app 'error:HTTP 502'
run --apply acme/app
expect 1 'unreadable checks are not taken as no CI' 'status=failed' 'HTTP 502'
writes 0 'unreadable checks write nothing'

# --gate-pr: the PR that introduces the gate
start; add_repo acme/app '[{"name":"unit","event":"pull_request","bucket":"pass"}]'
printf '%s\n' "$GATE" > "$FAKE/acme/app/checks.12"
view() { printf '{"state":"%s","isCrossRepository":%s,"baseRefName":"%s"}\n' "$1" "$2" "$3" > "$FAKE/acme/app/view"; }
for bad in 'CLOSED false main' 'OPEN true main' 'OPEN false dev'; do
    # shellcheck disable=SC2086  # three words
    view $bad
    run --apply --gate-pr 12 acme/app
    expect 1 "--gate-pr refuses: $bad" 'status=failed' 'PR 12 must be open or merged'
done
writes 0 'a refused --gate-pr writes nothing'
view OPEN false main
printf '[{"name":"ci-gate","event":"pull_request","bucket":"pending"}]\n' > "$FAKE/acme/app/checks.12"
run --gate-pr 12 acme/app
expect 0 'a pending gate is not required' 'status=planned' 'ci=not required: PR #12'
printf '%s\n' "$GATE" > "$FAKE/acme/app/checks.12"
run --apply --gate-pr 12 acme/app
expect 0 'an open PR can show the gate when named' 'status=configured'

# Existing rulesets are never changed
start; add_repo acme/app "$GATE"
run --apply acme/app
jq '.[0].rules |= map(select(.type != "required_status_checks"))' "$FAKE/acme/app/rulesets" > "$FAKE/edited"
cp "$FAKE/edited" "$FAKE/acme/app/rulesets"; : > "$FAKE/calls"
run --apply acme/app
expect 0 'a ruleset with other settings is reported' 'status=differs' 'remove=gh api -X DELETE'
writes 0 'a ruleset with other settings is left alone'

start; add_repo acme/app "$GATE"
printf '[{"id":3,"name":"manual","source_type":"Repository"},{"id":4,"name":"core-toolkit: require PR for default branch","source_type":"Organization"}]\n' > "$FAKE/acme/app/rulesets"
run --apply acme/app
expect 0 'rulesets created by other means do not stop the setup' 'other_rulesets=manual' 'status=configured'
stored '(.[0] | .id == 3 and .name == "manual") and (map(.id) == [3, 4, 77])' 'rulesets created by other means are kept'

# One repository never stops the others
start; add_repo acme/private "$GATE"; add_repo acme/broken "$GATE"; add_repo acme/app "$GATE"
printf '%s\n' "$UPGRADE" > "$FAKE/acme/private/rulesets"
run --apply acme/private acme/app
expect 0 'an unsupported repository is reported and the next one configured' 'status=unsupported' 'Upgrade to GitHub Pro' 'status=configured'
printf 'gh: Resource not accessible (HTTP 403)\n' > "$FAKE/acme/broken/post_error"
run --apply acme/broken acme/app
expect 1 'another refusal is a failure, not unsupported' 'status=failed' 'Resource not accessible' 'status=unchanged'
start; add_repo acme/app "$GATE"; printf '%s\n' "${UPGRADE#error:}" > "$FAKE/acme/app/post_error"
run --apply acme/app
expect 0 'a refusal while creating can also mean unsupported' 'status=unsupported'

for args in '' '--apply' 'acme' '--force acme/app' '--gate-pr x acme/app' '--gate-pr 1 acme/app acme/web'; do
    # shellcheck disable=SC2086  # each case is a word list
    run $args
    expect 2 "usage error: '${args}'" 'usage:'
done

if ((failures > 0)); then printf '\n%d test(s) failed.\n' "$failures"; exit 1; fi
printf '\nAll require-pr-for-main tests passed.\n'
