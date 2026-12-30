#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="${REPO_DIR}/components/scripts/check-delivery-snapshot.sh"
VERIFY="${REPO_DIR}/components/scripts/verify-session-approved.sh"
HOOK="${REPO_DIR}/components/hooks/auto-approve-readonly.sh"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

failures=0
pass() { printf 'PASS: %s\n' "$1"; }
fail() { printf 'FAIL: %s\n' "$1"; failures=$((failures + 1)); }
assert_eq() { if [ "$1" = "$2" ]; then pass "$3"; else fail "$3 (expected '$2', got '$1')"; fi; }
assert_contains() { case "$1" in *"$2"*) pass "$3" ;; *) fail "$3 (missing '$2' in '$1')" ;; esac; }
assert_not_contains() { case "$1" in *"$2"*) fail "$3 (unexpected '$2')" ;; *) pass "$3" ;; esac; }

WORK="${TMP_DIR}/work-repo"
mkdir -p "$WORK"
git -C "$WORK" init -q -b main
git -C "$WORK" config user.email test-fixture.invalid
git -C "$WORK" config user.name t
git -C "$WORK" commit -q --allow-empty -m init
git -C "$WORK" remote add origin 'https://user:SECRETTOKEN@github.com/acme/widgets.git'
git -C "$WORK" checkout -q -b feat/1-x

FAKE_BIN="${TMP_DIR}/bin"
mkdir -p "$FAKE_BIN"
cat > "${FAKE_BIN}/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
    *"repo view"*) [ -n "${FAKE_GH_FAIL:-}" ] && exit 1; echo "https://github.com/${FAKE_GH_REPO:-acme/widgets} ${FAKE_GH_REPO:-acme/widgets} ${FAKE_GH_BASE:-main}" ;;
    *) exit 1 ;;
esac
GH
chmod +x "${FAKE_BIN}/gh"

export CLAUDE_CODE_KIT_SESSION_ID=snap-sid
export CLAUDE_CODE_KIT_STATE_HOME="${TMP_DIR}/state"
export CLAUDE_CODE_KIT_TMP_ROOT="${TMP_DIR}/tmp-root"
unset CLAUDE_CODE_KIT_SESSION_DIR CLAUDE_CODE_KIT_SESSION_APPROVED_FILE
PATHS="${REPO_DIR}/components/hooks/lib/session-paths.sh"
APPROVED="$(cd "$WORK" && bash "$PATHS" session-approved)"
SNAPSHOT="$(cd "$WORK" && bash "$PATHS" delivery-snapshot)"
MARKER="$(cd "$WORK" && bash "$PATHS" session-verified)"
SCOPE="$(cd "$WORK" && bash "$PATHS" approved-scope)"
mkdir -p "$(dirname "$APPROVED")" "$(dirname "$SCOPE")"
assert_eq "$SNAPSHOT" "${MARKER}.delivery-snapshot" 'paths: snapshot sits beside the verification marker'

run() { RC=0; OUT="$(cd "$WORK" && PATH="${FAKE_BIN}:${PATH}" "$@" 2>/dev/null)" || RC=$?; }
verify() {
    printf 'tool:git_write\n' > "$SCOPE"; printf 'tool:git_write\n' > "$APPROVED"
    rm -f "$MARKER" "$SNAPSHOT" "${APPROVED}.attempts"
    run bash "$VERIFY" 1
}
check() { run bash "$SCRIPT"; }

# --- no snapshot yet ---
rm -f "$SNAPSHOT"
check
assert_eq "$RC" "3" 'missing snapshot stops (exit 3)'
assert_contains "$OUT" 'no delivery snapshot' 'missing snapshot is reported'
run bash "$SCRIPT" --scope
assert_eq "$RC" "3" '--scope stops without a snapshot'

# --- verifier captures a redacted snapshot ---
verify
assert_eq "$RC" "0" 'verifier succeeds'
if [ -f "$SNAPSHOT" ]; then pass 'verifier writes the snapshot'; else fail 'verifier writes the snapshot'; fi
assert_eq "$(stat -c '%a' "$SNAPSHOT")" "600" 'snapshot is mode 0600'
assert_eq "$(sed -n 's/^scope_sha256=//p' "$SNAPSHOT")" "$(sha256sum < "$SCOPE" | cut -d' ' -f1)" 'snapshot is bound to the approved-scope hash'
SNAP_TEXT="$(cat "$SNAPSHOT")"
assert_not_contains "$SNAP_TEXT" 'SECRETTOKEN' 'snapshot has no URL credentials'
assert_not_contains "$SNAP_TEXT" "$TMP_DIR" 'snapshot has no local paths'
assert_contains "$SNAP_TEXT" 'repo=acme/widgets' 'snapshot records the GitHub repository'
assert_contains "$SNAP_TEXT" 'base_branch=main' 'snapshot records the base branch'

