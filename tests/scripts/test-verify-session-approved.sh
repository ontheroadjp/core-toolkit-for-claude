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

# Fake gh: records calls. The verifier must not resolve parent issues any more (Phase 1 only, issue #550).
FAKE_BIN="${TMP_DIR}/bin"
GH_CALLS="${TMP_DIR}/gh-calls"
mkdir -p "$FAKE_BIN"
cat > "${FAKE_BIN}/gh" <<GH
#!/usr/bin/env bash
echo "\$*" >> "${GH_CALLS}"
exit 1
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
    rm -f "$APPROVED" "$MARKER" "$SCOPE" "${APPROVED}.attempts" "${APPROVED}.released" "${APPROVED}.amend-log" "${MARKER}.delivery-snapshot"
}

# write_files <scope-content> <approved-content>
write_files() {
    printf '%s\n' "$1" > "$SCOPE"
    printf '%s\n' "$2" > "$APPROVED"
}

# verify [arg] -> sets OUT and RC (arg: an issue number, release or amend)
verify() {
    RC=0
    OUT="$(cd "$WORK" && PATH="${FAKE_BIN}:${PATH}" bash "$SCRIPT" "$@" 2>/dev/null)" || RC=$?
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

# --- Phase 1 only: nothing is appended, gh is never called (issue #550) ---
assert_eq "$(cat "$APPROVED")" "$PHASE1" 'template: no Phase 2+ entries are appended (git_write not duplicated)'
assert_eq "$(grep -c 'parent' "$GH_CALLS" 2>/dev/null || true)" "0" 'template: no parent chain resolution (the snapshot only reads the repository view)'

# --- idempotent re-run ---
verify 516
assert_eq "$RC" "0" 'rerun: already-verified session exits 0'
assert_contains "$OUT" 'already verified' 'rerun: reports already verified'
assert_eq "$(cat "$APPROVED")" "$PHASE1" 'rerun: does not append again'

# --- tampering after verification is not silently accepted ---
printf 'tool:gh_label_write\n' >> "$APPROVED"
verify 516
assert_eq "$RC" "1" 'tamper: edited session-approved is re-checked and rejected'

# --- the issue number is optional (the scope holds none) ---
new_session
write_files "$PHASE1" "$PHASE1"
verify
assert_eq "$RC" "0" 'no-number: verify without an issue number passes'
assert_present "$MARKER" 'no-number: marker written'

# --- the fixed git_write entry is appended when the scope block omitted it ---
new_session
write_files 'file:'"${REPO}"'/src/a.md' 'file:'"${REPO}"'/src/a.md'
verify
assert_eq "$RC" "0" 'fixed: scope without git_write passes'
assert_contains "$(cat "$APPROVED")" 'tool:git_write' 'fixed: git_write appended as the only fixed entry'

# --- single-write mode: verifier generates session-approved from approved-scope when absent (#583) ---
new_session
rm -rf "$(dirname "$APPROVED")"
printf '%s\n' "$PHASE1" > "$SCOPE"
verify
assert_eq "$RC" "0" 'single-write: valid approved-scope without session-approved exits 0'
assert_present "$APPROVED" 'single-write: session-approved generated atomically'
assert_eq "$(stat -c '%a' "$APPROVED")" "600" 'single-write: generated session-approved is mode 0600'
assert_present "$MARKER" 'single-write: marker written'
assert_eq "$(sed -n 's/^approved_sha256=//p' "$MARKER")" "$(sha "$APPROVED")" 'single-write: marker binds generated session-approved hash'
assert_present "${MARKER}.delivery-snapshot" 'single-write: delivery snapshot captured'
# Tampering with generated session-approved is still rejected.
printf 'tool:gh_label_write\n' >> "$APPROVED"
verify
assert_eq "$RC" "1" 'single-write: tampering with generated session-approved is rejected'

new_session
printf 'file:/etc/passwd\ntool:git_write\n' > "$SCOPE"
verify
assert_eq "$RC" "3" 'single-write: invalid approved-scope stops without creating session-approved'
assert_absent "$APPROVED" 'single-write: invalid scope does not create session-approved'
assert_absent "$MARKER" 'single-write: invalid scope writes no marker'

# --- release: marker removed, snapshot kept, plain re-verify refused ---
new_session
write_files "$PHASE1" "$PHASE1"
verify
verify release
assert_eq "$RC" "0" 'release: exits 0'
assert_contains "$OUT" 'released' 'release: reports released'
assert_absent "$MARKER" 'release: marker removed'
assert_present "${MARKER}.delivery-snapshot" 'release: delivery snapshot kept'
assert_present "${APPROVED}.released" 'release: released record written'
assert_eq "$(cat "$APPROVED")" "$PHASE1" 'release: session-approved untouched'
verify release
assert_contains "$OUT" 'already released' 'release: idempotent'
write_files "${PHASE1}"$'\nfile:'"${REPO}/src/wider.md" "${PHASE1}"$'\nfile:'"${REPO}/src/wider.md"
verify
assert_eq "$RC" "3" 'release: a widened scope cannot be verified again without amend'
assert_contains "$OUT" 'amend' 'release: the STOP message points to amend'
assert_absent "$MARKER" 'release: no marker after the refused verify'
assert_eq "$(grep -c 'session-verified' "${REPO_DIR}/components/scripts/check-delivery-snapshot.sh" || true)" "0" 'release: the snapshot check does not depend on the marker'

# --- release without a marker is a harmless no-op ---
new_session
write_files "$PHASE1" "$PHASE1"
verify release
assert_eq "$RC" "0" 'release: without a marker exits 0'
assert_contains "$OUT" 'nothing to release' 'release: without a marker reports nothing to release'
assert_absent "${APPROVED}.released" 'release: without a marker leaves no released record'

# --- amend: user re-approved a revised scope ---
WIDER="${PHASE1}"$'\nfile:'"${REPO}/src/wider.md"
new_session
write_files "$PHASE1" "$PHASE1"
verify
old_scope_sha="$(sha "$SCOPE")"
printf '%s\n' "$WIDER" > "$SCOPE"
verify amend
assert_eq "$RC" "0" 'amend: verified session accepts a re-approved scope'
assert_eq "$(sed -n 's/^scope_sha256=//p' "$MARKER")" "$(sha "$SCOPE")" 'amend: marker binds the new scope hash'
assert_eq "$(sed -n 's/^approved_sha256=//p' "$MARKER")" "$(sha "$APPROVED")" 'amend: marker binds the regenerated session-approved'
assert_contains "$(cat "$APPROVED")" 'src/wider.md' 'amend: session-approved rebuilt from the scope block'
assert_contains "$(cat "${APPROVED}.amend-log")" "old_scope=${old_scope_sha}" 'amend: audit line records the old scope hash'
assert_contains "$(cat "${APPROVED}.amend-log")" "new_scope=$(sha "$SCOPE")" 'amend: audit line records the new scope hash'
assert_eq "$(wc -l < "${APPROVED}.amend-log")" "1" 'amend: exactly one audit line'
assert_present "${MARKER}.delivery-snapshot" 'amend: delivery snapshot recaptured'
assert_eq "$(sed -n 's/^scope_sha256=//p' "${MARKER}.delivery-snapshot")" "$(sha "$SCOPE")" 'amend: snapshot binds the new scope hash'

# A second plan in the same session (issue #609): the first guard is still active, and only amend
# accepts the scope of the newly approved plan.
new_session
write_files "$PHASE1" "$PHASE1"
verify
printf '%s\ntool:gh_label_write\n' "$WIDER" > "$SCOPE"
verify
assert_eq "$RC" "1" 'second plan: a plain verify does not accept the new scope'
verify amend
assert_eq "$RC" "0" 'second plan: amend accepts the approved scope'
assert_contains "$(cat "$APPROVED")" 'tool:gh_label_write' 'second plan: session-approved holds the new scope'
assert_present "${MARKER}.delivery-snapshot" 'second plan: delivery snapshot recaptured'

# amend after release restores a guard for the re-approved scope
new_session
write_files "$PHASE1" "$PHASE1"
verify
verify release
printf '%s\n' "$WIDER" > "$SCOPE"
verify amend
assert_eq "$RC" "0" 'amend: works after release'
assert_present "$MARKER" 'amend: marker written after release'
assert_absent "${APPROVED}.released" 'amend: released record cleared'

# an invalid scope block stops amend and leaves the previous guard intact
new_session
write_files "$PHASE1" "$PHASE1"
verify
before_marker="$(cat "$MARKER")"
printf 'file:relative/path.md\n' > "$SCOPE"
verify amend
assert_eq "$RC" "3" 'amend: invalid scope block exits 3'
assert_eq "$(cat "$MARKER")" "$before_marker" 'amend: invalid scope block leaves the marker untouched'
assert_absent "${APPROVED}.amend-log" 'amend: invalid scope block writes no audit line'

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

bracket_scope="$PHASE1"$'\nfile:'"${REPO}/app/pane/[paneId]/page.tsx"
new_session
write_files "$bracket_scope" "$bracket_scope"
verify
assert_eq "$RC" "0" 'literal brackets: dynamic route path is accepted'
assert_present "$MARKER" 'literal brackets: matching scope writes a marker'
expect_ng 'literal brackets do not match a sibling path' "$bracket_scope" \
    "$bracket_scope"$'\nfile:'"${REPO}/app/pane/p/page.tsx" 'extra entries'

expect_ng 'extra entry' "$PHASE1" "${PHASE1}"$'\nfile:'"${REPO}/src/extra.md" 'extra entries'
expect_ng 'missing entry' "$PHASE1" 'tool:git_write' 'missing entries'
expect_ng 'unknown category' "$PHASE1" "${PHASE1}"$'\ntool:rm_rf' 'unknown or non-Phase-1 category'
expect_ng 'numbered gh category from the AI' "$PHASE1" "${PHASE1}"$'\ntool:gh_issue_write:5' 'unknown or non-Phase-1 category'
expect_ng 'Phase 2+ log file entry' "$PHASE1" "${PHASE1}"$'\nfile:/outside/log.md' 'path outside the current repository'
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
RC=0; (cd "$WORK" && bash "$SCRIPT" 1 2 >/dev/null 2>&1) || RC=$?
assert_eq "$RC" "2" 'env: too many arguments exit 2'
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

# --- two repositories, one session id, running at the same time (issue #524) ---
# Each repository must end up with only its own session-approved / marker / approved-scope / tmp
# entries. A start barrier makes both processes hit the shared session directories together.
CONC_ROUNDS=5
CONC_A="${TMP_DIR}/conc-repo-a"
CONC_B="${TMP_DIR}/conc-repo-b"
for d in "$CONC_A" "$CONC_B"; do
    mkdir -p "$d"
    git -C "$d" init -q
done
CONC_A="$(cd "$CONC_A" && git rev-parse --show-toplevel)"
CONC_B="$(cd "$CONC_B" && git rev-parse --show-toplevel)"
CONC_ISSUE_A=516 # fake gh gives 516 the parents 514 and 400
CONC_ISSUE_B=777 # fake gh gives 777 no parent

# conc_worker <repo> <issue> <session-id> <shared-session-dir-or-empty> <barrier> <result-file>
# Runs in the background: waits for the barrier, writes its own scope and session-approved,
# runs the verifier, then asks the hook for a decision.
conc_worker() {
    local repo="$1" issue="$2" sid="$3" shared_dir="$4" barrier="$5" result="$6"
    (
        cd "$repo"
        export CLAUDE_CODE_KIT_SESSION_ID="$sid"
        export CLAUDE_CODE_KIT_STATE_HOME="$STATE_HOME"
        export CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT"
        unset CLAUDE_CODE_KIT_SESSION_APPROVED_FILE CLAUDE_CODE_KIT_SESSION_DIR
        [ -z "$shared_dir" ] || export CLAUDE_CODE_KIT_SESSION_DIR="$shared_dir"
        while [ ! -e "$barrier" ]; do sleep 0.005; done
        approved="$(bash "${REPO_DIR}/components/hooks/lib/session-paths.sh" session-approved)"
        scope="$(bash "${REPO_DIR}/components/hooks/lib/session-paths.sh" approved-scope)"
        mkdir -p "$(dirname "$approved")" "$(dirname "$scope")"
        phase1=$'file:'"${repo}"$'/src/a.md\ntool:git_write'
        printf '%s\n' "$phase1" > "$scope"
        printf '%s\n' "$phase1" > "$approved"
        rc=0
        PATH="${FAKE_BIN}:${PATH}" bash "$SCRIPT" "$issue" >/dev/null 2>&1 || rc=$?
        decision="$(jq -cn --arg cwd "$repo" '{cwd:$cwd,tool_name:"Bash",tool_input:{command:"git push origin feat/x"}}' \
            | env -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID \
                bash "${REPO_DIR}/components/hooks/auto-approve-readonly.sh" 2>/dev/null || true)"
        printf 'rc=%s\ndecision=%s\n' "$rc" "$decision" > "$result"
    ) &
}

# conc_expected_approved <repo> -> the exact final session-approved content
conc_expected_approved() {
    local repo="$1"
    printf '%s' $'file:'"${repo}"$'/src/a.md\ntool:git_write'
}

# conc_check_repo <repo> <other-repo> <expected-approved> <sid> <result-file>
# Prints one line per isolation violation (nothing when the repository is clean).
conc_check_repo() {
    local repo="$1" other="$2" expected="$3" sid="$4" result="$5" approved marker scope tmpdir
    approved="$(cd "$repo" && CLAUDE_CODE_KIT_SESSION_ID="$sid" CLAUDE_CODE_KIT_STATE_HOME="$STATE_HOME" CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" bash "${REPO_DIR}/components/hooks/lib/session-paths.sh" session-approved)"
    marker="${approved}.verified"
    scope="$(cd "$repo" && CLAUDE_CODE_KIT_SESSION_ID="$sid" CLAUDE_CODE_KIT_STATE_HOME="$STATE_HOME" CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" bash "${REPO_DIR}/components/hooks/lib/session-paths.sh" approved-scope)"
    tmpdir="$(dirname "$scope")"
    [ "$(cat "$approved" 2>/dev/null || true)" = "$expected" ] || echo "${repo##*/}: session-approved is not exactly its own entries"
    [ "$(cat "$scope" 2>/dev/null || true)" = $'file:'"${repo}"$'/src/a.md\ntool:git_write' ] || echo "${repo##*/}: approved-scope is not its own"
    [ "$(sed -n 's/^approved_sha256=//p' "$marker" 2>/dev/null)" = "$(sha "$approved" 2>/dev/null)" ] || echo "${repo##*/}: marker does not bind its session-approved"
    [ "$(sed -n 's/^scope_sha256=//p' "$marker" 2>/dev/null)" = "$(sha "$scope" 2>/dev/null)" ] || echo "${repo##*/}: marker does not bind its approved-scope"
    if grep -rqF -- "$other" "$tmpdir" "$(dirname "$approved")" 2>/dev/null; then echo "${repo##*/}: state or tmp files mention the other repository"; fi
    grep -qx 'rc=0' "$result" 2>/dev/null || echo "${repo##*/}: verifier did not succeed"
    grep -q 'approve' "$result" 2>/dev/null || echo "${repo##*/}: hook did not approve with its own marker"
}

