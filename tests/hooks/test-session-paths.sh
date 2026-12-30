#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="${REPO_DIR}/components/hooks/lib/session-paths.sh"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

failures=0

assert_eq() {
    local actual=$1 expected=$2 description=$3
    if [ "$actual" = "$expected" ]; then
        printf 'PASS: %s\n' "$description"
    else
        printf 'FAIL: %s (expected %q, got %q)\n' "$description" "$expected" "$actual"
        failures=$((failures + 1))
    fi
}

# Two throwaway git repositories (and one non-repo dir) for per-repo resolution (issue #515).
REPO_A="${TMP_DIR}/repo-a"
REPO_B="${TMP_DIR}/repo-b"
NO_REPO="${TMP_DIR}/no-repo"
mkdir -p "$REPO_A" "$REPO_B" "$NO_REPO"
git -C "$REPO_A" init -q
git -C "$REPO_B" init -q
# shellcheck source=components/hooks/lib/session-id.sh
. "${REPO_DIR}/components/hooks/lib/session-id.sh"
KEY_A="$(repo_key_resolve "$REPO_A")"
KEY_B="$(repo_key_resolve "$REPO_B")"

run_in() {
    local dir=$1
    shift
    (cd "$dir" && "$@")
}

# --- repo-key format and resolution ---
case "$KEY_A" in
    repo-a-????????) printf 'PASS: %s\n' 'repo-key has <basename>-<hash8> form' ;;
    *) printf 'FAIL: repo-key form (got %q)\n' "$KEY_A"; failures=$((failures + 1)) ;;
esac
assert_eq "$(repo_key_resolve "$REPO_A")" "$KEY_A" 'repo-key is stable across repeated calls'
mkdir -p "${REPO_A}/sub/dir"
assert_eq "$(repo_key_resolve "${REPO_A}/sub/dir")" "$KEY_A" 'repo-key from a subdirectory equals the repo root key'
if [ "$KEY_A" = "$KEY_B" ]; then
    printf 'FAIL: %s\n' 'distinct repositories must have distinct repo-keys'
    failures=$((failures + 1))
else
    printf 'PASS: %s\n' 'distinct repositories have distinct repo-keys'
fi
if repo_key_resolve "$NO_REPO" >/dev/null; then
    printf 'FAIL: %s\n' 'repo_key_resolve must fail outside a repository'
    failures=$((failures + 1))
else
    printf 'PASS: %s\n' 'repo_key_resolve fails outside a repository'
fi

# --- session-approved: default formula ---
base_env=(env -u CLAUDE_CODE_KIT_SESSION_DIR -u CLAUDE_CODE_KIT_SESSION_APPROVED_FILE
          CLAUDE_CODE_KIT_SESSION_ID="sid1" CLAUDE_CODE_KIT_STATE_HOME="${TMP_DIR}/state")
out=$(run_in "$REPO_A" "${base_env[@]}" bash "$SCRIPT" session-approved)
assert_eq "$out" "${TMP_DIR}/state/sessions/sid1/${KEY_A}/session-approved" \
    'session-approved: default formula is per-repo and honors CLAUDE_CODE_KIT_STATE_HOME'
out2=$(run_in "${REPO_A}/sub/dir" "${base_env[@]}" bash "$SCRIPT" session-approved)
assert_eq "$out2" "$out" 'session-approved: repeated calls in one repository return the same path'
out_b=$(run_in "$REPO_B" "${base_env[@]}" bash "$SCRIPT" session-approved)
assert_eq "$out_b" "${TMP_DIR}/state/sessions/sid1/${KEY_B}/session-approved" \
    'session-approved: a second repository in the same session gets a distinct path'

# --- outside a repository: no path, exit non-zero ---
if run_in "$NO_REPO" "${base_env[@]}" bash "$SCRIPT" session-approved >/dev/null 2>&1; then
    printf 'FAIL: %s\n' 'session-approved outside a repository should exit non-zero'
    failures=$((failures + 1))
else
    printf 'PASS: %s\n' 'session-approved outside a repository exits non-zero'
