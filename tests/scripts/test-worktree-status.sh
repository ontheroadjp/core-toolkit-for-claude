#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="${REPO_DIR}/components/scripts/worktree-status.sh"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

failures=0

assert_contains() {
    local value=$1 pattern=$2 description=$3
    if [[ "$value" == *"$pattern"* ]]; then
        printf 'PASS: %s\n' "$description"
    else
        printf 'FAIL: %s\n' "$description"
        failures=$((failures + 1))
    fi
}

assert_not_contains() {
    local value=$1 pattern=$2 description=$3
    if [[ "$value" != *"$pattern"* ]]; then
        printf 'PASS: %s\n' "$description"
    else
        printf 'FAIL: %s\n' "$description"
        failures=$((failures + 1))
    fi
}

SOURCE_DIR="${TMP_DIR}/source"
WORKTREE_DIR="${TMP_DIR}/workspace/.claude/worktrees/test"
HOME_DIR="${TMP_DIR}/home"
SESSION_TMP_DIR="${TMP_DIR}/session-tmp"
mkdir -p "$SOURCE_DIR" "$WORKTREE_DIR" "${WORKTREE_DIR}/.toolkit/hooks/lib" "$SESSION_TMP_DIR"

(
    cd "$SOURCE_DIR"
    git init -q
    git config user.email test@example.com
    git config user.name test
    printf 'tracked\n' > tracked.txt
    git add tracked.txt
    git commit -qm init
    printf 'linked\n' > linked.txt
    mkdir -p .pytest_cache
    printf 'cache\n' > .pytest_cache/.gitignore
)

(
    cd "$WORKTREE_DIR"
    git init -q
    git config user.email test@example.com
    git config user.name test
    printf 'tracked\n' > tracked.txt
    git add tracked.txt
    git commit -qm init
    ln -s "${SOURCE_DIR}/linked.txt" linked.txt
    mkdir -p .pytest_cache
    ln -s "${SOURCE_DIR}/.pytest_cache/.gitignore" .pytest_cache/.gitignore
    printf 'real\n' > real.txt
    printf 'changed\n' > tracked.txt
)

cat > "${WORKTREE_DIR}/.toolkit/hooks/lib/session-paths.sh" <<EOF
#!/usr/bin/env bash
printf '%s\\n' "${SESSION_TMP_DIR}"
EOF
chmod +x "${WORKTREE_DIR}/.toolkit/hooks/lib/session-paths.sh"
printf 'linked.txt\n.pytest_cache/.gitignore\n' > "${SESSION_TMP_DIR}/worktree-untracked-symlinks.txt"

filtered_status="$(cd "$WORKTREE_DIR" && HOME="$HOME_DIR" bash "$SCRIPT")"
assert_not_contains "$filtered_status" 'linked.txt' 'manifest-listed symlink is excluded'
assert_not_contains "$filtered_status" '.pytest_cache/' 'aggregated parent directory of a manifest entry is excluded'
assert_contains "$filtered_status" '?? real.txt' 'real untracked change remains visible'
assert_contains "$filtered_status" ' M tracked.txt' 'tracked modification remains visible'

normal_dir="${TMP_DIR}/normal"
mkdir -p "$normal_dir"
(
    cd "$normal_dir"
    git init -q
    git config user.email test@example.com
    git config user.name test
    printf 'real\n' > real.txt
)
normal_status="$(cd "$normal_dir" && HOME="$HOME_DIR" bash "$SCRIPT")"
assert_contains "$normal_status" '?? real.txt' 'non-worktree status is returned unchanged'

