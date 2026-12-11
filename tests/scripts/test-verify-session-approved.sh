#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="${REPO_DIR}/components/scripts/verify-session-approved.sh"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

failures=0

pass() { printf 'PASS: %s\n' "$1"; }
fail() { printf 'FAIL: %s\n' "$1"; failures=$((failures + 1)); }

assert_eq() {
    if [ "$1" = "$2" ]; then pass "$3"; else fail "$3 (expected '$2', got '$1')"; fi
}
assert_contains() {
    case "$1" in *"$2"*) pass "$3" ;; *) fail "$3 (missing '$2' in '$1')" ;; esac
}

WORK="${TMP_DIR}/work-repo"
mkdir -p "$WORK"
git -C "$WORK" init -q
REPO="$(cd "$WORK" && git rev-parse --show-toplevel)"

# Fake gh: issue 516 has parent 514, 514 has parent 400, everything else has none.
FAKE_BIN="${TMP_DIR}/bin"
mkdir -p "$FAKE_BIN"
cat > "${FAKE_BIN}/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
    *"issues/516/parent"*) echo 514 ;;
    *"issues/514/parent"*) echo 400 ;;
    *) exit 1 ;;
esac
GH
chmod +x "${FAKE_BIN}/gh"

STATE_HOME="${TMP_DIR}/state"
TMP_ROOT="${TMP_DIR}/tmp-root"
SID=0

# Starts a fresh session (new session id) and exports the helpers' env.
new_session() {
    SID=$((SID + 1))
    export CLAUDE_CODE_KIT_SESSION_ID="verify-sid-${SID}"
    export CLAUDE_CODE_KIT_STATE_HOME="$STATE_HOME"
    export CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT"
    unset CLAUDE_CODE_KIT_SESSION_DIR CLAUDE_CODE_KIT_SESSION_APPROVED_FILE
    APPROVED="$(cd "$WORK" && bash "${REPO_DIR}/components/hooks/lib/session-paths.sh" session-approved)"
    MARKER="${APPROVED}.verified"
    SCOPE="$(cd "$WORK" && bash "${REPO_DIR}/components/hooks/lib/session-paths.sh" approved-scope)"
    mkdir -p "$(dirname "$APPROVED")" "$(dirname "$SCOPE")"
    rm -f "$APPROVED" "$MARKER" "$SCOPE" "${APPROVED}.attempts"
}

# write_files <scope-content> <approved-content>
write_files() {
    printf '%s\n' "$1" > "$SCOPE"
    printf '%s\n' "$2" > "$APPROVED"
}

# verify <issue> -> sets OUT and RC
verify() {
    RC=0
    OUT="$(cd "$WORK" && PATH="${FAKE_BIN}:${PATH}" bash "$SCRIPT" "$1" 2>/dev/null)" || RC=$?
}

assert_absent() { if [ ! -e "$1" ]; then pass "$2"; else fail "$2"; fi; }
assert_present() { if [ -f "$1" ]; then pass "$2"; else fail "$2"; fi; }

sha() { sha256sum < "$1" | cut -d' ' -f1; }

PHASE1=$'file:'"${REPO}"$'/src/a.md\ntool:git_write'

# --- pass: matching session-approved ---
new_session
write_files "$PHASE1" "$PHASE1"
verify 516
assert_eq "$RC" "0" 'pass: matching session-approved exits 0'
assert_contains "$OUT" 'OK' 'pass: result line starts with OK'
assert_present "$MARKER" 'pass: marker written'
assert_eq "$(sed -n 's/^approved_sha256=//p' "$MARKER")" "$(sha "$APPROVED")" 'pass: marker binds the final session-approved hash'
assert_eq "$(sed -n 's/^scope_sha256=//p' "$MARKER")" "$(sha "$SCOPE")" 'pass: marker binds the approved-scope hash'
assert_eq "$(stat -c '%a' "$MARKER")" "600" 'pass: marker is mode 0600'
assert_present "${MARKER}.delivery-snapshot" 'pass: delivery snapshot written beside the marker (issue #517)'
assert_eq "$(sed -n 's/^scope_sha256=//p' "${MARKER}.delivery-snapshot")" "$(sha "$SCOPE")" 'pass: delivery snapshot binds the approved-scope hash'