fi
if run_in "$NO_REPO" "${base_env[@]}" bash "$SCRIPT" session-tmp-dir >/dev/null 2>&1; then
    printf 'FAIL: %s\n' 'session-tmp-dir outside a repository should exit non-zero'
    failures=$((failures + 1))
else
    printf 'PASS: %s\n' 'session-tmp-dir outside a repository exits non-zero'
fi

# --- session-approved: CLAUDE_CODE_KIT_SESSION_DIR override ---
out=$(run_in "$REPO_A" env CLAUDE_CODE_KIT_SESSION_ID="sid1" \
      CLAUDE_CODE_KIT_SESSION_DIR="${TMP_DIR}/custom-session-dir" \
      bash "$SCRIPT" session-approved)
assert_eq "$out" "${TMP_DIR}/custom-session-dir/session-approved" \
    'session-approved: CLAUDE_CODE_KIT_SESSION_DIR override is honored'

# --- session-approved: CLAUDE_CODE_KIT_SESSION_APPROVED_FILE override (highest priority, no repo needed) ---
out=$(run_in "$NO_REPO" env CLAUDE_CODE_KIT_SESSION_ID="sid1" \
      CLAUDE_CODE_KIT_SESSION_DIR="${TMP_DIR}/custom-session-dir" \
      CLAUDE_CODE_KIT_SESSION_APPROVED_FILE="${TMP_DIR}/explicit-file" \
      bash "$SCRIPT" session-approved)
assert_eq "$out" "${TMP_DIR}/explicit-file" \
    'session-approved: CLAUDE_CODE_KIT_SESSION_APPROVED_FILE overrides everything else'

# --- session-tmp-dir: default root ---
out=$(run_in "$REPO_A" env -u CLAUDE_CODE_KIT_TMP_ROOT \
      CLAUDE_CODE_KIT_SESSION_ID="sid2" \
      bash "$SCRIPT" session-tmp-dir)
assert_eq "$out" "/tmp/claude-code-kit/sid2/${KEY_A}" \
    'session-tmp-dir: default root is /tmp/claude-code-kit with <sid>/<repo-key>'
out_b=$(run_in "$REPO_B" env -u CLAUDE_CODE_KIT_TMP_ROOT \
      CLAUDE_CODE_KIT_SESSION_ID="sid2" \
      bash "$SCRIPT" session-tmp-dir)
assert_eq "$out_b" "/tmp/claude-code-kit/sid2/${KEY_B}" \
    'session-tmp-dir: a second repository gets a distinct tmp dir'

# --- session-tmp-dir: CLAUDE_CODE_KIT_TMP_ROOT override ---
out=$(run_in "$REPO_A" env CLAUDE_CODE_KIT_SESSION_ID="sid2" \
      CLAUDE_CODE_KIT_TMP_ROOT="${TMP_DIR}/tmproot" \
      bash "$SCRIPT" session-tmp-dir)
assert_eq "$out" "${TMP_DIR}/tmproot/sid2/${KEY_A}" \
    'session-tmp-dir: CLAUDE_CODE_KIT_TMP_ROOT override is honored'

# --- invoked through a symlink (mirrors the installed ~/.claude/hooks/lib/... path) ---
SYMLINK_DIR="${TMP_DIR}/installed/hooks/lib"
mkdir -p "$SYMLINK_DIR"
ln -s "$SCRIPT" "${SYMLINK_DIR}/session-paths.sh"
out=$(run_in "$REPO_A" env -u CLAUDE_CODE_KIT_TMP_ROOT CLAUDE_CODE_KIT_SESSION_ID="sid3" bash "${SYMLINK_DIR}/session-paths.sh" session-tmp-dir)
assert_eq "$out" "/tmp/claude-code-kit/sid3/${KEY_A}" \
    'resolves correctly when invoked through a symlink (installed-path simulation)'

# --- session-verified / approved-scope (issue #516) ---
out=$(run_in "$REPO_A" "${base_env[@]}" bash "$SCRIPT" session-verified)
assert_eq "$out" "${TMP_DIR}/state/sessions/sid1/${KEY_A}/session-approved.verified" \
    'session-verified: marker sits beside the per-repo session-approved'