# Issue #668: sibling linked worktree targeted via ${SESSION_TMP_DIR}/work-dir.txt from main repo.
LINKED_MAIN="${TMP_DIR}/linked-main"
LINKED_WT="${TMP_DIR}/linked-main-worktree-1"
LINKED_TMP="${TMP_DIR}/linked-session-tmp"
mkdir -p "$LINKED_MAIN" "$LINKED_TMP"
(
    cd "$LINKED_MAIN"
    git init -q -b main
    git config user.email test@example.com
    git config user.name test
    printf 'scripts/__pycache__/\n.venv/\n' > .gitignore
    git add .gitignore
    printf 'tracked\n' > tracked.txt
    git add tracked.txt
    git commit -qm init
    printf 'linked\n' > linked.txt
    git worktree add -q -b worktree-1 "$LINKED_WT"
    mkdir -p .toolkit/hooks/lib
    cat > .toolkit/hooks/lib/session-paths.sh <<EOF
#!/usr/bin/env bash
printf '%s\\n' "${LINKED_TMP}"
EOF
    chmod +x .toolkit/hooks/lib/session-paths.sh
)
ln -s "${LINKED_MAIN}/linked.txt" "${LINKED_WT}/linked.txt"
mkdir -p "$LINKED_WT/scripts/__pycache__" "$LINKED_WT/.venv"
touch "$LINKED_WT/scripts/__pycache__/a.pyc" "$LINKED_WT/.venv/pyvenv.cfg"
printf '%s\n' "$LINKED_WT" > "${LINKED_TMP}/work-dir.txt"
printf 'linked.txt\n.venv\n' > "${LINKED_TMP}/worktree-untracked-symlinks.txt"

workdir_status="$(cd "$LINKED_MAIN" && HOME="$HOME_DIR" bash "$SCRIPT")"
if [[ -n "$workdir_status" ]]; then
    printf 'FAIL: expected clean worktree with ignored cache and recorded link and venv, got: %s\n' "$workdir_status"
    failures=$((failures + 1))
fi

printf 'real\n' > "$LINKED_WT/real.txt"
printf 'changed\n' > "$LINKED_WT/tracked.txt"
workdir_status="$(cd "$LINKED_MAIN" && HOME="$HOME_DIR" bash "$SCRIPT")"
if [[ "$workdir_status" != $' M tracked.txt\n?? real.txt' ]]; then
    printf 'FAIL: expected only tracked and untracked changes, got: %s\n' "$workdir_status"
    failures=$((failures + 1))
fi
unlink "$LINKED_WT/real.txt"
printf 'tracked\n' > "$LINKED_WT/tracked.txt"

worker_status() (
    cd "$LINKED_WT"
    CLAUDE_CODE_KIT_CONTAINER_WORKER=1 CLAUDE_CODE_KIT_SESSION_ID=other-worker \
        CLAUDE_CODE_KIT_WORKER_MANIFEST="$LINKED_TMP/snapshot" bash "$SCRIPT"
)
printf '%s\n' "$LINKED_WT" linked.txt .claude .codex nested/link > "$LINKED_TMP/snapshot"
mkdir "$LINKED_WT/nested"
for name in .claude .codex nested/link; do
    ln -s "$LINKED_MAIN/$name" "$LINKED_WT/$name"
done
result="$(worker_status)"
[[ -z "$result" ]] || { printf 'FAIL: worker sees parent links: %s\n' "$result"; exit 1; }

printf 'real\n' > "$LINKED_WT/real.txt"
printf 'changed\n' > "$LINKED_WT/tracked.txt"

touch "$LINKED_WT/nested/other"
ln -s "$LINKED_MAIN/unknown" "$LINKED_WT/unknown"
ln -sfn "$LINKED_MAIN/other" "$LINKED_WT/.codex"
unlink "$LINKED_WT/.claude"
touch "$LINKED_WT/.claude"
result="$(worker_status)"
[[ "$result" == $' M tracked.txt\n?? .claude\n?? .codex\n?? nested/other\n?? real.txt\n?? unknown' ]] ||
    { printf 'FAIL: unexpected worker changes: %s\n' "$result"; exit 1; }
printf '%s\n' "$LINKED_MAIN" linked.txt > "$LINKED_TMP/snapshot"
[[ "$(worker_status)" == *'?? linked.txt'* ]]

printf '%s\n' "${TMP_DIR}/missing-dir" > "${LINKED_TMP}/work-dir.txt"
rc=0
(cd "$LINKED_MAIN" && HOME="$HOME_DIR" bash "$SCRIPT" >/dev/null 2>&1) || rc=$?
if [[ "$rc" -eq 2 ]]; then
    printf 'PASS: %s\n' 'invalid work-dir.txt exits 2'
else
    printf 'FAIL: %s (rc=%s)\n' 'invalid work-dir.txt exits 2' "$rc"
    failures=$((failures + 1))
fi
rm -f "${LINKED_TMP}/work-dir.txt"

if ((failures > 0)); then
    printf '\n%d worktree-status test(s) failed.\n' "$failures"
    exit 1
fi

printf '\nAll worktree-status tests passed.\n'
