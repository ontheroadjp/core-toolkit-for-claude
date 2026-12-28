#!/usr/bin/env bash
# Behavior tests for components/scripts/clean-workspace.sh using real Git (bare origin)
# and fake gh / container-worker.sh scripts. Never touches real GitHub or Docker (issue #714).
set -euo pipefail

# Isolate git from machine/global config and global hooksPath so test hooks run deterministically.
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_NOSYSTEM=1

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

failures=0
pass() { printf 'PASS: %s\n' "$1"; }
fail() { printf 'FAIL: %s\n' "$1"; failures=$((failures + 1)); }

# Prepare a runnable copy of clean-workspace.sh alongside a wrapper merge-pr.sh (which forwards
# fast polling timings to the real merge-pr.sh) and a fake container-worker.sh, so clean-workspace.sh
# keeps its narrow CLI without exposing wait options.
SCRIPTS_COPY="${TMP_DIR}/scripts"
mkdir -p "$SCRIPTS_COPY" "${TMP_DIR}/bin"
cp "${REPO_DIR}/components/scripts/clean-workspace.sh" "${SCRIPTS_COPY}/clean-workspace.sh"
cp "${REPO_DIR}/components/scripts/merge-pr.sh" "${SCRIPTS_COPY}/merge-pr.real.sh"
chmod +x "${SCRIPTS_COPY}/clean-workspace.sh" "${SCRIPTS_COPY}/merge-pr.real.sh"
cat > "${SCRIPTS_COPY}/merge-pr.sh" <<'WRAPPER'
#!/usr/bin/env bash
set -euo pipefail
extra=()
if [ -f "${FAKE}/merge_pr_args" ]; then
    while IFS= read -r arg; do
        [ -n "$arg" ] || continue
        extra+=("$arg")
    done < "${FAKE}/merge_pr_args"
fi
exec bash "$(dirname "${BASH_SOURCE[0]}")/merge-pr.real.sh" "$@" --poll-seconds 0 --register-seconds 5 --wait-seconds 5 "${extra[@]}"
WRAPPER
chmod +x "${SCRIPTS_COPY}/merge-pr.sh"
SCRIPT="${SCRIPTS_COPY}/clean-workspace.sh"

# Fake sleep on PATH keeps Step 6 head-sync polling instant without adding wait flags to clean-workspace.sh.
cat > "${TMP_DIR}/bin/sleep" <<'SLEEP'
#!/usr/bin/env bash
exit 0
SLEEP
chmod +x "${TMP_DIR}/bin/sleep"

# Fake SSH routes git@github.com:acme/widgets.git directly to the local bare origin.
cat > "${TMP_DIR}/bin/fake-ssh" <<'SSH'
#!/usr/bin/env bash
set -euo pipefail
remote_cmd="${!#}"
verb="${remote_cmd%% *}"
case "$verb" in
    git-upload-pack) exec "$verb" "$FAKE_ORIGIN" ;;
    git-receive-pack)
        if [ -f "$FAKE/before_receive_pack" ]; then
            hook_script="$FAKE/before_receive_pack.run"
            mv "$FAKE/before_receive_pack" "$hook_script"
            bash "$hook_script"
            rm -f "$hook_script"
        fi
        exec "$verb" "$FAKE_ORIGIN" ;;
    *) printf 'fake-ssh: unexpected command: %s\n' "$remote_cmd" >&2; exit 1 ;;
esac
SSH
chmod +x "${TMP_DIR}/bin/fake-ssh"
export GIT_SSH_COMMAND="${TMP_DIR}/bin/fake-ssh"

# Fake container-worker.sh placed beside clean-workspace.sh.
cat > "${SCRIPTS_COPY}/container-worker.sh" <<'WORKER'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$FAKE/worker_calls"
printf '%s\n' "${CLAUDE_CODE_KIT_WORKER_LOG:-}" > "$FAKE/worker_log_env"
printf '%s\n' "${CLAUDE_CODE_KIT_SESSION_ID:-}" > "$FAKE/worker_session_env"
printf '%s\n' "$(pwd -P)" > "$FAKE/worker_cwd"

# Record the review directory contents passed by clean-workspace.sh.
# Args: review --agent <agent> <review-dir> <prompt-file>
review_dir="$4"
prompt_file="$5"
cp "$review_dir/staged-paths.json" "$FAKE/last-staged-paths.json"
cp "$review_dir/staged.diff" "$FAKE/last-staged.diff"
cp "$review_dir/recent-commits.txt" "$FAKE/last-recent-commits.txt"
cp "$prompt_file" "$FAKE/last-prompt.txt"

if [ -f "$FAKE/worker_hook" ]; then
    bash "$FAKE/worker_hook"
fi

if [ -f "$FAKE/worker_fail_code" ]; then
    [ ! -f "$FAKE/worker_stderr" ] || cat "$FAKE/worker_stderr" >&2
    [ ! -f "$FAKE/worker_stdout" ] || cat "$FAKE/worker_stdout"
    exit "$(cat "$FAKE/worker_fail_code")"
fi

printf 'worker_status: %s\nworker_agent: %s\nsession_id: a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d\ncontainer: removed\n---\n' \
    "$(cat "$FAKE/worker_status" 2>/dev/null || echo ok)" "$3"
cat "$FAKE/worker_plan"
WORKER
chmod +x "${SCRIPTS_COPY}/container-worker.sh"