out=$(run_in "$REPO_A" "${base_env[@]}" bash "$SCRIPT" delivery-snapshot)
assert_eq "$out" "${TMP_DIR}/state/sessions/sid1/${KEY_A}/session-approved.verified.delivery-snapshot" \
    'delivery-snapshot: sits beside the marker so the hook marker protection covers it (issue #517)'
out=$(run_in "$REPO_A" env CLAUDE_CODE_KIT_SESSION_ID="sid1" \
      CLAUDE_CODE_KIT_SESSION_APPROVED_FILE="${TMP_DIR}/explicit-file" \
      bash "$SCRIPT" session-verified)
assert_eq "$out" "${TMP_DIR}/explicit-file.verified" \
    'session-verified: follows the CLAUDE_CODE_KIT_SESSION_APPROVED_FILE override'
out=$(run_in "$REPO_A" env CLAUDE_CODE_KIT_SESSION_ID="sid2" \
      CLAUDE_CODE_KIT_TMP_ROOT="${TMP_DIR}/tmproot" bash "$SCRIPT" approved-scope)
assert_eq "$out" "${TMP_DIR}/tmproot/sid2/${KEY_A}/approved-scope.txt" \
    'approved-scope: lives in the per-repo session tmp dir'
if run_in "$NO_REPO" "${base_env[@]}" bash "$SCRIPT" session-verified >/dev/null 2>&1; then
    printf 'FAIL: %s\n' 'session-verified outside a repository should exit non-zero'
    failures=$((failures + 1))
else
    printf 'PASS: %s\n' 'session-verified outside a repository exits non-zero'
fi

# --- Codex: hook side and Bash-tool side name the same session (issue #541) ---
# The Bash tool only has CODEX_THREAD_ID; a Codex hook only has payload.session_id (same value).
CODEX_THREAD="codex-thread-fixture-0001"
bash_side=$(run_in "$REPO_A" env -u CLAUDE_CODE_KIT_SESSION_ID -u CLAUDE_CODE_SESSION_ID \
    -u CLAUDE_CODE_KIT_SESSION_DIR -u CLAUDE_CODE_KIT_SESSION_APPROVED_FILE \
    CODEX_THREAD_ID="$CODEX_THREAD" CLAUDE_CODE_KIT_STATE_HOME="${TMP_DIR}/state" \
    bash "$SCRIPT" session-approved)
mkdir -p "${TMP_DIR}/.codex/hooks" "${TMP_DIR}/.claude/hooks"
for agent_dir in .codex .claude; do
    # shellcheck disable=SC2016  # the probe script must expand $(cat) itself, not this shell
    printf '%s\n' '#!/usr/bin/env bash' \
        ". \"${REPO_DIR}/components/hooks/lib/session-id.sh\"" \
        'session_id_resolve "$(cat)"' > "${TMP_DIR}/${agent_dir}/hooks/resolve-probe.sh"
done
payload=$(jq -cn --arg id "$CODEX_THREAD" '{session_id:$id}')
codex_hook_id=$(printf '%s' "$payload" | env -u CLAUDE_CODE_KIT_SESSION_ID -u CLAUDE_CODE_SESSION_ID -u CODEX_THREAD_ID \
    bash "${TMP_DIR}/.codex/hooks/resolve-probe.sh")
assert_eq "${TMP_DIR}/state/sessions/${codex_hook_id}/${KEY_A}/session-approved" "$bash_side" \
    'codex: hook-side session id (payload.session_id) matches the Bash-tool-side state path'
claude_hook_id=$(printf '%s' "$payload" | env -u CLAUDE_CODE_KIT_SESSION_ID -u CLAUDE_CODE_SESSION_ID -u CODEX_THREAD_ID \
    bash "${TMP_DIR}/.claude/hooks/resolve-probe.sh")
assert_eq "$claude_hook_id" "$CODEX_THREAD" \
    'claude: a hook outside .codex/hooks keeps payload.session_id as is'
env_hook_id=$(printf '%s' "$payload" | env -u CLAUDE_CODE_KIT_SESSION_ID -u CODEX_THREAD_ID CLAUDE_CODE_SESSION_ID="env-sid" \
    bash "${TMP_DIR}/.codex/hooks/resolve-probe.sh")