# conc_round <sid> <shared-session-dir-or-empty> -> sets CONC_VIOLATIONS (newline separated)
conc_round() {
    local sid="$1" shared_dir="$2" barrier="${TMP_DIR}/barrier-$1" ra="${TMP_DIR}/result-a-$1" rb="${TMP_DIR}/result-b-$1"
    rm -f "$barrier" "$ra" "$rb"
    conc_worker "$CONC_A" "$CONC_ISSUE_A" "$sid" "$shared_dir" "$barrier" "$ra"
    conc_worker "$CONC_B" "$CONC_ISSUE_B" "$sid" "$shared_dir" "$barrier" "$rb"
    sleep 0.1
    : > "$barrier"
    wait
    CONC_VIOLATIONS="$(
        conc_check_repo "$CONC_A" "$CONC_B" "$(conc_expected_approved "$CONC_A")" "$sid" "$ra"
        conc_check_repo "$CONC_B" "$CONC_A" "$(conc_expected_approved "$CONC_B")" "$sid" "$rb"
    )"
}

round=1
while [ "$round" -le "$CONC_ROUNDS" ]; do
    conc_round "conc-sid-${round}" ""
    assert_eq "$CONC_VIOLATIONS" "" "concurrent: round ${round} keeps both repositories' session state separate"
    round=$((round + 1))