# --- fixed later-phase entry template ---
expected=$'file:'"${REPO}"$'/src/a.md\ntool:git_write\n# appended by verify-session-approved.sh (fixed later-phase entries)\ntool:gh_issue_write:516\ntool:gh_pr_write:516\ntool:gh_issue_write:514\ntool:gh_issue_write:400\nfile:'"${REPO}"$'/docs/L2_development/log_ai_mistakes.md\nfile:'"${REPO}"$'/docs/L2_development/log_workflow_stops.md'
assert_eq "$(cat "$APPROVED")" "$expected" 'template: fixed entries (git/issue/pr/parent chain/logs) appended exactly once, git_write not duplicated'

# --- idempotent re-run ---
verify 516
assert_eq "$RC" "0" 'rerun: already-verified session exits 0'
assert_contains "$OUT" 'already verified' 'rerun: reports already verified'
assert_eq "$(cat "$APPROVED")" "$expected" 'rerun: does not append again'

# --- tampering after verification is not silently accepted ---
printf 'tool:gh_label_write\n' >> "$APPROVED"
verify 516
assert_eq "$RC" "1" 'tamper: edited session-approved is re-checked and rejected'

# --- no parent: only own entries ---
new_session
write_files "$PHASE1" "$PHASE1"
verify 777
assert_eq "$RC" "0" 'no-parent: issue without parent passes'
assert_eq "$(grep -c '^tool:gh_issue_write:' "$APPROVED")" "1" 'no-parent: only the issue entry is appended'

# --- rejection classes (retryable NG, exit 1, marker not written) ---
expect_ng() {
    local description="$1" scope="$2" approved="$3" needle="$4"
    new_session
    write_files "$scope" "$approved"
    verify 516
    assert_eq "$RC" "1" "reject: ${description} exits 1"
    assert_contains "$OUT" "NG:" "reject: ${description} prints NG"
    assert_contains "$OUT" "$needle" "reject: ${description} names the cause"
    assert_absent "$MARKER" "reject: ${description} writes no marker"
    assert_eq "$(cat "$APPROVED")" "${approved}" "reject: ${description} leaves session-approved untouched"
}

expect_ng 'extra entry' "$PHASE1" "${PHASE1}"$'\nfile:'"${REPO}/src/extra.md" 'extra entries'
expect_ng 'missing entry' "$PHASE1" 'tool:git_write' 'missing entries'
expect_ng 'unknown category' "$PHASE1" "${PHASE1}"$'\ntool:rm_rf' 'unknown or non-Phase-1 category'
expect_ng 'numbered gh category from the AI' "$PHASE1" "${PHASE1}"$'\ntool:gh_issue_write:5' 'unknown or non-Phase-1 category'
expect_ng 'malformed entry' "$PHASE1" "${PHASE1}"$'\nrandom text' 'malformed entry'
expect_ng 'relative path' "$PHASE1" "${PHASE1}"$'\nfile:src/rel.md' 'relative path'
expect_ng 'glob path' "$PHASE1" "${PHASE1}"$'\nfile:'"${REPO}"'/src/*.md' 'glob or expansion'
expect_ng 'dot-dot path' "$PHASE1" "${PHASE1}"$'\nfile:'"${REPO}"'/src/../../x.md' 'non-canonical path'
expect_ng 'path outside repository' "$PHASE1" "${PHASE1}"$'\nfile:/etc/passwd' 'outside the current repository'
expect_ng 'path inside .git' "$PHASE1" "${PHASE1}"$'\nfile:'"${REPO}"'/.git/hooks/pre-commit' 'inside .git'
expect_ng 'marker path as entry' "$PHASE1" "${PHASE1}"$'\nfile:'"${TMP_DIR}"'/x' 'outside the current repository'