assert_eq "$env_hook_id" "env-sid" 'codex path: CLAUDE_CODE_SESSION_ID still wins over payload.session_id'

# --- no session id (such as an agy parent): fail instead of returning a path that changes per call (issue #658) ---
no_id_env=(env -u CLAUDE_CODE_KIT_SESSION_ID -u CLAUDE_CODE_SESSION_ID -u CODEX_THREAD_ID
           -u CLAUDE_CODE_KIT_SESSION_DIR -u CLAUDE_CODE_KIT_SESSION_APPROVED_FILE)
for mode in session-approved session-verified delivery-snapshot session-tmp-dir approved-scope; do
    rc=0
    out=$(run_in "$REPO_A" "${no_id_env[@]}" bash "$SCRIPT" "$mode" 2>"${TMP_DIR}/err") || rc=$?
    assert_eq "${rc}:${out}" '1:' "no session id: ${mode} fails without printing a path"
    if grep -q 'CLAUDE_CODE_KIT_SESSION_ID' "${TMP_DIR}/err"; then
        printf 'PASS: no session id: %s names the remedy\n' "$mode"
    else
        printf 'FAIL: no session id: %s names the remedy\n' "$mode"
        failures=$((failures + 1))
    fi
done
out=$(run_in "$REPO_A" "${no_id_env[@]}" CLAUDE_CODE_KIT_SESSION_APPROVED_FILE="${TMP_DIR}/explicit-file" bash "$SCRIPT" session-approved)
assert_eq "$out" "${TMP_DIR}/explicit-file" 'no session id: an explicit approval file still works'
out=$(run_in "$REPO_A" "${no_id_env[@]}" CLAUDE_CODE_KIT_SESSION_DIR="${TMP_DIR}/custom-session-dir" bash "$SCRIPT" session-approved)
assert_eq "$out" "${TMP_DIR}/custom-session-dir/session-approved" 'no session id: an explicit session dir still works'

# --- a linked worktree named by the session's work-dir.txt uses the main checkout's state (issue #759) ---
WT_MAIN="${TMP_DIR}/wt-main"
WT_ONE="${TMP_DIR}/wt-one"
WT_TWO="${TMP_DIR}/wt-two"
add_commit() {
    git -C "$1" -c user.name=t -c user.email=test-fixture.invalid commit -q --allow-empty -m init
}
git init -q "$WT_MAIN"
add_commit "$WT_MAIN"
git -C "$WT_MAIN" worktree add -q --detach "$WT_ONE"
git -C "$WT_MAIN" worktree add -q --detach "$WT_TWO"
mkdir -p "${WT_ONE}/sub/dir"

wt_paths() { # <directory> <session-id> <mode>
    run_in "$1" env -u CLAUDE_CODE_KIT_SESSION_DIR -u CLAUDE_CODE_KIT_SESSION_APPROVED_FILE \
        CLAUDE_CODE_KIT_SESSION_ID="$2" CLAUDE_CODE_KIT_STATE_HOME="${TMP_DIR}/state" \
        CLAUDE_CODE_KIT_TMP_ROOT="${TMP_DIR}/tmproot" bash "$SCRIPT" "$3"
}
wt_tmp_dir() { # <directory> <session-id>: the directory's own state, whatever work-dir.txt says
    printf '%s/tmproot/%s/%s' "$TMP_DIR" "$2" "$(repo_key_resolve "$1")"
}
WT_RECORD="$(wt_tmp_dir "$WT_MAIN" wt-sid)/work-dir.txt"
mkdir -p "$(dirname "$WT_RECORD")"

assert_eq "$(wt_paths "$WT_ONE" wt-sid session-tmp-dir)" "$(wt_tmp_dir "$WT_ONE" wt-sid)" \
    'worktree: without work-dir.txt it keeps its own state'