# --- match ---
check
assert_eq "$RC" "0" 'unchanged environment matches'
assert_eq "$OUT" "OK" 'match prints OK'

# --- --scope: approval record only, usable before the work branch exists (issue #619) ---
git -C "$WORK" checkout -q main
check
assert_eq "$RC" "3" 'the full check stops on the base branch'
run bash "$SCRIPT" --scope
assert_eq "$RC:$OUT" "0:OK" '--scope accepts the approved scope on the base branch'
printf 'tool:gh_label_write\n' >> "$SCOPE"
run bash "$SCRIPT" --scope
assert_eq "$RC" "3" '--scope stops when the scope changed after the approval'
rm -f "$SCOPE"
run bash "$SCRIPT" --scope
assert_eq "$RC" "3" '--scope stops without an approved scope'
run bash "$SCRIPT" --scope extra
assert_eq "$RC" "2" 'extra arguments are a usage error'
git -C "$WORK" checkout -q feat/1-x
verify

# --- mismatch classes: key names only, never values ---
expect_stop() {
    local description="$1" key="$2"
    check
    assert_eq "$RC" "3" "mismatch: ${description} exits 3"
    assert_contains "$OUT" "delivery target changed" "mismatch: ${description} reports the change"
    assert_contains "$OUT" "$key" "mismatch: ${description} names ${key}"
    assert_not_contains "$OUT" 'acme' "mismatch: ${description} prints no values"
}
git -C "$WORK" remote set-url origin 'https://github.com/evil/widgets.git'
expect_stop 'fetch/push URL changed' 'fetch_urls'
git -C "$WORK" remote set-url origin 'https://user:SECRETTOKEN@github.com/acme/widgets.git'
check; assert_eq "$RC" "0" 'restoring the URL matches again'
git -C "$WORK" remote set-url --push origin 'https://github.com/evil/widgets.git'
expect_stop 'pushurl override' 'push_urls'
git -C "$WORK" config --unset-all remote.origin.pushurl
git -C "$WORK" config push.followTags true
expect_stop 'push.followTags' 'push_followtags'
git -C "$WORK" config --unset push.followTags
git -C "$WORK" config remote.origin.mirror true
expect_stop 'mirror' 'remote_mirror'
git -C "$WORK" config --unset remote.origin.mirror
git -C "$WORK" tag v9.9.9
check; assert_eq "$RC" "0" 'a new tag does not stop delivery (issue #609)'
printf 'tags_count=0\ntags_sha256=old\n' >> "$SNAPSHOT"
check; assert_eq "$RC" "0" 'tag keys in an older snapshot are ignored'
git -C "$WORK" tag -d v9.9.9 >/dev/null
printf '[submodule "x"]\n' > "$WORK/.gitmodules"
expect_stop 'submodules appear' 'submodules'
rm -f "$WORK/.gitmodules"
check_out="$( (cd "$WORK" && env FAKE_GH_REPO=evil/widgets PATH="${FAKE_BIN}:${PATH}" bash "$SCRIPT") || true)"
assert_contains "$check_out" 'repo' 'mismatch: repository change names repo'
check_out="$( (cd "$WORK" && env FAKE_GH_BASE=develop PATH="${FAKE_BIN}:${PATH}" bash "$SCRIPT") || true)"
assert_contains "$check_out" 'base_branch' 'mismatch: base branch change names base_branch'
git -C "$WORK" checkout -q main
expect_stop 'working branch is the base' 'working_branch'
git -C "$WORK" checkout -q feat/1-x
check; assert_eq "$RC" "0" 'all restored matches again'

# --- a different approved scope invalidates the snapshot ---
printf 'tool:git_write\nfile:%s/a.md\n' "$WORK" > "$SCOPE"
check
assert_eq "$RC" "3" 'snapshot bound to another scope stops'
printf 'tool:git_write\n' > "$SCOPE"

# --- unresolved target at snapshot time stops later ---
printf 'tool:git_write\n' > "$APPROVED"; rm -f "$MARKER" "$SNAPSHOT" "${APPROVED}.attempts"
RC=0; OUT="$(cd "$WORK" && FAKE_GH_FAIL=1 PATH="${FAKE_BIN}:${PATH}" bash "$VERIFY" 1 2>/dev/null)" || RC=$?
assert_eq "$RC" "0" 'verifier still succeeds when gh cannot resolve the repository'
check
assert_eq "$RC" "3" 'unresolved snapshot stops the check'
assert_contains "$OUT" 'unresolved' 'unresolved snapshot is reported'