# Fake gh simulating PR creation/list/view/checks/merge and Actions runs/jobs API.
cat > "${TMP_DIR}/bin/gh" <<'GH'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$FAKE/gh_calls"
current_head() {
    git -C "$FAKE_ORIGIN" rev-parse --verify refs/heads/clean-workspace 2>/dev/null \
        || cat "$FAKE/pr_head" 2>/dev/null || true
}
case "$1 $2" in
    'pr list')
        if [ -f "$FAKE/pr_open" ]; then
            jq -n --arg url "$(cat "$FAKE/pr_open")" '[{url: $url, isCrossRepository: false}]'
        else
            printf '[]\n'
        fi ;;
    'pr create')
        shift 2
        title='' body_file=''
        while [ $# -gt 0 ]; do
            case "$1" in
                --title) title=$2; shift 2 ;;
                --body-file) body_file=$2; shift 2 ;;
                -R|--repo|--base|--head) shift 2 ;;
                *) shift ;;
            esac
        done
        printf '%s' "$title" > "$FAKE/pr_title"
        if [ -n "$body_file" ]; then cp "$body_file" "$FAKE/pr_body"; else : > "$FAKE/pr_body"; fi
        n=$(($(cat "$FAKE/pr_seq" 2>/dev/null || echo 6) + 1))
        echo "$n" > "$FAKE/pr_seq"
        url="https://github.com/acme/widgets/pull/${n}"
        printf '%s\n' "$url" > "$FAKE/pr_open"
        printf '%s\n' "$url" > "$FAKE/pr_url"
        head_sha="$(current_head)"
        printf '%s\n' "$head_sha" > "$FAKE/pr_head"
        jq -n --arg head "$head_sha" --arg title "$title" --rawfile body "$FAKE/pr_body" \
            '{state:"OPEN",isDraft:false,isCrossRepository:false,baseRefName:"main",headRefOid:$head,mergeable:"MERGEABLE",headRefName:"clean-workspace",title:$title,body:$body}' \
            > "$FAKE/view"
        if [ -f "$FAKE/view_override" ]; then
            jq "$(cat "$FAKE/view_override")" "$FAKE/view" > "$FAKE/view.new"
            mv "$FAKE/view.new" "$FAKE/view"
        fi
        printf '%s\n' "$url" ;;
    'pr edit')
        if [ -f "$FAKE/pr_edit_error" ]; then cat "$FAKE/pr_edit_error" >&2; exit 1; fi
        shift 2
        title='' body_file=''
        while [ $# -gt 0 ]; do
            case "$1" in
                --title) title=$2; shift 2 ;;
                --body-file) body_file=$2; shift 2 ;;
                *) shift ;;
            esac
        done
        printf '%s' "$title" > "$FAKE/pr_title"
        if [ -n "$body_file" ]; then cp "$body_file" "$FAKE/pr_body"; else : > "$FAKE/pr_body"; fi
        jq --arg title "$title" --rawfile body "$FAKE/pr_body" '.title = $title | .body = $body' "$FAKE/view" > "$FAKE/view.new"
        mv "$FAKE/view.new" "$FAKE/view" ;;
    'pr view')
        case "$*" in
            *mergeCommit*)
                left=$(cat "$FAKE/confirm_failures" 2>/dev/null || echo 0)
                if [ "$left" -gt 0 ]; then echo $((left - 1)) > "$FAKE/confirm_failures"; exit 1; fi
                jq -r 'select(.state == "MERGED") | .mergeCommit.oid' "$FAKE/view" ;;
            *title,body*)
                cat "$FAKE/view" ;;
            *)
                # Support simulating delayed headRefOid updates right after a push.
                stale_left=$(cat "$FAKE/stale_head_views" 2>/dev/null || echo 0)
                if [ "$stale_left" -gt 0 ]; then
                    echo $((stale_left - 1)) > "$FAKE/stale_head_views"
                    stale_sha="$(cat "$FAKE/stale_head_sha")"
                    jq --arg head "$stale_sha" '.headRefOid = $head' "$FAKE/view"
                else
                    head_sha="$(current_head)"
                    if [ -n "$head_sha" ] && [ "$(jq -r '.state' "$FAKE/view")" = OPEN ]; then
                        jq --arg head "$head_sha" '.headRefOid = $head' "$FAKE/view" > "$FAKE/view.new"
                        mv "$FAKE/view.new" "$FAKE/view"
                    fi
                    cat "$FAKE/view"
                fi ;;
        esac ;;
    'pr checks')
        n=$(($(cat "$FAKE/polls") + 1)); echo "$n" > "$FAKE/polls"
        while [ ! -f "$FAKE/checks.$n" ]; do n=$((n - 1)); done
        if grep -q '^error:' "$FAKE/checks.$n"; then cat "$FAKE/checks.$n" >&2; exit 1; fi
        cat "$FAKE/checks.$n" ;;
    'api --hostname')
        head_sha="$(jq -r '.headRefOid' "$FAKE/view")"
        pr_num="$(sed -E 's|.*/pull/([0-9]+)$|\1|' "$FAKE/pr_url")"
        case "$4" in
            repos/acme/widgets/actions/runs\?event=pull_request*)
                jq -n --arg head "$head_sha" --argjson pr "$pr_num" \
                    '[{workflow_runs:[{id:12,created_at:"2026-01-01T01:00:00Z",event:"pull_request",path:".github/workflows/t.yml",head_sha:$head,pull_requests:[{number:$pr}],run_attempt:1}]}]' ;;
            repos/acme/widgets/actions/runs/12/attempts/*/jobs*)
                jq -n --arg head "$head_sha" \
                    '[{jobs:[{run_attempt:1,name:"ci-gate",id:34,status:"completed",conclusion:"success",head_sha:$head}]}]' ;;
            *) exit 1 ;;
        esac ;;
    'pr merge')
        if [ -f "$FAKE/merge_error" ]; then cat "$FAKE/merge_error" >&2; exit 1; fi
        head_sha="$(jq -r '.headRefOid' "$FAKE/view")"
        merge_tmp="$(mktemp -d)"
        git clone -q "$FAKE_ORIGIN" "$merge_tmp/m"
        git -C "$merge_tmp/m" config user.email test-fixture.invalid
        git -C "$merge_tmp/m" config user.name t
        git -C "$merge_tmp/m" checkout -q main
        git -C "$merge_tmp/m" fetch -q origin refs/heads/clean-workspace
        if [[ "$*" == *" --merge "* ]]; then
            git -C "$merge_tmp/m" merge --no-ff --no-edit "$head_sha" >/dev/null
        else
            git -C "$merge_tmp/m" merge --squash "$head_sha" >/dev/null
            git -C "$merge_tmp/m" commit -q -m squash
        fi
        oid="$(git -C "$merge_tmp/m" rev-parse HEAD)"
        git -C "$merge_tmp/m" push -q origin main
        rm -rf "$merge_tmp"
        rm -f "$FAKE/pr_open"
        jq --arg oid "$oid" '.state = "MERGED" | .mergeCommit = {oid: $oid}' "$FAKE/view" > "$FAKE/view.new"
        mv "$FAKE/view.new" "$FAKE/view"
        [ ! -f "$FAKE/merge_reply_lost" ] || exit 1 ;;
    *) printf 'fake-gh: unexpected call: %s\n' "$*" >&2; exit 1 ;;
esac
GH
chmod +x "${TMP_DIR}/bin/gh"
export PATH="${TMP_DIR}/bin:${PATH}"

PASSED='[{"name":"ci-gate","link":"https://github.com/acme/widgets/actions/runs/12/job/34","event":"pull_request","state":"SUCCESS"}]'
RUNNING=${PASSED/SUCCESS/IN_PROGRESS}
FAILED=${PASSED/SUCCESS/FAILURE}

case_number=0
setup() {
    case_number=$((case_number + 1))
    local root="${TMP_DIR}/case-${case_number}"
    export FAKE="${root}/fake"
    export FAKE_ORIGIN="${root}/origin.git"
    export FAKE_WORK="${root}/repo"
    mkdir -p "$FAKE" "$FAKE_WORK"
    git init -q --bare -b main "$FAKE_ORIGIN"
    git init -q -b main "$FAKE_WORK"
    cd "$FAKE_WORK"
    git config user.email test-fixture.invalid
    git config user.name t
    git remote add origin "git@github.com:acme/widgets.git"
    mkdir -p .github/workflows
    cp "${REPO_DIR}/components/templates/ci-gate.yml" .github/workflows/t.yml
    printf 'base\n' > base.txt
    git add -A
    git commit -q -m 'chore: initial commit'
    git push -q origin main
    echo 0 > "$FAKE/polls"
    : > "$FAKE/gh_calls"
    : > "$FAKE/worker_calls"
    checks "$PASSED"
}

checks() {
    local n=1 c
    rm -f "$FAKE"/checks.*
    for c in "$@"; do
        printf '%s\n' "$c" > "$FAKE/checks.$n"
        n=$((n + 1))
    done
    echo 0 > "$FAKE/polls"
}

worker_plan() {
    printf '%s\n' "$1" > "$FAKE/worker_plan"
}

push_remote_main_commit() { # <filename> <content> <message>
    local tmp="${TMP_DIR}/remote-push-${case_number}-$$-${RANDOM}"
    git clone -q "$FAKE_ORIGIN" "$tmp"
    git -C "$tmp" config user.email test-fixture.invalid
    git -C "$tmp" config user.name t
    printf '%s\n' "$2" > "$tmp/$1"
    git -C "$tmp" add "$1"
    git -C "$tmp" commit -q -m "$3"
    git -C "$tmp" push -q origin main
    rm -rf "$tmp"
}

run() {
    RC=0
    OUT="$(bash "$SCRIPT" "$@" 2>&1)" || RC=$?
}

expect_rc_and_line() { # <rc> <line-prefix> <description>
    if [ "$RC" -eq "$1" ] && grep -q "^$2" <<<"$OUT"; then
        pass "$3"
    else
        fail "$3 (rc=$RC: ${OUT//$'\n'/ | })"
    fi
}

# ==============================================================================
# 1. Precondition and boundary checks (before any write or remote call)
# ==============================================================================
setup
git checkout -q -b feat/other
run
expect_rc_and_line 4 'reason=must be on the main branch' 'refuses non-main branch before writes'
if [ ! -s "$FAKE/gh_calls" ] && [ ! -s "$FAKE/worker_calls" ]; then
    pass 'non-main branch makes no gh/worker calls'
else
    fail 'non-main branch made calls'
fi

setup
git checkout -q --detach HEAD
run
expect_rc_and_line 4 'reason=must be on the main branch' 'refuses detached HEAD before writes'

setup
git remote set-url --push origin "git@github.com:other/widgets.git"
run
expect_rc_and_line 4 'reason=origin fetch and push URLs point to different repositories' 'refuses mismatched fetch and push repositories'
if [ ! -s "$FAKE/gh_calls" ]; then
    pass 'mismatched origin makes no gh calls'
else
    fail 'mismatched origin made gh calls'
fi

setup
git remote set-url origin "https://github.com/acme/widgets.git"
git remote set-url --push origin "git@github.com:acme/widgets.git"
# Same repo over different protocols is accepted (up_to_date check reaches origin via push URL? fetch fails on https, so use ssh+git@)
git remote set-url origin "ssh://git@github.com/acme/widgets.git"
run
expect_rc_and_line 0 'status=up_to_date' 'accepts fetch and push URLs pointing to the same repository'

setup
test_user='fakeuser'
test_token='faketoken'
printf -v bad_url '%s://%s:%s@%s' https "$test_user" "$test_token" 'bad.invalid/onlyone'
git remote set-url origin "$bad_url"
run
expect_rc_and_line 4 'reason=unsupported origin push URL' 'rejects unsupported origin URL'
if ! grep -Fq "$test_user" <<<"$OUT" && ! grep -Fq "$test_token" <<<"$OUT" && ! grep -Fq 'bad.invalid' <<<"$OUT"; then
    pass 'unsupported origin URL error does not print remote URL or credentials'
else
    fail "unsupported origin URL leaked URL/credentials: $OUT"
fi

# Usage and help
RC=0; OUT="$(bash "$SCRIPT" --help 2>&1)" || RC=$?
if [ "$RC" -eq 0 ] && grep -Fq 'never deletes or discards' <<<"$OUT" && ! grep -Fq -- '--wait-seconds' <<<"$OUT"; then
    pass '--help documents non-destructive behavior and only lists --agent'
else
    fail "--help output (rc=$RC: $OUT)"
fi
for bad in '--agent unknown' '--unknown' '--wait-seconds 5' '--register-seconds 5' '--poll-seconds 0' '--agent'; do
    RC=0
    # shellcheck disable=SC2086
    bash "$SCRIPT" $bad >/dev/null 2>&1 || RC=$?
    if [ "$RC" -eq 2 ]; then pass "usage error: $bad"; else fail "usage error: $bad (rc=$RC)"; fi
done

# ==============================================================================
# 2. Nothing to deliver, behind main, leftover branch cleanup
# ==============================================================================
setup
printf 'unstaged\n' >> base.txt
run
expect_rc_and_line 0 'status=up_to_date' 'up_to_date when main matches origin/main'
if [ ! -s "$FAKE/worker_calls" ] && [ ! -s "$FAKE/gh_calls" ]; then
    pass 'up_to_date calls neither AI nor gh'
else
    fail 'up_to_date unexpectedly called AI or gh'
fi
if grep -Fq 'run git add first' <<<"$OUT"; then
    pass 'up_to_date hints git add when unstaged changes remain'
else
    fail 'up_to_date hints git add when unstaged changes remain'
fi

# Behind origin/main + leftover merged clean-workspace branch (simulates post-merge crash)
setup
printf 'c1\n' > c1.txt; git add c1.txt; git commit -q -m 'feat: first change'
c1_sha="$(git rev-parse HEAD)"
git push -q origin "${c1_sha}:refs/heads/clean-workspace"
# Simulate GitHub merging clean-workspace into origin/main, then crash before sync & delete.
merge_tmp="${TMP_DIR}/post-merge-sim"
git clone -q "$FAKE_ORIGIN" "$merge_tmp"
git -C "$merge_tmp" config user.email test-fixture.invalid
git -C "$merge_tmp" config user.name t
git -C "$merge_tmp" checkout -q main
git -C "$merge_tmp" merge --no-ff --no-edit "$c1_sha" >/dev/null
merged_sha="$(git -C "$merge_tmp" rev-parse HEAD)"
git -C "$merge_tmp" push -q origin main
rm -rf "$merge_tmp"
run
expect_rc_and_line 0 'status=up_to_date' 'post-merge interrupted run converges cleanly on rerun'
if grep -q '^local_main=synced' <<<"$OUT" && grep -q '^branch_cleanup=deleted' <<<"$OUT" \
    && [ "$(git rev-parse HEAD)" = "$merged_sha" ] \
    && [ -z "$(git ls-remote --heads origin refs/heads/clean-workspace)" ]; then
    pass 'post-merge rerun fast-forwards local main and deletes leftover remote branch'
else
    fail "post-merge rerun state mismatch: $OUT"
fi

# Behind origin/main with NO leftover branch -> fast-forwards local main
setup
push_remote_main_commit remote.txt 'from-remote' 'chore: remote update'
remote_sha="$(git -C "$FAKE_ORIGIN" rev-parse main)"
run
expect_rc_and_line 0 'local_main=synced' 'behind main fast-forwards to origin/main'
if [ "$(git rev-parse HEAD)" = "$remote_sha" ]; then
    pass 'local main updated to remote tip'
else
    fail 'local main did not advance to remote tip'
fi

# 2b. Conditional remote branch delete: another clone moves clean-workspace between check and delete -> branch survives!
setup
printf 'c1\n' > c1.txt; git add c1.txt; git commit -q -m 'feat: merged earlier'
c1_sha="$(git rev-parse HEAD)"
git push -q origin main
git push -q origin "${c1_sha}:refs/heads/clean-workspace"
cat > "$FAKE/before_receive_pack" <<'HOOK'
#!/usr/bin/env bash
set -euo pipefail
other="$(mktemp -d)"
git clone -q "$FAKE_ORIGIN" "$other"
git -C "$other" config user.email test-fixture.invalid
git -C "$other" config user.name t
git -C "$other" checkout -q clean-workspace
printf 'unmerged work from another clone\n' > "$other/other.txt"
git -C "$other" add other.txt
git -C "$other" commit -q -m 'feat: concurrent unmerged commit'
git -C "$other" rev-parse HEAD > "$FAKE/moved_sha"
git -C "$other" push -q origin clean-workspace
rm -rf "$other"
HOOK
run
expect_rc_and_line 0 'status=up_to_date' 'up_to_date succeeds when leftover remote branch moved before delete'
moved_sha="$(cat "$FAKE/moved_sha")"
if grep -q '^branch_cleanup=kept:' <<<"$OUT" \
    && [ "$(git -C "$FAKE_ORIGIN" rev-parse --verify refs/heads/clean-workspace)" = "$moved_sha" ]; then
    pass 'conditional delete preserves remote branch moved by another clone between check and delete'
else
    fail "moved remote branch was not preserved (out=${OUT//$'\n'/ | })"
fi

# 2c. Conditional remote branch delete: already deleted on origin between check and delete -> reports deleted
setup
printf 'c1\n' > c1.txt; git add c1.txt; git commit -q -m 'feat: merged earlier'
c1_sha="$(git rev-parse HEAD)"
git push -q origin main
git push -q origin "${c1_sha}:refs/heads/clean-workspace"
cat > "$FAKE/before_receive_pack" <<'HOOK'
#!/usr/bin/env bash
set -euo pipefail
git -C "$FAKE_ORIGIN" update-ref -d refs/heads/clean-workspace
HOOK
run
expect_rc_and_line 0 'branch_cleanup=deleted' 'already-deleted remote branch still reports branch_cleanup=deleted'

# 2d. Ignored local file colliding with newly tracked file on origin/main (behind main sync):
#     ignored file survives with its content and HEAD stays untouched.
setup
printf 'ignored-secret.txt\n' > .gitignore
git add .gitignore; git commit -q -m 'chore: ignore local file'; git push -q origin main
base_sha="$(git rev-parse HEAD)"
tmp_ign="${TMP_DIR}/ign-push-${case_number}"
git clone -q "$FAKE_ORIGIN" "$tmp_ign"
git -C "$tmp_ign" config user.email test-fixture.invalid
git -C "$tmp_ign" config user.name t
printf 'from-origin\n' > "$tmp_ign/ignored-secret.txt"
git -C "$tmp_ign" add -f ignored-secret.txt
git -C "$tmp_ign" commit -q -m 'feat: start tracking ignored-secret.txt'
git -C "$tmp_ign" push -q origin main
rm -rf "$tmp_ign"
printf 'my-ignored-content\n' > ignored-secret.txt
git config merge.autoStash true
run
expect_rc_and_line 0 'local_main=unsynced' 'behind sync refuses to overwrite colliding ignored file'
if [ "$(git rev-parse HEAD)" = "$base_sha" ] \
    && [ "$(cat ignored-secret.txt)" = 'my-ignored-content' ] \
    && [ -z "$(git stash list)" ]; then
    pass 'colliding ignored file and HEAD survive behind sync without autostashing'
else
    fail 'colliding ignored file was overwritten or stashed during behind sync'
fi

# ==============================================================================
# 3. Staged commit planning & validation (fake container-worker.sh)
# ==============================================================================
# 3a. Warnings stop without committing anything
setup
printf 'api_key = "secret"\n' > secret.txt
git add secret.txt
head_before="$(git rev-parse HEAD)"
tree_before="$(git write-tree)"
worker_plan '{"commits":[{"subject":"feat: add secret","body":"","files":["secret.txt"]}],"warnings":["secret.txt: possible API key"]}'
run
expect_rc_and_line 4 'reason=AI reported pre-commit warnings' 'warnings stop before committing'
if [ "$(git rev-parse HEAD)" = "$head_before" ] && [ "$(git write-tree)" = "$tree_before" ] \
    && grep -Fq 'possible API key' <<<"$OUT" && [ "$(cat "$FAKE/worker_log_env")" = '/dev/null' ]; then
    pass 'warnings leave HEAD and index unchanged and isolate worker log to /dev/null'
else
    fail 'warnings changed state or missed output/log isolation'
fi

# 3b. Validation failures: missing path, duplicate path, extra path, invalid JSON, bad CC subject, multiline subject
for bad_case in \
    'missing|{"commits":[{"subject":"feat: a","body":"","files":["a.txt"]}],"warnings":[]}' \
    'duplicate|{"commits":[{"subject":"feat: a","body":"","files":["a.txt","b.txt"]},{"subject":"fix: b","body":"","files":["b.txt"]}],"warnings":[]}' \
    'extra|{"commits":[{"subject":"feat: a","body":"","files":["a.txt","b.txt","c.txt"]}],"warnings":[]}' \
    'invalid-json|not json at all' \
    'bad-cc|{"commits":[{"subject":"Added files","body":"","files":["a.txt","b.txt"]}],"warnings":[]}' \
    'bad-type|{"commits":[{"subject":"wip: temp","body":"","files":["a.txt","b.txt"]}],"warnings":[]}' \
    'multiline|{"commits":[{"subject":"feat: line1\nline2","body":"","files":["a.txt","b.txt"]}],"warnings":[]}'; do
    name="${bad_case%%|*}"
    payload="${bad_case#*|}"
    setup
    printf 'a\n' > a.txt; printf 'b\n' > b.txt
    git add a.txt b.txt
    head_before="$(git rev-parse HEAD)"
    tree_before="$(git write-tree)"
    worker_plan "$payload"
    run
    expect_rc_and_line 4 'status=stopped' "invalid AI plan rejected: $name"
    if [ "$(git rev-parse HEAD)" = "$head_before" ] && [ "$(git write-tree)" = "$tree_before" ]; then
        pass "invalid AI plan ($name) leaves HEAD and index untouched"
    else
        fail "invalid AI plan ($name) mutated repo"
    fi
done

# 3c. AI unavailable (container-worker.sh fails)
setup
printf 'a\n' > a.txt; git add a.txt
head_before="$(git rev-parse HEAD)"
tree_before="$(git write-tree)"
echo 2 > "$FAKE/worker_fail_code"
printf 'container-worker.sh: Docker is unavailable\n' > "$FAKE/worker_stderr"
run --agent codex
expect_rc_and_line 4 'reason=AI commit planning failed (agent=codex)' 'AI unavailable stops cleanly with selected agent'
if [ "$(git rev-parse HEAD)" = "$head_before" ] && [ "$(git write-tree)" = "$tree_before" ] \
    && grep -Fq 'Docker is unavailable' <<<"$OUT" \
    && grep -Fq 'review --agent codex' "$FAKE/worker_calls"; then
    pass 'AI unavailable shows guidance, forwards --agent codex, and leaves state intact'
else
    fail 'AI unavailable did not forward agent or preserve state'
fi

# 3d. Default agent is claude, --agent agy and --agent codex are forwarded,
#     and the prompt allows read/search commands while forbidding writes, network, and tests,
#     and limits "warnings" to findings in the staged content.
setup
printf 'a\n' > a.txt; git add a.txt
worker_plan '{"commits":[],"warnings":["check"]}'
run
if grep -Fq 'review --agent claude' "$FAKE/worker_calls"; then
    pass 'default --agent is claude'
else
    fail 'default --agent is not claude'
fi
: > "$FAKE/worker_calls"
run --agent agy
if grep -Fq 'review --agent agy' "$FAKE/worker_calls"; then
    pass '--agent agy is forwarded'
else
    fail '--agent agy not forwarded'
fi
: > "$FAKE/worker_calls"
run --agent codex
if grep -Fq 'review --agent codex' "$FAKE/worker_calls"; then
    pass '--agent codex is forwarded'
else
    fail '--agent codex not forwarded'
fi
if ! grep -qiE 'do not (attempt to )?(edit files or )?run commands|never run commands' "$FAKE/last-prompt.txt" \
    && grep -Fq 'shell commands that only read or search files' "$FAKE/last-prompt.txt" \
    && grep -Fq 'Do NOT edit or write files, access the network, or run tests' "$FAKE/last-prompt.txt"; then
    pass 'planning prompt allows read/search commands for codex while forbidding writes, network, and tests'
else
    fail "planning prompt command rules mismatch: $(head -n 5 "$FAKE/last-prompt.txt")"
fi
if grep -Fq 'Use "warnings" ONLY for findings in the staged content' "$FAKE/last-prompt.txt"; then
    pass 'planning prompt restricts warnings strictly to staged content findings'
else
    fail 'planning prompt missing warnings scope restriction'
fi
if ! grep -Fq '/git-commit' "$FAKE/last-prompt.txt" \
    && grep -Fq 'secrets, credentials, API keys, and tokens' "$FAKE/last-prompt.txt" \
    && grep -Fq 'personal information (email addresses, personal names, phone numbers)' "$FAKE/last-prompt.txt" \
    && grep -Fq 'host names and IP addresses of private, home, or company networks' "$FAKE/last-prompt.txt" \
    && grep -Fq 'absolute file paths that contain a user name' "$FAKE/last-prompt.txt" \
    && grep -Fq 'URLs and domain names of public websites' "$FAKE/last-prompt.txt" \
    && grep -Fq 'reserved example domains' "$FAKE/last-prompt.txt" \
    && grep -Fq 'generic system paths without a user name' "$FAKE/last-prompt.txt"; then
    pass 'planning prompt reports sensitive items and excludes public websites, example domains, and generic system paths'
else
    fail 'planning prompt pre-commit check categories mismatch'
fi

# 3e. Index or HEAD changed while AI was running -> stop without committing
setup
printf 'a\n' > a.txt; git add a.txt
worker_plan '{"commits":[{"subject":"feat: add a","body":"","files":["a.txt"]}],"warnings":[]}'
cat > "$FAKE/worker_hook" <<'HOOK'
#!/usr/bin/env bash
printf 'changed\n' > extra.txt
git add extra.txt
HOOK
head_before="$(git rev-parse HEAD)"
run
expect_rc_and_line 4 'reason=HEAD or staged index changed while AI was planning commits' 'stops if index changed during AI run'
if [ "$(git rev-parse HEAD)" = "$head_before" ]; then
    pass 'no commit created when index drifted'
else
    fail 'commit created despite index drift'
fi

setup
printf 'a\n' > a.txt; git add a.txt
worker_plan '{"commits":[{"subject":"feat: add a","body":"","files":["a.txt"]}],"warnings":[]}'
cat > "$FAKE/worker_hook" <<'HOOK'
#!/usr/bin/env bash
git commit -q --allow-empty -m 'chore: concurrent commit'
HOOK
run
expect_rc_and_line 4 'reason=HEAD or staged index changed while AI was planning commits' 'stops if HEAD changed during AI run'

# 3f. Splitting: modified, added, deleted, renamed, spaces & Japanese filename, partially staged file,
#     and pre-commit hook failure on 2nd commit -> 1st commit kept, rest stays staged, rerun finishes!
setup
printf 'line1\nline2\n' > partial.txt
printf 'old\n' > to_delete.txt
printf 'rename me\n' > old_name.txt
git add partial.txt to_delete.txt old_name.txt
git commit -q -m 'chore: seed files'
git push -q origin main

# Partial stage: stage line1-edited, then change working tree further without staging.
printf 'line1-staged\nline2\n' > partial.txt
git add partial.txt
printf 'line1-staged\nline2-unstaged\n' > partial.txt

# Delete, rename, and Japanese + space new file
git rm -q to_delete.txt
git mv old_name.txt new_name.txt
printf '日本語\n' > 'メモ ファイル.txt'
git add 'メモ ファイル.txt'
printf 'untracked\n' > untracked.txt

# Pre-commit hook fails ONLY on the 2nd commit (when new_name.txt is staged), controlled by a flag file.
mkdir -p .git/hooks
cat > .git/hooks/pre-commit <<'HOOK'
#!/usr/bin/env bash
if [ -f "$FAKE/fail_second_commit" ] && git diff --cached --name-only | grep -qxF 'new_name.txt'; then
    printf 'simulated pre-commit hook failure\n' >&2
    exit 1
fi
HOOK
chmod +x .git/hooks/pre-commit
: > "$FAKE/fail_second_commit"

worker_plan "$(jq -cn '{
    commits: [
        {subject: "feat: update partial and add note", body: "Line 1\n# preserved heading", files: ["partial.txt", "メモ ファイル.txt"]},
        {subject: "refactor: remove old file and rename", body: "", files: ["to_delete.txt", "old_name.txt", "new_name.txt"]}
    ],
    warnings: []
}')"
run
expect_rc_and_line 4 'reason=git commit failed at commit 2/2' 'hook failure on 2nd commit stops cleanly'
if [ "$(git log -1 --format=%s)" = 'feat: update partial and add note' ] \
    && [ "$(git show HEAD:partial.txt)" = $'line1-staged\nline2' ] \
    && [ "$(cat partial.txt)" = $'line1-staged\nline2-unstaged' ] \
    && [ "$(cat untracked.txt)" = 'untracked' ]; then
    pass '1st commit kept, partial unstaged hunk and untracked file untouched'
else
    fail '1st commit or working tree state mismatch after 2nd commit failure'
fi
remaining_staged="$(git diff --cached --name-only --no-renames | LC_ALL=C sort | paste -sd, -)"
if [ "$remaining_staged" = 'new_name.txt,old_name.txt,to_delete.txt' ]; then
    pass 'remaining files stay staged after 2nd commit failure'
else
    fail "remaining staged mismatch: $remaining_staged"
fi

# Clear hook failure and rerun: AI sees only the 3 remaining paths, commits 2nd unit, then delivers!
rm -f "$FAKE/fail_second_commit"
worker_plan '{"commits":[{"subject":"refactor: remove old file and rename","body":"","files":["to_delete.txt","old_name.txt","new_name.txt"]}],"warnings":[]}'
run
expect_rc_and_line 0 'status=merged' 'rerun commits remaining files and completes delivery'
if git log --format=%s | grep -qxF 'refactor: remove old file and rename' \
    && git log --format=%s | grep -qxF 'feat: update partial and add note' \
    && [ "$(git show 'HEAD:メモ ファイル.txt')" = '日本語' ] \
    && [ "$(git show 'HEAD:new_name.txt')" = 'rename me' ] \
    && ! git cat-file -e HEAD:to_delete.txt 2>/dev/null \
    && [ "$(git show HEAD:partial.txt)" = $'line1-staged\nline2' ] \
    && [ "$(cat partial.txt)" = $'line1-staged\nline2-unstaged' ] \
    && [ -z "$(git diff --cached --name-only)" ]; then
    pass 'rerun commits remaining files, preserves Japanese/space paths and partial unstaged edit'
else
    fail 'rerun commit state mismatch'
fi
if git log --format=%b | grep -qxF '# preserved heading'; then
    pass 'commit body preserves lines starting with #'
else
    fail 'commit body dropped # line'
fi

# 3g. work-dir.txt isolation: even if parent session has work-dir.txt pointing to another repo,
#     clean-workspace.sh acts only on the current repository.
setup
other_repo="${TMP_DIR}/other-repo"
git init -q -b main "$other_repo"
export CLAUDE_CODE_KIT_SESSION_ID=parent-work-multi-sid
export CLAUDE_CODE_KIT_TMP_ROOT="${TMP_DIR}/session-tmp"
parent_tmp="$(bash "${REPO_DIR}/components/hooks/lib/session-paths.sh" session-tmp-dir)"
mkdir -p "$parent_tmp"
printf '%s\n' "$other_repo" > "${parent_tmp}/work-dir.txt"
printf 'x\n' > x.txt; git add x.txt
worker_plan '{"commits":[],"warnings":["stop after worker"]}'
run
if [ "$(cat "$FAKE/worker_cwd")" = "$(pwd -P)" ] \
    && [ "$(cat "$FAKE/worker_session_env")" != "$CLAUDE_CODE_KIT_SESSION_ID" ]; then
    pass 'work-dir.txt from parent session is isolated with a dedicated session id'
else
    fail 'work-dir.txt isolation failed'
fi
unset CLAUDE_CODE_KIT_SESSION_ID CLAUDE_CODE_KIT_TMP_ROOT

# 3h. Pre-commit hook visibility and CAS rollback on committed-content mutation:
#     - Hook editing only working-tree files (without staging) does NOT block the commit.
#     - Hook adding an untracked file to the commit index and exiting 0 -> commit is rolled back
#       via CAS ref update so HEAD is back at the last good commit, real index == staged tree,
#       working files untouched, and rerunning after removing the hook never delivers the extra file.
#     - Hook adding the unstaged part of a partly staged file and exiting 0 -> same rollback and
#       rerun guarantee (no commit reachable from HEAD/origin/main ever contained the unstaged part).
setup
printf 'a\n' > a.txt; printf 'b\n' > b.txt
git add a.txt b.txt
staged_tree="$(git write-tree)"
mkdir -p .git/hooks
cat > .git/hooks/pre-commit <<'HOOK'
#!/usr/bin/env bash
set -euo pipefail
git diff --cached --name-only | LC_ALL=C sort | paste -sd, - >> "$FAKE/hook_seen"
printf 'working-tree edit only\n' > a.txt
HOOK
chmod +x .git/hooks/pre-commit
worker_plan '{"commits":[{"subject":"feat: add a","body":"","files":["a.txt"]},{"subject":"feat: add b","body":"","files":["b.txt"]}],"warnings":[]}'
run
if [ "$(cat "$FAKE/hook_seen")" = $'a.txt\nb.txt' ] \
    && [ "$(git show HEAD:a.txt)" = 'a' ] \
    && [ "$(cat a.txt)" = 'working-tree edit only' ] \
    && [ "$(git write-tree)" = "$staged_tree" ]; then
    pass 'hook editing only working tree does not block commit and commits only staged content'
else
    fail "wt-only hook mismatch: seen=$(cat "$FAKE/hook_seen" 2>/dev/null || true)"
fi

# Hook adds an untracked file into the commit index and exits 0 (on commit 2, after commit 1 succeeded)
setup
printf 'a\n' > a.txt; printf 'b\n' > b.txt
git add a.txt b.txt
printf 'secret untracked\n' > untracked_by_hook.txt
staged_tree="$(git write-tree)"
mkdir -p .git/hooks
cat > .git/hooks/pre-commit <<'HOOK'
#!/usr/bin/env bash
set -euo pipefail
if git diff --cached --name-only | grep -qxF 'b.txt'; then
    git add untracked_by_hook.txt
fi
HOOK
chmod +x .git/hooks/pre-commit
worker_plan '{"commits":[{"subject":"feat: add a","body":"","files":["a.txt"]},{"subject":"feat: add b","body":"","files":["b.txt"]}],"warnings":[]}'
run
expect_rc_and_line 4 'reason=a pre-commit hook changed the committed content at commit 2/2' 'hook adding untracked file stops with rollback message'
if [ "$(git log -1 --format=%s)" = 'feat: add a' ] \
    && [ "$(git write-tree)" = "$staged_tree" ] \
    && [ "$(git diff --cached --name-only)" = 'b.txt' ] \
    && [ "$(cat untracked_by_hook.txt)" = 'secret untracked' ] \
    && ! git cat-file -e HEAD:untracked_by_hook.txt 2>/dev/null; then
    pass 'bad commit with untracked file rolled back to commit 1; real index and working file intact'
else
    fail "rollback mismatch after untracked-file hook: subject=$(git log -1 --format=%s) cached=$(git diff --cached --name-only)"
fi
rm -f .git/hooks/pre-commit
worker_plan '{"commits":[{"subject":"feat: add b","body":"","files":["b.txt"]}],"warnings":[]}'
run
if ! git log --format='' --name-only HEAD | grep -qxF 'untracked_by_hook.txt' \
    && ! git log --format='' --name-only origin/main | grep -qxF 'untracked_by_hook.txt' \
    && [ "$(cat untracked_by_hook.txt)" = 'secret untracked' ]; then
    pass 'after removing hook and rerunning, no reachable commit ever contained untracked_by_hook.txt'
else
    fail 'untracked_by_hook.txt leaked into reachable history'
fi

# Hook adds the unstaged part of a partly staged file into the commit index and exits 0
setup
printf 'line1\nline2\n' > partial.txt
git add partial.txt; git commit -q -m 'chore: seed partial'; git push -q origin main
head_before="$(git rev-parse HEAD)"
printf 'line1-staged\nline2\n' > partial.txt
git add partial.txt
printf 'line1-staged\nline2-unstaged\n' > partial.txt
staged_tree="$(git write-tree)"
mkdir -p .git/hooks
cat > .git/hooks/pre-commit <<'HOOK'
#!/usr/bin/env bash
set -euo pipefail
git add partial.txt
HOOK
chmod +x .git/hooks/pre-commit
worker_plan '{"commits":[{"subject":"feat: staged hunk only","body":"","files":["partial.txt"]}],"warnings":[]}'
run
expect_rc_and_line 4 'reason=a pre-commit hook changed the committed content at commit 1/1' 'hook staging unstaged hunk stops with rollback message'
if [ "$(git rev-parse HEAD)" = "$head_before" ] \
    && [ "$(git write-tree)" = "$staged_tree" ] \
    && [ "$(cat partial.txt)" = $'line1-staged\nline2-unstaged' ]; then
    pass 'bad commit with unstaged hunk rolled back to prev HEAD; real index and partial file intact'
else
    fail "rollback mismatch after partial-file hook: head=$(git rev-parse HEAD) tree=$(git write-tree)"
fi
rm -f .git/hooks/pre-commit
run
if ! git log -S 'line2-unstaged' --oneline HEAD | grep -q . \
    && ! git log -S 'line2-unstaged' --oneline origin/main | grep -q . \
    && [ "$(git show HEAD:partial.txt)" = $'line1-staged\nline2' ] \
    && [ "$(cat partial.txt)" = $'line1-staged\nline2-unstaged' ]; then
    pass 'after removing hook and rerunning, no reachable commit ever contained the unstaged hunk'
else
    fail 'unstaged hunk leaked into reachable history'
fi

# 3i. SIGKILL during 1st commit and during 2nd commit with a partly staged file:
#     real index stays equal to the staged tree, and rerunning completes cleanly.
setup
printf 'line1\nline2\n' > partial.txt
git add partial.txt
git commit -q -m 'chore: seed partial'
git push -q origin main
head_before="$(git rev-parse HEAD)"

printf 'line1-staged\nline2\n' > partial.txt
git add partial.txt
printf 'line1-staged\nline2-unstaged\n' > partial.txt
printf 'second\n' > second.txt
git add second.txt
staged_tree="$(git write-tree)"

mkdir -p .git/hooks
cat > .git/hooks/pre-commit <<'HOOK'
#!/usr/bin/env bash
set -euo pipefail
seen="$(git diff --cached --name-only | LC_ALL=C sort | paste -sd, -)"
printf '%s\n' "$seen" >> "$FAKE/sigkill_hook_seen"
if [ -f "$FAKE/kill_on_file" ] && [ "$seen" = "$(cat "$FAKE/kill_on_file")" ]; then
    rm -f "$FAKE/kill_on_file"
    kill -9 "$(cat "$FAKE/cw_pid")" 2>/dev/null || true
    exit 1
fi
HOOK
chmod +x .git/hooks/pre-commit

worker_plan '{"commits":[{"subject":"feat: staged hunk of partial","body":"","files":["partial.txt"]},{"subject":"feat: add second file","body":"","files":["second.txt"]}],"warnings":[]}'

# Kill during 1st commit
printf 'partial.txt\n' > "$FAKE/kill_on_file"
RC=0
(
    printf '%s\n' "$BASHPID" > "$FAKE/cw_pid"
    exec bash "$SCRIPT"
) >"$FAKE/kill1.out" 2>&1 || RC=$?
if [ "$RC" -eq 137 ] && [ "$(git rev-parse HEAD)" = "$head_before" ] \
    && [ "$(git write-tree)" = "$staged_tree" ] \
    && [ "$(cat partial.txt)" = $'line1-staged\nline2-unstaged' ]; then
    pass 'SIGKILL during 1st commit preserves HEAD, real index (= staged tree), and partial unstaged hunk'
else
    fail "SIGKILL during 1st commit failed (rc=$RC head=$(git rev-parse HEAD) tree=$(git write-tree))"
fi

# Kill during 2nd commit (commit 1 completes, commit 2 is SIGKILLed)
printf 'second.txt\n' > "$FAKE/kill_on_file"
RC=0
(
    printf '%s\n' "$BASHPID" > "$FAKE/cw_pid"
    exec bash "$SCRIPT"
) >"$FAKE/kill2.out" 2>&1 || RC=$?
if [ "$RC" -eq 137 ] \
    && [ "$(git log -1 --format=%s)" = 'feat: staged hunk of partial' ] \
    && [ "$(git show HEAD:partial.txt)" = $'line1-staged\nline2' ] \
    && [ "$(git write-tree)" = "$staged_tree" ] \
    && [ "$(git diff --cached --name-only)" = 'second.txt' ] \
    && [ "$(cat partial.txt)" = $'line1-staged\nline2-unstaged' ]; then
    pass 'SIGKILL during 2nd commit keeps 1st commit, real index (= staged tree), remaining staged file, and partial unstaged hunk'
else
    fail "SIGKILL during 2nd commit failed (rc=$RC subject=$(git log -1 --format=%s) cached=$(git diff --cached --name-only))"
fi

# Rerun after SIGKILL during 2nd commit: only second.txt is still staged; completes both commits and delivers!
worker_plan '{"commits":[{"subject":"feat: add second file","body":"","files":["second.txt"]}],"warnings":[]}'
run
if git log --format=%s | grep -qxF 'feat: add second file' \
    && git log --format=%s | grep -qxF 'feat: staged hunk of partial' \
    && [ "$(git show HEAD:partial.txt)" = $'line1-staged\nline2' ] \
    && [ "$(git show HEAD:second.txt)" = 'second' ] \
    && [ "$(git write-tree)" = "$staged_tree" ] \
    && [ -z "$(git diff --cached --name-only)" ] \
    && [ "$(cat partial.txt)" = $'line1-staged\nline2-unstaged' ]; then
    pass 'rerun after SIGKILL commits remaining unit with partial unstaged hunk intact'
else
    fail 'rerun after SIGKILL state mismatch'
fi
expect_rc_and_line 0 'status=merged' 'rerun after SIGKILL completes delivery'

# ==============================================================================
# 4. Delivery, PR content, merge-pr.sh integration, interrupts, CI fail, origin/main drift
# ==============================================================================

# 4a. Single commit + multiple commits delivery, special chars in commit message, SHA preservation,
#     stays on main, no local clean-workspace branch, remote branch deleted, unstaged/untracked kept.
setup
printf '1\n' > f1.txt; git add f1.txt
# shellcheck disable=SC2016  # literal $(...), backticks and $HOME are test data in commit messages
git commit -q -m 'feat: 日本語タイトル "quoted" $(echo nope) `bt`' -m $'body line 1\nbody line 2 with $HOME'
c1="$(git rev-parse HEAD)"
printf '2\n' > f2.txt; git add f2.txt
git commit -q -m 'fix: second logical commit' -m 'second body'
c2="$(git rev-parse HEAD)"
printf 'dirty\n' >> base.txt
printf 'untracked\n' > u.txt

run
expect_rc_and_line 0 'status=merged' 'multi-commit delivery merges with merge commit'
if grep -q '^pr=https://github.com/acme/widgets/pull/' <<<"$OUT" \
    && grep -q '^local_main=synced' <<<"$OUT" \
    && grep -q '^branch_cleanup=deleted' <<<"$OUT" \
    && [ "$(git branch --show-current)" = main ] \
    && ! git show-ref --quiet --verify refs/heads/clean-workspace \
    && [ -z "$(git ls-remote --heads origin refs/heads/clean-workspace)" ] \
    && git merge-base --is-ancestor "$c1" origin/main \
    && git merge-base --is-ancestor "$c2" origin/main \
    && [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] \
    && [ "$(git rev-parse HEAD)" != "$c2" ] \
    && [ "$(cat base.txt)" = $'base\ndirty' ] \
    && [ "$(cat u.txt)" = 'untracked' ]; then
    pass 'multi-commit merge preserves SHAs, keeps unstaged/untracked, stays on main, deletes remote branch'
else
    fail "multi-commit merge assertions failed (rc=$RC: ${OUT//$'\n'/ | })"
fi
# shellcheck disable=SC2016  # literal $(...), backticks and $HOME are expected verbatim in PR title/body
if [ "$(cat "$FAKE/pr_title")" = 'feat: 日本語タイトル "quoted" $(echo nope) `bt` (+1 more)' ] \
    && grep -Fq 'body line 2 with $HOME' "$FAKE/pr_body" \
    && grep -Fq 'fix: second logical commit' "$FAKE/pr_body" \
    && grep -Fq -- '-R github.com/acme/widgets' "$FAKE/gh_calls"; then
    pass 'PR title and body preserve Japanese, quotes, $(), backticks, commit order, and explicit -R repo'
else
    fail "PR title/body mismatch: title=$(cat "$FAKE/pr_title" 2>/dev/null || true)"
fi
if grep -q -- '--merge --match-head-commit' "$FAKE/gh_calls"; then
    pass 'merge uses --merge --match-head-commit (not squash)'
else
    fail 'merge did not use --merge --match-head-commit'
fi

# 4b. Single commit PR title has no "(+N more)" suffix
setup
printf 'solo\n' > solo.txt; git add solo.txt; git commit -q -m 'docs: single commit subject'
run
expect_rc_and_line 0 'status=merged' 'single commit delivery succeeds'
if [ "$(cat "$FAKE/pr_title")" = 'docs: single commit subject' ]; then
    pass 'single commit PR title equals the commit subject'
else
    fail "single commit PR title mismatch: $(cat "$FAKE/pr_title" 2>/dev/null || true)"
fi

# 4c. Interrupted after push (before PR creation) -> rerun creates PR and merges
setup
printf 'p\n' > p.txt; git add p.txt; git commit -q -m 'feat: pre-pushed commit'
git push -q origin HEAD:refs/heads/clean-workspace
run
expect_rc_and_line 0 'status=merged' 'interrupted after push converges on rerun'

# 4d. Interrupted during CI pending (exit 5) -> rerun reuses the same open PR, skips pr edit when unchanged, and merges
setup
printf 'p\n' > p.txt; git add p.txt; git commit -q -m 'feat: pending ci'
checks "$RUNNING"
printf -- '--wait-seconds\n0\n' > "$FAKE/merge_pr_args"
run
rm -f "$FAKE/merge_pr_args"
expect_rc_and_line 5 'status=pending' 'pending CI exits 5 with PR URL'
pr_first="$(sed -n 's/^pr=//p' <<<"$OUT")"
if [ -n "$pr_first" ]; then
    pass 'pending output includes pr=<URL>'
else
    fail 'pending output missing pr=<URL>'
fi
checks "$PASSED"
run
expect_rc_and_line 0 'status=merged' 'rerun after pending merges existing PR'
if [ "$(grep -c '^pr create' "$FAKE/gh_calls")" -eq 1 ] \
    && [ "$(grep -c '^pr edit' "$FAKE/gh_calls")" -eq 0 ] \
    && grep -qx "pr=${pr_first}" <<<"$OUT"; then
    pass 'rerun after pending reuses the same PR and skips gh pr edit when nothing changed'
else
    fail 'rerun after pending created duplicate PR or ran unnecessary pr edit'
fi

# 4e. CI failure -> not merged, PR URL shown, commits kept; fix commit + stale headRefOid ->
#     reused PR title/body updated to list all commits and merged
setup
printf 'bad\n' > app.txt; git add app.txt; git commit -q -m 'feat: broken commit' -m 'initial body'
bad_sha="$(git rev-parse HEAD)"
checks "$FAILED"
run
expect_rc_and_line 3 'status=ci_failed' 'failed CI exits 3 without merging'
pr_failed="$(sed -n 's/^pr=//p' <<<"$OUT")"
if [ -n "$pr_failed" ] && ! grep -q '^pr merge' "$FAKE/gh_calls" && [ "$(git rev-parse HEAD)" = "$bad_sha" ]; then
    pass 'failed CI prints PR URL, skips merge, and keeps local commit'
else
    fail 'failed CI state mismatch'
fi

printf 'fixed\n' > app.txt; git add app.txt; git commit -q -m 'fix: make ci pass' -m 'fix body'
fix_sha="$(git rev-parse HEAD)"
echo 2 > "$FAKE/stale_head_views"
printf '%s\n' "$bad_sha" > "$FAKE/stale_head_sha"
checks "$PASSED"
run
expect_rc_and_line 0 'status=merged' 'fix commit updates same PR and merges after stale headRefOid settles'
if [ "$(grep -c '^pr create' "$FAKE/gh_calls")" -eq 1 ] \
    && [ "$(grep -c '^pr edit' "$FAKE/gh_calls")" -eq 1 ] \
    && [ "$(cat "$FAKE/pr_title")" = 'feat: broken commit (+1 more)' ] \
    && grep -Fq 'feat: broken commit' "$FAKE/pr_body" \
    && grep -Fq 'fix: make ci pass' "$FAKE/pr_body" \
    && grep -Fq 'fix body' "$FAKE/pr_body"; then
    pass 'reused PR title and body updated to list all commits after fix commit'
else
    fail "reused PR title/body not updated: title=$(cat "$FAKE/pr_title" 2>/dev/null || true)"
fi
if grep -qx "pr=${pr_failed}" <<<"$OUT" \
    && git merge-base --is-ancestor "$bad_sha" origin/main \
    && git merge-base --is-ancestor "$fix_sha" origin/main; then
    pass 'fix commit reused PR and preserved both original and fix commit SHAs'
else
    fail 'fix commit PR reuse or SHA preservation failed'
fi

# 4e-2. If gh pr edit fails when reusing an open PR, warn on stderr and continue to merge
setup
printf 'bad\n' > app.txt; git add app.txt; git commit -q -m 'feat: first try'
checks "$FAILED"
run
printf 'fixed\n' > app.txt; git add app.txt; git commit -q -m 'fix: second try'
printf 'HTTP 502 edit failed\n' > "$FAKE/pr_edit_error"
checks "$PASSED"
run
if grep -Fq 'warning: could not update PR title/body' <<<"$OUT"; then
    pass 'pr edit failure logs warning and does not stop before merge'
else
    fail "pr edit failure did not log warning: $OUT"
fi
expect_rc_and_line 0 'status=merged' 'pr edit failure still proceeds to merge'

# 4f. Amend after failed CI -> refuses force push and shows existing PR URL
setup
printf 'v1\n' > app.txt; git add app.txt; git commit -q -m 'feat: v1'
checks "$FAILED"
run
expect_rc_and_line 3 'status=ci_failed' 'setup failed CI before amend'
pr_amend="$(sed -n 's/^pr=//p' <<<"$OUT")"
printf 'v2\n' > app.txt; git add app.txt; git commit -q --amend -m 'feat: v2 amended'
run
expect_rc_and_line 4 'reason=remote branch clean-workspace has diverged from local main' 'amended main stops without force push'
if grep -qx "pr=${pr_amend}" <<<"$OUT"; then
    pass 'diverged remote branch output includes existing PR URL'
else
    fail 'diverged remote branch output missing existing PR URL'
fi

# 4g. origin/main moved ahead (non-conflicting) -> delivered without rebase, SHAs preserved
setup
printf 'local\n' > local.txt; git add local.txt; git commit -q -m 'feat: local change'
local_sha="$(git rev-parse HEAD)"
push_remote_main_commit remote.txt 'remote content' 'feat: concurrent remote change'
run
expect_rc_and_line 0 'status=merged' 'deliver succeeds without rebase when origin/main moved without conflict'
if grep -q '^local_main=synced' <<<"$OUT" \
    && git merge-base --is-ancestor "$local_sha" main \
    && [ -f remote.txt ] && [ "$(cat remote.txt)" = 'remote content' ]; then
    pass 'local main fast-forwarded with both remote and local changes'
else
    fail 'moved origin/main non-conflicting sync failed'
fi

# 4h. origin/main moved ahead (conflicting) -> not merged, PR URL and reason shown
setup
printf 'local\n' > conflict.txt; git add conflict.txt; git commit -q -m 'feat: local side'
push_remote_main_commit conflict.txt 'remote' 'feat: remote side'
printf '.mergeable = "CONFLICTING"\n' > "$FAKE/view_override"
run
expect_rc_and_line 4 'reason=PR conflicts with main' 'conflicting PR stops without merging'
if grep -q '^pr=https://github.com/acme/widgets/pull/' <<<"$OUT" && ! grep -q '^pr merge' "$FAKE/gh_calls"; then
    pass 'conflicting PR shows PR URL and does not merge'
else
    fail 'conflicting PR missing URL or attempted merge'
fi

# 4i. Overlapping uncommitted change with concurrent origin/main update -> merged + unsynced,
#     working tree and HEAD untouched; after cleaning up, rerun syncs local main.
setup
printf 'local\n' > local.txt; git add local.txt; git commit -q -m 'feat: local change'
local_sha="$(git rev-parse HEAD)"
push_remote_main_commit overlap.txt 'remote version' 'feat: remote adds overlap.txt'
printf 'my uncommitted draft\n' > overlap.txt
run
expect_rc_and_line 0 'local_main=unsynced' 'overlapping untracked file reports merged + local_main=unsynced'
if grep -q '^status=merged' <<<"$OUT" \
    && [ "$(git rev-parse HEAD)" = "$local_sha" ] \
    && [ "$(cat overlap.txt)" = 'my uncommitted draft' ]; then
    pass 'overlapping uncommitted file and HEAD are preserved untouched'
else
    fail 'overlapping uncommitted file or HEAD was altered'
fi
rm -f overlap.txt
run
expect_rc_and_line 0 'status=up_to_date' 'rerun after clearing conflict finishes syncing local main'
if grep -q '^local_main=synced' <<<"$OUT" && [ "$(cat overlap.txt)" = 'remote version' ]; then
    pass 'rerun fast-forwards local main after conflict is cleared'
else
    fail 'rerun did not sync local main'
fi

# 4j. Ignored local file colliding with a path origin/main starts to track during PR delivery ->
#     status=merged + local_main=unsynced, ignored file and HEAD survive untouched.
setup
printf 'local-ignored.env\n' > .gitignore
git add .gitignore; git commit -q -m 'chore: add gitignore'; git push -q origin main
printf 'local\n' > local.txt; git add local.txt; git commit -q -m 'feat: local change'
local_sha="$(git rev-parse HEAD)"
tmp_ign="${TMP_DIR}/ign-pr-${case_number}"
git clone -q "$FAKE_ORIGIN" "$tmp_ign"
git -C "$tmp_ign" config user.email test-fixture.invalid
git -C "$tmp_ign" config user.name t
printf 'from-origin\n' > "$tmp_ign/local-ignored.env"
git -C "$tmp_ign" add -f local-ignored.env
git -C "$tmp_ign" commit -q -m 'feat: track local-ignored.env'
git -C "$tmp_ign" push -q origin main
rm -rf "$tmp_ign"
printf 'keep-my-ignored-env\n' > local-ignored.env
run
expect_rc_and_line 0 'local_main=unsynced' 'colliding ignored file during PR sync reports merged + local_main=unsynced'
if grep -q '^status=merged' <<<"$OUT" \
    && [ "$(git rev-parse HEAD)" = "$local_sha" ] \
    && [ "$(cat local-ignored.env)" = 'keep-my-ignored-env' ]; then
    pass 'colliding ignored file and HEAD survive PR merge sync'
else
    fail 'colliding ignored file or HEAD was altered during PR merge sync'
fi

if ((failures > 0)); then
    printf '\n%d clean-workspace test(s) failed.\n' "$failures"
    exit 1
fi
printf '\nAll clean-workspace tests passed.\n'