printf '%s\n' "$WT_ONE" > "$WT_RECORD"
for mode in session-tmp-dir approved-scope session-approved session-verified delivery-snapshot; do
    assert_eq "$(wt_paths "$WT_ONE" wt-sid "$mode")" "$(wt_paths "$WT_MAIN" wt-sid "$mode")" \
        "worktree: ${mode} is the main checkout's when work-dir.txt names the worktree"
done
assert_eq "$(wt_paths "$WT_MAIN" wt-sid session-tmp-dir)" "$(wt_tmp_dir "$WT_MAIN" wt-sid)" \
    'worktree: the main checkout keeps its own state'
assert_eq "$(wt_paths "${WT_ONE}/sub/dir" wt-sid session-tmp-dir)" "$(wt_tmp_dir "$WT_MAIN" wt-sid)" \
    'worktree: a subdirectory resolves like the worktree root'
assert_eq "$(wt_paths "$WT_TWO" wt-sid session-tmp-dir)" "$(wt_tmp_dir "$WT_TWO" wt-sid)" \
    'worktree: a worktree that work-dir.txt does not name keeps its own state'
assert_eq "$(wt_paths "$WT_ONE" other-sid session-tmp-dir)" "$(wt_tmp_dir "$WT_ONE" other-sid)" \
    'worktree: the work-dir.txt of another session is not used'

# Two concurrent /work-multi sessions, each with its own worktree.
mkdir -p "$(wt_tmp_dir "$WT_MAIN" wt-sid-2)"
printf '%s\n' "$WT_TWO" > "$(wt_tmp_dir "$WT_MAIN" wt-sid-2)/work-dir.txt"
assert_eq "$(wt_paths "$WT_ONE" wt-sid session-tmp-dir) $(wt_paths "$WT_TWO" wt-sid-2 session-tmp-dir)" \
    "$(wt_tmp_dir "$WT_MAIN" wt-sid) $(wt_tmp_dir "$WT_MAIN" wt-sid-2)" \
    'worktree: concurrent sessions each find their own state'
assert_eq "$(wt_paths "$WT_TWO" wt-sid session-tmp-dir) $(wt_paths "$WT_ONE" wt-sid-2 session-tmp-dir)" \
    "$(wt_tmp_dir "$WT_TWO" wt-sid) $(wt_tmp_dir "$WT_ONE" wt-sid-2)" \
    "worktree: concurrent sessions do not reach each other's worktree"

# A symlinked path to the worktree is the same worktree.
ln -s "$WT_ONE" "${TMP_DIR}/wt-alias"
printf '%s\n' "${TMP_DIR}/wt-alias" > "$WT_RECORD"
assert_eq "$(wt_paths "$WT_ONE" wt-sid session-tmp-dir)" "$(wt_tmp_dir "$WT_MAIN" wt-sid)" \
    'worktree: paths are compared after canonicalization'

expect_own_state() { # <description>
    assert_eq "$(wt_paths "$WT_ONE" wt-sid session-tmp-dir)" "$(wt_tmp_dir "$WT_ONE" wt-sid)" \
        "worktree: ${1} keeps the worktree's own state"
}
: > "$WT_RECORD"
expect_own_state 'an empty work-dir.txt'
printf '%s\n%s\n' "$WT_ONE" "$WT_TWO" > "$WT_RECORD"
expect_own_state 'a multi-line work-dir.txt'
printf '%s\n\n' "$WT_ONE" > "$WT_RECORD"
expect_own_state 'a blank second line in work-dir.txt'
printf '%s' "$WT_ONE" > "$WT_RECORD"
assert_eq "$(wt_paths "$WT_ONE" wt-sid session-tmp-dir)" "$(wt_tmp_dir "$WT_MAIN" wt-sid)" \
    'worktree: the line in work-dir.txt needs no final newline'
printf '.\n' > "$WT_RECORD"
expect_own_state 'a relative path in work-dir.txt'
printf '%s\n' "${TMP_DIR}/no-such-dir" > "$WT_RECORD"
expect_own_state 'a missing directory in work-dir.txt'
printf '%s\n' "${WT_ONE}/sub" > "$WT_RECORD"
expect_own_state 'a subdirectory in work-dir.txt'
printf '%s\n' "$WT_ONE" > "${TMP_DIR}/work-dir-target"
rm -f "$WT_RECORD"
ln -s "${TMP_DIR}/work-dir-target" "$WT_RECORD"
expect_own_state 'a symlinked work-dir.txt'