# --- invalid approved-scope block: STOP (plan change needed) ---
new_session
write_files $'file:/etc/passwd\ntool:git_write' $'file:/etc/passwd\ntool:git_write'
verify 516
assert_eq "$RC" "3" 'scope: out-of-repo path in the approved scope exits 3 (stop)'
assert_contains "$OUT" 'STOP:' 'scope: prints STOP'
assert_absent "$MARKER" 'scope: no marker for invalid scope'

# --- three consecutive NG stop the workflow ---
new_session
write_files "$PHASE1" 'tool:git_write'
verify 516; first=$RC; first_out=$OUT
verify 516; second=$RC
verify 516; third=$RC; third_out=$OUT
assert_eq "$first" "1" 'attempts: first NG exits 1'
assert_contains "$first_out" 'attempt 1/3' 'attempts: first NG reports attempt 1/3'
assert_eq "$second" "1" 'attempts: second NG exits 1'
assert_eq "$third" "3" 'attempts: third consecutive NG exits 3'
assert_contains "$third_out" 'STOP:' 'attempts: third NG prints STOP'
# even a now-correct file is refused until the plan (scope) changes
write_files "$PHASE1" "$PHASE1"
verify 516
assert_eq "$RC" "3" 'attempts: stays stopped after 3 NG until the plan changes'
write_files "${PHASE1}"$'\nfile:'"${REPO}/src/b.md" "${PHASE1}"$'\nfile:'"${REPO}/src/b.md"
verify 516
assert_eq "$RC" "0" 'attempts: a re-approved (changed) scope resets the counter'

# --- environment errors exit 2 ---
new_session
rm -f "$SCOPE"
printf 'tool:git_write\n' > "$APPROVED"
verify 516
assert_eq "$RC" "2" 'env: missing approved-scope exits 2'
write_files "$PHASE1" "$PHASE1"
RC=0; (cd "$WORK" && bash "$SCRIPT" >/dev/null 2>&1) || RC=$?
assert_eq "$RC" "2" 'env: missing issue number exits 2'
RC=0; (cd "$WORK" && bash "$SCRIPT" abc >/dev/null 2>&1) || RC=$?
assert_eq "$RC" "2" 'env: non-numeric issue number exits 2'
mkdir -p "${TMP_DIR}/no-repo"
RC=0; (cd "${TMP_DIR}/no-repo" && bash "$SCRIPT" 516 >/dev/null 2>&1) || RC=$?
assert_eq "$RC" "2" 'env: outside a git repository exits 2'

# --- installed through a symlink (mirrors .claude/scripts/...) ---
new_session
write_files "$PHASE1" "$PHASE1"
mkdir -p "${TMP_DIR}/proj/.claude/scripts"
ln -s "$SCRIPT" "${TMP_DIR}/proj/.claude/scripts/verify-session-approved.sh"
RC=0; OUT="$(cd "$WORK" && PATH="${FAKE_BIN}:${PATH}" bash "${TMP_DIR}/proj/.claude/scripts/verify-session-approved.sh" 516 2>/dev/null)" || RC=$?
assert_eq "$RC" "0" 'symlink: works when invoked through the installed symlink'

# --- hook consults the marker written by the verifier (end-to-end) ---
HOOK="${REPO_DIR}/components/hooks/auto-approve-readonly.sh"
new_session
write_files "$PHASE1" "$PHASE1"
hook_decision() {
    jq -cn --arg cwd "$WORK" '{cwd:$cwd,tool_name:"Bash",tool_input:{command:"git push origin feat/x"}}' \
        | env -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID bash "$HOOK"
}
assert_eq "$(hook_decision)" "" 'e2e: before verification the hook does not consult session-approved'
verify 516
assert_contains "$(hook_decision)" 'approve' 'e2e: after verification the hook consults session-approved'
sed -i 's/^approved_sha256=.*/approved_sha256=deadbeef/' "$MARKER"
assert_eq "$(hook_decision)" "" 'e2e: tampered marker falls back to the confirmation prompt'

if [ "$failures" -ne 0 ]; then
    printf '%d verify-session-approved test(s) failed\n' "$failures"
    exit 1
fi
printf 'All verify-session-approved tests passed.\n'