# --- usage ---
RC=0; (cd "$WORK" && bash "$SCRIPT" --bogus >/dev/null 2>&1) || RC=$?
assert_eq "$RC" "2" 'usage error exits 2'

# --- the approval guard works whichever agent is the parent (issue #658) ---
# Each step is a separate process, as when an agent runs one command at a time. Only the variables
# that the agent gives its shells differ; agy gives none, so /work supplies the explicit id.
as_parent() {
    local id=$1
    shift
    run env -u CLAUDE_CODE_KIT_SESSION_ID -u CLAUDE_CODE_SESSION_ID -u CODEX_THREAD_ID "$id" bash "$@"
}
git -C "$WORK" checkout -q main # the approval happens before the work branch exists
for parent in 'claude CLAUDE_CODE_SESSION_ID' 'codex CODEX_THREAD_ID' 'agy CLAUDE_CODE_KIT_SESSION_ID'; do
    name=${parent% *} variable=${parent#* }
    as_parent "${variable}=${name}-1" "$PATHS" approved-scope
    parent_scope=$OUT
    mkdir -p "$(dirname "$parent_scope")"
    printf 'tool:git_write\n' > "$parent_scope"
    as_parent "${variable}=${name}-1" "$SCRIPT" --scope
    assert_eq "$RC" "3" "${name} parent: --scope stops before the approval"
    as_parent "${variable}=${name}-1" "$VERIFY"
    assert_eq "$RC" "0" "${name} parent: the approval is verified"
    as_parent "${variable}=${name}-1" "$VERIFY" release
    assert_eq "$RC" "0" "${name} parent: the guard is released"
    as_parent "${variable}=${name}-1" "$SCRIPT" --scope
    assert_eq "$RC:$OUT" "0:OK" "${name} parent: --scope finds the approval after the release"
    as_parent "${variable}=${name}-2" "$SCRIPT" --scope
    assert_eq "$RC" "3" "${name} parent: another session has no approval"
done
as_parent UNRELATED=1 "$SCRIPT" --scope
assert_eq "$RC" "2" 'a parent without any session id is refused'
git -C "$WORK" checkout -q feat/1-x

# --- hook protects the snapshot like the marker ---
verify
write_decision() {
    jq -cn --arg cwd "$WORK" --arg p "$SNAPSHOT" '{cwd:$cwd,tool_name:"Write",tool_input:{file_path:$p,content:"x"}}' \
        | env -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID bash "$HOOK"
}
assert_contains "$(write_decision)" 'block' 'hook blocks direct Write to the snapshot'

# --- work-dir.txt resolution targets the linked worktree (issue #668) ---
git -C "$WORK" checkout -q main
WT_SNAP="${TMP_DIR}/work-repo-worktree-1"
git -C "$WORK" worktree add -q -b feat/2-wt "$WT_SNAP"
SNAP_TMP_DIR="$(dirname "$SCOPE")"
printf '%s\n' "$WT_SNAP" > "${SNAP_TMP_DIR}/work-dir.txt"
verify
assert_eq "$RC" "0" 'work-dir.txt: verifier succeeds while main repo is on main'
check
assert_eq "$RC:$OUT" "0:OK" 'work-dir.txt: delivery snapshot check uses linked worktree branch'

# The parent may run the check from inside that worktree, but not from another one (issue #759).
OTHER_WT="${TMP_DIR}/work-repo-worktree-2"
git -C "$WORK" worktree add -q -b feat/3-other "$OTHER_WT"
check_in() { # <directory> [--scope]
    local dir=$1
    shift
    RC=0
    OUT="$(cd "$dir" && PATH="${FAKE_BIN}:${PATH}" bash "$SCRIPT" "$@" 2>/dev/null)" || RC=$?
}
check_in "$WT_SNAP" --scope
assert_eq "$RC:$OUT" "0:OK" 'work-dir.txt: --scope works from inside the recorded worktree'
check_in "$WT_SNAP"
assert_eq "$RC:$OUT" "0:OK" 'work-dir.txt: the full check works from inside the recorded worktree'
check_in "$OTHER_WT" --scope
assert_eq "$RC" "3" 'work-dir.txt: --scope stops in another worktree'
check_in "$OTHER_WT"
assert_eq "$RC" "3" 'work-dir.txt: the full check stops in another worktree'

: > "${SNAP_TMP_DIR}/work-dir.txt"
check
assert_eq "$RC" "2" 'work-dir.txt: empty work-dir.txt exits 2'
rm -f "${SNAP_TMP_DIR}/work-dir.txt"
git -C "$WORK" checkout -q feat/1-x

if [ "$failures" -ne 0 ]; then
    printf '%d check-delivery-snapshot test(s) failed\n' "$failures"
    exit 1
fi
printf 'All check-delivery-snapshot tests passed.\n'