# The hook resolves the key on every tool call, so a normal checkout must cost no git call beyond
# those of repo_key_resolve.
REAL_GIT="$(command -v git)"
mkdir -p "${TMP_DIR}/git-bin" "${WT_MAIN}/sub/dir"
# shellcheck disable=SC2016  # expanded by the wrapper itself
printf '#!/usr/bin/env bash\necho call >> "$GIT_CALLS"\nexec "%s" "$@"\n' "$REAL_GIT" > "${TMP_DIR}/git-bin/git"
chmod +x "${TMP_DIR}/git-bin/git"
git_calls() { # <function> <argument>...
    : > "${TMP_DIR}/git-calls"
    (export GIT_CALLS="${TMP_DIR}/git-calls" PATH="${TMP_DIR}/git-bin:${PATH}"; "$@" >/dev/null)
    wc -l < "${TMP_DIR}/git-calls" | tr -d ' '
}
assert_eq "$(git_calls session_repo_key_resolve "${WT_MAIN}/sub/dir" wt-sid "${TMP_DIR}/tmproot")" \
    "$(git_calls repo_key_resolve "${WT_MAIN}/sub/dir")" 'a normal checkout needs no additional git call'

# The container's TMPDIR contract is keyed by the worktree (issue #675).
mkdir -p "$(wt_tmp_dir "$WT_MAIN" container-worker)"
printf '%s\n' "$WT_ONE" > "$(wt_tmp_dir "$WT_MAIN" container-worker)/work-dir.txt"
assert_eq "$(wt_paths "$WT_ONE" container-worker session-tmp-dir)" "$(wt_tmp_dir "$WT_ONE" container-worker)" \
    'worktree: a container worker keeps the state of the worktree'

# A bare main repository has no checkout whose state could be used, even when it is named .git.
# work-dir.txt is planted under every key that a wrong resolution could produce.
for bare in "${TMP_DIR}/bare-main.git" "${TMP_DIR}/bare-parent/.git"; do
    bare_wt="${TMP_DIR}/wt-of-$(basename "$(dirname "$bare")")-$(basename "$bare")"
    git clone -q --bare "$WT_MAIN" "$bare"
    git -C "$bare" worktree add -q --detach "$bare_wt"
    for wrong_root in "$bare" "$(dirname "$bare")"; do
        wrong_key="$(basename "$wrong_root")-$(session_id_hash_key "$wrong_root" | cut -c1-8)"
        mkdir -p "${TMP_DIR}/tmproot/wt-sid/${wrong_key}"
        printf '%s\n' "$bare_wt" > "${TMP_DIR}/tmproot/wt-sid/${wrong_key}/work-dir.txt"
    done
    assert_eq "$(wt_paths "$bare_wt" wt-sid session-tmp-dir)" "$(wt_tmp_dir "$bare_wt" wt-sid)" \
        "worktree: one of the bare repository ${bare#"$TMP_DIR"/} keeps its own state"
done

rc=0
out=$(wt_paths "$NO_REPO" wt-sid session-tmp-dir 2>/dev/null) || rc=$?
assert_eq "${rc}:${out}" '1:' 'outside a repository nothing is printed on stdout'

# --- unknown / missing mode exits non-zero with a usage message ---
if bash "$SCRIPT" 2>/dev/null; then
    printf 'FAIL: %s\n' 'missing mode should exit non-zero'
    failures=$((failures + 1))
else
    printf 'PASS: %s\n' 'missing mode exits non-zero'
fi

if bash "$SCRIPT" bogus-mode 2>/dev/null; then
    printf 'FAIL: %s\n' 'unknown mode should exit non-zero'
    failures=$((failures + 1))
else
    printf 'PASS: %s\n' 'unknown mode exits non-zero'
fi

if ((failures > 0)); then
    printf '\n%d session-paths test(s) failed.\n' "$failures"
    exit 1
fi

printf '\nAll session-paths tests passed.\n'
