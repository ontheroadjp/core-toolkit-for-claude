#!/usr/bin/env bash
set -euo pipefail

kit=$(cd "$(dirname "$0")/../../components" && pwd)
tmp=$(mktemp -d)
trap 'chmod -R u+w "$tmp" 2>/dev/null || true; rm -rf "$tmp"' EXIT

cd "$tmp"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export CLAUDE_CODE_KIT_TMP_ROOT="$PWD/tmp"
export CLAUDE_CODE_KIT_STATE_HOME="$PWD/state"
export CLAUDE_CODE_KIT_SESSION_ID=first

git init -qb main one
git -C one config user.name fixture
git -C one config user.email test-fixture.invalid
printf 'base\n' > one/tracked
git -C one add tracked
git -C one commit -qm base

git init -qb main two
git -C two config user.name fixture
git -C two config user.email test-fixture.invalid
printf 'base\n' > two/tracked
git -C two add tracked
git -C two commit -qm base

cd one

session_path() { bash "$kit/hooks/lib/session-paths.sh" session-tmp-dir; }
approved_path() { bash "$kit/hooks/lib/session-paths.sh" session-approved; }
cleanup() { python3 -IB "$kit/scripts/cleanup-session-tmp.py" "$@"; }

expect_warning() {
    local expected_path=$1
    shift
    local output
    if output=$("$@" 2>&1); then
        printf 'FAIL: expected non-zero exit for: %s\n' "$*" >&2
        exit 1
    fi
    if [[ "$output" != *warning* || "$output" != *"$expected_path"* ]]; then
        printf 'FAIL: unexpected warning output: %s\n' "$output" >&2
        exit 1
    fi
}

session=$(session_path)
other=$(cd ../two && session_path)
second=$(CLAUDE_CODE_KIT_SESSION_ID=second session_path)
approval=$(approved_path)

mkdir -p "$session" "$other" "$second" "$(dirname "$approval")"
printf 'keep-other\n' > "$other/safe"
printf 'keep-second\n' > "$second/safe"
printf 'resume-data\n' > "$session/resume"
printf 'approved\n' > "$approval"

# 1. Failed and interrupted runs keep the directory and report its path.
for reason in failed interrupted; do
    out=$(cleanup "$reason")
    [[ "$out" == *"$session"* && "$out" == *"$reason"* ]]
    test -f "$session/resume"
done

# 2. Extra positional path arguments are rejected (no arbitrary deletion path).
if cleanup complete "$other" >/dev/null 2>&1; then
    printf 'FAIL: arbitrary path argument must be rejected\n' >&2
    exit 1
fi
test -f "$other/safe"

# 3. Remaining real worktree keeps the session directory and warns.
wt="$tmp/one-worktree-1"
git worktree add -q --detach "$wt" HEAD
printf '%s\n' "$wt" > "$session/work-dir.txt"
expect_warning "$session" cleanup complete
test -f "$session/resume"

# 4. Registered-but-missing (prunable) worktree also keeps the session directory.
rm -rf "$wt"
expect_warning "$session" cleanup complete
test -f "$session/resume"
git worktree prune

# 5. Invalid work-dir.txt records (symlink, multiline, relative path) keep the directory.
rm -f "$session/work-dir.txt"
printf '%s\n' "$PWD" > "$tmp/record"
ln -s "$tmp/record" "$session/work-dir.txt"
expect_warning "$session" cleanup complete
unlink "$session/work-dir.txt"

printf '%s\n%s\n' "$tmp/gone-1" "$tmp/gone-2" > "$session/work-dir.txt"
expect_warning "$session" cleanup complete

printf 'relative/worktree\n' > "$session/work-dir.txt"
expect_warning "$session" cleanup complete

# 6. Removed worktree record + read-only pinned toolkit copy + internal symlinks.
printf '%s\n' "$wt" > "$session/work-dir.txt"
pinned="$session/work-host/0123456789abcdef/components"
mkdir -p "$pinned/scripts"
cp -R "$kit/hooks" "$pinned/"
cp "$kit/scripts/cleanup-session-tmp.py" "$pinned/scripts/"
chmod -R a-w "$session/work-host"
ln -s "$other" "$session/link-dir"
ln -s "$other/safe" "$session/link-file"
chmod 400 "$other/safe"
chmod 500 "$other"

python3 -IB "$pinned/scripts/cleanup-session-tmp.py" complete >/dev/null
test ! -e "$session"
test -d "$(dirname "$session")"
test -f "$other/safe"
test "$(cat "$other/safe")" = 'keep-other'
test "$(stat -c %a "$other/safe")" = 400
test "$(stat -c %a "$other")" = 500
test -f "$second/safe"
test "$(cat "$second/safe")" = 'keep-second'
test -f "$approval"
chmod 700 "$other"
chmod 600 "$other/safe"

# 7. Idempotent re-run succeeds when already removed.
cleanup complete >/dev/null

# 8. Symlinked session directory, session parent, or tmp root are refused without touching targets.
ln -s "$other" "$session"
expect_warning "$session" cleanup complete
test -f "$other/safe"
unlink "$session"

symlink_sid_target="$tmp/sid-target"
mkdir -p "$symlink_sid_target"
printf 'untouched\n' > "$symlink_sid_target/sentinel"
ln -s "$symlink_sid_target" "$CLAUDE_CODE_KIT_TMP_ROOT/symlinked-sid"
CLAUDE_CODE_KIT_SESSION_ID=symlinked-sid expect_warning "symlinked-sid" cleanup complete
test -f "$symlink_sid_target/sentinel"
unlink "$CLAUDE_CODE_KIT_TMP_ROOT/symlinked-sid"

symlink_root_target="$tmp/root-target"
mkdir -p "$symlink_root_target"
ln -s "$symlink_root_target" "$tmp/symlink-root"
CLAUDE_CODE_KIT_TMP_ROOT="$tmp/symlink-root" expect_warning "$tmp/symlink-root" cleanup complete
unlink "$tmp/symlink-root"

CLAUDE_CODE_KIT_TMP_ROOT="/" expect_warning "session temp directory" cleanup complete
CLAUDE_CODE_KIT_TMP_ROOT="relative/tmp" expect_warning "session temp directory" cleanup complete

# 9. Second /work in the same session works after cleanup.
second_run=$(session_path)
test "$second_run" = "$session"
mkdir -p "$second_run"
scope_file=$(bash "$kit/hooks/lib/session-paths.sh" approved-scope)
printf 'tool:git_write\n' > "$scope_file"
test -f "$session/approved-scope.txt"

# 10. Real deletion failure reports a warning, keeps the directory, and retries cleanly.
# Exhaust descriptors during descent to force a real deletion failure even as root.
mkdir -p "$session/$(printf 'd/%.0s' {1..48})"
(ulimit -n 32; expect_warning "$session" cleanup complete)
test -d "$session"
cleanup complete >/dev/null
test ! -e "$session"

# 11. Removing the last repository in a session prunes the empty session dir but keeps the shared root.
(cd ../two && cleanup complete >/dev/null)
test ! -e "$other"
test ! -e "$(dirname "$other")"
test -d "$CLAUDE_CODE_KIT_TMP_ROOT"
test -f "$second/safe"

printf 'All cleanup-session-tmp tests passed.\n'