done

# Repositories must resolve distinct paths under the same session id.
CONC_PATH_A="$(cd "$CONC_A" && CLAUDE_CODE_KIT_SESSION_ID=conc-sid-1 CLAUDE_CODE_KIT_STATE_HOME="$STATE_HOME" bash "${REPO_DIR}/components/hooks/lib/session-paths.sh" session-approved)"
CONC_PATH_B="$(cd "$CONC_B" && CLAUDE_CODE_KIT_SESSION_ID=conc-sid-1 CLAUDE_CODE_KIT_STATE_HOME="$STATE_HOME" bash "${REPO_DIR}/components/hooks/lib/session-paths.sh" session-approved)"
if [ "$CONC_PATH_A" != "$CONC_PATH_B" ]; then pass 'concurrent: one session id resolves distinct session-approved paths per repository'; else fail 'concurrent: repositories share a session-approved path'; fi

# Negative control: forcing both repositories into one session directory (separation removed)
# must be detected by the same checks, otherwise the checks above prove nothing.
conc_round "conc-sid-control" "${TMP_DIR}/shared-session-dir"
if [ -n "$CONC_VIOLATIONS" ]; then pass 'concurrent control: removing per-repository separation is detected'; else fail 'concurrent control: shared session dir was not detected as a violation'; fi

# --- work-dir.txt resolution targets the linked worktree (issue #668) ---
git -C "$WORK" config user.email test-fixture.invalid
git -C "$WORK" config user.name t
git -C "$WORK" commit -q --allow-empty -m init
WT_DIR="${TMP_DIR}/work-repo-worktree-1"
git -C "$WORK" worktree add -q -b worktree-1 "$WT_DIR"
WT_REAL="$(cd "$WT_DIR" && pwd -P)"

new_session
WT_TMP_DIR="$(dirname "$SCOPE")"
printf '%s\n' "$WT_REAL" > "${WT_TMP_DIR}/work-dir.txt"
WT_PHASE1=$'file:'"${WT_REAL}"$'/src/a.md\ntool:git_write'
write_files "$WT_PHASE1" "$WT_PHASE1"
verify
assert_eq "$RC" "0" 'work-dir.txt: scope file inside linked worktree is accepted'
assert_present "$MARKER" 'work-dir.txt: marker written in caller session state'

# The parent may run the verifier from inside that worktree (issue #759).
verify_in() { # <directory>
    RC=0
    OUT="$(cd "$1" && PATH="${FAKE_BIN}:${PATH}" bash "$SCRIPT" 2>/dev/null)" || RC=$?
}
OTHER_WT="${TMP_DIR}/work-repo-worktree-2"
git -C "$WORK" worktree add -q --detach "$OTHER_WT"
new_session
printf '%s\n' "$WT_REAL" > "$(dirname "$SCOPE")/work-dir.txt"
printf '%s\n' "$WT_PHASE1" > "$SCOPE"
verify_in "$OTHER_WT"
assert_eq "$RC" "2" 'work-dir.txt: another worktree does not find the approved scope'
assert_absent "$MARKER" 'work-dir.txt: another worktree writes no marker'
verify_in "$WT_DIR"
assert_eq "$RC" "0" 'work-dir.txt: verification from inside the recorded worktree succeeds'
assert_present "$MARKER" 'work-dir.txt: the marker is written in the state of the main checkout'

# A file inside the main repository is outside the linked worktree target.
new_session
WT_TMP_DIR="$(dirname "$SCOPE")"
printf '%s\n' "$WT_REAL" > "${WT_TMP_DIR}/work-dir.txt"
write_files "$PHASE1" "$PHASE1"
verify
assert_eq "$RC" "3" 'work-dir.txt: file in main repo is rejected as outside target worktree'

# Invalid work-dir.txt fails with exit 2.
printf '%s\n' "${TMP_DIR}/does-not-exist" > "${WT_TMP_DIR}/work-dir.txt"
verify
assert_eq "$RC" "2" 'work-dir.txt: missing target directory exits 2'
rm -f "${WT_TMP_DIR}/work-dir.txt"

if [ "$failures" -ne 0 ]; then
    printf '%d verify-session-approved test(s) failed\n' "$failures"
    exit 1
fi
printf 'All verify-session-approved tests passed.\n'
