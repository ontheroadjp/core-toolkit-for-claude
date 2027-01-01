#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="${REPO_DIR}/components/scripts/link-worktree-untracked.sh"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

failures=0

assert_symlink_to() {
    local path=$1 expected_target=$2 description=$3
    if [[ -L "$path" && "$(readlink "$path")" == "$expected_target" ]]; then
        printf 'PASS: %s\n' "$description"
    else
        printf 'FAIL: %s\n' "$description"
        failures=$((failures + 1))
    fi
}

assert_absent() {
    local path=$1 description=$2
    if [[ ! -e "$path" && ! -L "$path" ]]; then
        printf 'PASS: %s\n' "$description"
    else
        printf 'FAIL: %s\n' "$description"
        failures=$((failures + 1))
    fi
}

assert_fails() {
    local description=$1
    shift
    if "$@" >/dev/null 2>&1; then
        printf 'FAIL: %s\n' "$description"
        failures=$((failures + 1))
    else
        printf 'PASS: %s\n' "$description"
    fi
}

SRC_DIR="${TMP_DIR}/src"
DST_DIR="${TMP_DIR}/dst"
HOME_DIR="${TMP_DIR}/home"
SESSION_TMP_DIR="${TMP_DIR}/session-tmp"
mkdir -p "$SRC_DIR" "$DST_DIR" "${HOME_DIR}/.codex/hooks/lib"

(
    cd "$SRC_DIR"
    git init -q
    git config user.email 'test@example.com'
    git config user.name test
    printf '.claude/\n' > .gitignore
    mkdir -p .claude/worktrees/dummy site
    printf '{}\n' > .claude/settings.local.json
    printf 'tracked\n' > tracked.txt
    printf 'site readme\n' > site/README.md
    git add .gitignore tracked.txt site/README.md
    git commit -qm init
    printf 'untracked\n' > untracked.txt
    mkdir -p untracked_dir
    printf 'x\n' > untracked_dir/file.txt
    mkdir -p site/node_modules
    printf 'pkg\n' > site/node_modules/pkg.js
)

mkdir -p "${DST_DIR}/.codex/hooks/lib"
cat > "${DST_DIR}/.codex/hooks/lib/session-paths.sh" <<EOF
#!/usr/bin/env bash
printf '%s\\n' "${SESSION_TMP_DIR}"
EOF
chmod +x "${DST_DIR}/.codex/hooks/lib/session-paths.sh"

(
    cd "$DST_DIR"
    git init -q >/dev/null
    HOME="$HOME_DIR" bash "$SCRIPT" prepare "$SRC_DIR"
)

MANIFEST="${SESSION_TMP_DIR}/worktree-untracked-symlinks.txt"
SOURCE_FILE="${SESSION_TMP_DIR}/worktree-untracked-source.txt"
if [[ -f "$MANIFEST" && "$(<"$SOURCE_FILE")" == "$SRC_DIR" ]]; then
    printf 'PASS: %s\n' 'prepare records the source and creates an empty manifest'
else
    printf 'FAIL: %s\n' 'prepare records the source and creates an empty manifest'
    failures=$((failures + 1))
fi
assert_absent "${DST_DIR}/untracked.txt" 'prepare does not eagerly link top-level files'
assert_absent "${DST_DIR}/site/node_modules" 'prepare does not eagerly link ignored directories'

(
    cd "$DST_DIR"
    HOME="$HOME_DIR" bash "$SCRIPT" link untracked.txt
    HOME="$HOME_DIR" bash "$SCRIPT" link site/node_modules
    HOME="$HOME_DIR" bash "$SCRIPT" link untracked.txt
)

assert_symlink_to "${DST_DIR}/untracked.txt" "${SRC_DIR}/untracked.txt" \
    'requested top-level untracked file is symlinked'
assert_symlink_to "${DST_DIR}/site/node_modules" "${SRC_DIR}/site/node_modules" \
    'requested ignored directory nested in a tracked directory is symlinked'
assert_absent "${DST_DIR}/untracked_dir" 'unrequested untracked directory remains absent'
assert_absent "${DST_DIR}/.claude" '.claude is never eagerly linked'

if [[ "$(grep -cxF 'untracked.txt' "$MANIFEST")" == 1 ]] \
    && grep -qxF 'site/node_modules' "$MANIFEST"; then
    printf 'PASS: %s\n' 'manifest records each lazy-created link exactly once'
else
    printf 'FAIL: %s\n' 'manifest records each lazy-created link exactly once'
    failures=$((failures + 1))
fi

(
    cd "$DST_DIR"
    assert_fails 'tracked paths are rejected' env HOME="$HOME_DIR" bash "$SCRIPT" link tracked.txt
    assert_fails 'unsafe parent traversal is rejected' env HOME="$HOME_DIR" bash "$SCRIPT" link ../untracked.txt
    assert_fails '.claude paths are rejected' env HOME="$HOME_DIR" bash "$SCRIPT" link .claude/settings.local.json
    assert_fails 'unavailable paths are rejected' env HOME="$HOME_DIR" bash "$SCRIPT" link absent.txt
)

# --- venv subcommand: rejection paths that do not require uv or .gitignore setup ---
(
    cd "$DST_DIR"
    assert_fails 'venv build rejects non-venv basenames' env HOME="$HOME_DIR" bash "$SCRIPT" venv notvenv
    assert_fails 'venv build rejects unsafe parent traversal' env HOME="$HOME_DIR" bash "$SCRIPT" venv ../venv
)

mkdir -p "${DST_DIR}/existing-venv-dir/venv"
(
    cd "$DST_DIR"
    assert_fails 'venv build rejects an already-existing target path' \
        env HOME="$HOME_DIR" bash "$SCRIPT" venv existing-venv-dir/venv
)

# --- venv subcommand: .gitignore enforcement (independent of the build tool) ---
(
    cd "$DST_DIR"
    assert_fails 'venv build rejects a target not covered by .gitignore' \
        env HOME="$HOME_DIR" bash "$SCRIPT" venv .venv
)

printf '.venv/\n' >> "${DST_DIR}/.gitignore"

# --- venv subcommand: actual build via uv, when available ---
if command -v uv >/dev/null 2>&1; then
    (
        cd "$DST_DIR"
        HOME="$HOME_DIR" bash "$SCRIPT" venv .venv
    )

    if [[ -d "${DST_DIR}/.venv" && ! -L "${DST_DIR}/.venv" ]]; then
        printf 'PASS: %s\n' 'venv build creates a real directory via uv, not a symlink'
    else
        printf 'FAIL: %s\n' 'venv build creates a real directory via uv, not a symlink'
        failures=$((failures + 1))
    fi

    if grep -qxF '.venv' "$MANIFEST"; then
        printf 'PASS: %s\n' 'venv build records the path in the lazy-link manifest'
    else
        printf 'FAIL: %s\n' 'venv build records the path in the lazy-link manifest'
        failures=$((failures + 1))
    fi

    rm -rf "${DST_DIR}/.venv"
else
    printf 'SKIP: venv build via uv (uv not installed)\n'
fi

# --- venv subcommand: falls back to python3 -m venv when uv is unavailable ---
if command -v python3 >/dev/null 2>&1; then
    uv_dir_real=""
    if uv_path="$(command -v uv 2>/dev/null)"; then
        uv_dir_real="$(cd "$(dirname "$uv_path")" && pwd -P)"
    fi

    fallback_path=""
    IFS=':' read -ra path_dirs <<< "$PATH"
    for path_dir in "${path_dirs[@]}"; do
        if [[ -n "$uv_dir_real" && -d "$path_dir" ]]; then
            resolved_dir="$(cd "$path_dir" && pwd -P)"
            [[ "$resolved_dir" == "$uv_dir_real" ]] && continue
        fi
        fallback_path="${fallback_path:+$fallback_path:}$path_dir"
    done

    (
        cd "$DST_DIR"
        env HOME="$HOME_DIR" PATH="$fallback_path" bash "$SCRIPT" venv .venv
    )

    if [[ -f "${DST_DIR}/.venv/pyvenv.cfg" && ! -L "${DST_DIR}/.venv" ]]; then
        printf 'PASS: %s\n' 'venv build falls back to python3 -m venv when uv is unavailable'
    else
        printf 'FAIL: %s\n' 'venv build falls back to python3 -m venv when uv is unavailable'
        failures=$((failures + 1))
    fi

    rm -rf "${DST_DIR}/.venv"
else
    printf 'SKIP: venv build python3 -m venv fallback (python3 not installed)\n'
fi

if ((failures > 0)); then
    printf '\n%d link-worktree-untracked test(s) failed.\n' "$failures"
    exit 1
fi

# --- work-dir.txt resolution, link-toolkit, worktree-status, unlink, and git worktree remove (issue #668) ---
STATUS_SCRIPT="${REPO_DIR}/components/scripts/worktree-status.sh"
WD_MAIN="${TMP_DIR}/wd-main"
WD_WT="${TMP_DIR}/wd-main-worktree-1"
WD_TMP="${TMP_DIR}/wd-session-tmp"
mkdir -p "$WD_MAIN" "$WD_TMP"
(
    cd "$WD_MAIN"
    git init -q -b main
    git config user.email 'test@example.com'
    git config user.name test
    printf '.claude/\n.codex/\n.venv/\nscripts/__pycache__/\n' > .gitignore
    printf 'tracked\n' > tracked.txt
    git add .gitignore tracked.txt
    git commit -qm init
    mkdir -p .claude/commands .codex/hooks/lib
    printf 'asset\n' > extra.txt
    git worktree add -q -b worktree-1 "$WD_WT"
    cat > .codex/hooks/lib/session-paths.sh <<EOF
#!/usr/bin/env bash
printf '%s\\n' "${WD_TMP}"
EOF
    chmod +x .codex/hooks/lib/session-paths.sh
)
printf '%s\n' "$WD_WT" > "${WD_TMP}/work-dir.txt"
(
    cd "$WD_MAIN"
    HOME="$HOME_DIR" bash "$SCRIPT" prepare "$WD_MAIN"
    HOME="$HOME_DIR" bash "$SCRIPT" link-toolkit
    HOME="$HOME_DIR" bash "$SCRIPT" link extra.txt
)
assert_symlink_to "${WD_WT}/.claude" "${WD_MAIN}/.claude" \
    'link-toolkit symlinks .claude into linked worktree'
assert_symlink_to "${WD_WT}/.codex" "${WD_MAIN}/.codex" \
    'link-toolkit symlinks .codex into linked worktree'
assert_symlink_to "${WD_WT}/extra.txt" "${WD_MAIN}/extra.txt" \
    'work-dir.txt: link invoked from main repo creates symlink inside linked worktree'

mkdir -p "$WD_WT/scripts/__pycache__"
touch "$WD_WT/scripts/__pycache__/a.pyc"
wd_status="$(cd "$WD_MAIN" && HOME="$HOME_DIR" bash "$STATUS_SCRIPT")"
if [[ -z "$wd_status" ]]; then
    printf 'PASS: %s\n' 'worktree-status.sh reports clean with link-toolkit and lazy symlinks'
else
    printf 'FAIL: %s (got: %s)\n' 'worktree-status.sh reports clean with link-toolkit and lazy symlinks' "$wd_status"
    failures=$((failures + 1))
fi

(
    cd "$WD_MAIN"
    HOME="$HOME_DIR" bash "$SCRIPT" unlink
)
assert_absent "${WD_WT}/.claude" 'unlink removes self-created .claude symlink'
assert_absent "${WD_WT}/.codex" 'unlink removes self-created .codex symlink'
assert_absent "${WD_WT}/extra.txt" 'unlink removes self-created lazy symlink'

test -f "$WD_WT/scripts/__pycache__/a.pyc"
if git -C "$WD_MAIN" worktree remove "$WD_WT" >/dev/null 2>&1; then
    printf 'PASS: %s\n' 'git worktree remove without --force succeeds after unlink'
else
    printf 'FAIL: %s\n' 'git worktree remove without --force succeeds after unlink'
    failures=$((failures + 1))
fi

# Invalid work-dir.txt (empty and missing directory) exits 2.
: > "${WD_TMP}/work-dir.txt"
rc=0
(cd "$WD_MAIN" && HOME="$HOME_DIR" bash "$SCRIPT" unlink >/dev/null 2>&1) || rc=$?
if [[ "$rc" -eq 2 ]]; then
    printf 'PASS: %s\n' 'empty work-dir.txt exits 2'
else
    printf 'FAIL: %s (rc=%s)\n' 'empty work-dir.txt exits 2' "$rc"
    failures=$((failures + 1))
fi

printf '%s\n' "${TMP_DIR}/no-such-worktree" > "${WD_TMP}/work-dir.txt"
rc=0
(cd "$WD_MAIN" && HOME="$HOME_DIR" bash "$SCRIPT" unlink >/dev/null 2>&1) || rc=$?
if [[ "$rc" -eq 2 ]]; then
    printf 'PASS: %s\n' 'missing directory in work-dir.txt exits 2'
else
    printf 'FAIL: %s (rc=%s)\n' 'missing directory in work-dir.txt exits 2' "$rc"
    failures=$((failures + 1))
fi
rm -f "${WD_TMP}/work-dir.txt"

# --- check-toolkit: missing toolkit assets stop /work-multi before a worker starts (issue #719) ---
# The real install.sh prepares the source, so a required asset that it does not ship fails here.
ck_env() {
    env -u CLAUDE_CODE_SESSION_ID -u CODEX_THREAD_ID HOME="$HOME_DIR" XDG_CONFIG_HOME="${TMP_DIR}/xdg" \
        GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
        CLAUDE_CODE_KIT_TMP_ROOT="${TMP_DIR}/ck-tmp" CLAUDE_CODE_KIT_SESSION_ID=check-toolkit "$@"
}

# ck_setup <name> [tracked file...]: an installed repository with a linked worktree, as /work-multi has it.
ck_setup() {
    local name=$1 file session_dir
    shift
    CK_SRC="${TMP_DIR}/${name}"
    CK_WT="${CK_SRC}-worktree-1"
    mkdir -p "$CK_SRC"
    cd "$CK_SRC"
    ck_env git init -q -b main
    ck_env git config user.email 'test@example.com'
    ck_env git config user.name test
    for file in "$@"; do
        mkdir -p "$(dirname "$file")"
        printf 'project file\n' > "$file"
    done
    ck_env bash "${REPO_DIR}/install.sh" >/dev/null
    ck_env git add -A
    ck_env git commit -qm init
    ck_env git worktree add -q --detach "$CK_WT"
    session_dir="$(ck_env bash .codex/hooks/lib/session-paths.sh session-tmp-dir)"
    mkdir -p "$session_dir"
    printf '%s\n' "$CK_WT" > "${session_dir}/work-dir.txt"
    ck_env bash "$SCRIPT" prepare "$CK_SRC"
}

# expect_check <exit code> <description> <agent...>; the output stays in CK_OUT.
expect_check() {
    local expected=$1 description=$2 rc=0
    shift 2
    CK_OUT="$(ck_env bash "$SCRIPT" check-toolkit "$@" 2>&1)" || rc=$?
    if [[ "$rc" -eq "$expected" ]]; then
        printf 'PASS: %s\n' "$description"
    else
        printf 'FAIL: %s (rc=%s, output: %s)\n' "$description" "$rc" "$CK_OUT"
        failures=$((failures + 1))
    fi
}

expect_output() {
    local text=$1 description=$2
    if [[ "$CK_OUT" == *"$text"* ]]; then
        printf 'PASS: %s\n' "$description"
    else
        printf 'FAIL: %s (output: %s)\n' "$description" "$CK_OUT"
        failures=$((failures + 1))
    fi
}

ck_setup ck-valid
expect_check 1 'check-toolkit fails before link-toolkit has run' claude
expect_output 'is not linked' 'a missing link is answered with link-toolkit'
ck_env bash "$SCRIPT" link-toolkit
for agent in claude codex agy; do
    expect_check 0 "check-toolkit accepts a linked toolkit for $agent" "$agent"
done
expect_check 0 'check-toolkit accepts all agents together' claude codex agy
[[ -r "$CK_WT/.toolkit/commands/task.md" ]]
ck_env bash "$SCRIPT" unlink
[[ ! -L "$CK_WT/.toolkit" && -r "$CK_SRC/.toolkit/commands/task.md" ]]
ck_env bash "$SCRIPT" link-toolkit
unlink "$CK_WT/.toolkit"
expect_check 1 'missing shared toolkit blocks all agents' claude codex agy
mv "$CK_SRC/.toolkit" "$CK_SRC/saved-toolkit"
expect_check 0 'older installations still pass agent checks' codex
expect_output "rerun install.sh in $CK_SRC" 'warns where to install the shared link'
mv "$CK_SRC/saved-toolkit" "$CK_SRC/.toolkit"
ck_env bash "$SCRIPT" link-toolkit
expect_check 2 'check-toolkit rejects an unknown agent' claude other
expect_check 1 'check-toolkit needs an agent'

mv "$CK_SRC/.codex/scripts/check-docs-sync-inputs.sh" "$CK_SRC/saved-check"
expect_check 1 'missing docs-sync check blocks Codex and agy' codex agy
expect_output '.codex/scripts/check-docs-sync-inputs.sh' 'names the missing Phase 2 check'
expect_output "${REPO_DIR}/install.sh" 'suggests reinstalling the check'
mv "$CK_SRC/saved-check" "$CK_SRC/.codex/scripts/check-docs-sync-inputs.sh"

# A dangling link in the source is missing as well, and only the installer can repair it.
rm -f "${CK_SRC}/.claude/commands/task.md"
ln -s "${TMP_DIR}/gone.md" "${CK_SRC}/.claude/commands/task.md"
expect_check 1 'check-toolkit fails when the source installation is incomplete' claude
expect_output '.claude/commands/task.md' 'the incomplete installation names the missing asset'
expect_output "${REPO_DIR}/install.sh" 'the incomplete installation points to install.sh'
expect_check 0 'an incomplete .claude does not affect codex' codex

# ck_conflict <toolkit dir> <tracked file> <affected agents> <unaffected agents>
ck_conflict() {
    local dir=$1 tracked=$2 agent before after
    ck_setup "ck-conflict${dir}" "$tracked"
    ck_env bash "$SCRIPT" link-toolkit
    before="$(ck_env git -C "$CK_WT" status --porcelain; find "${CK_WT}/${dir}" -exec ls -ld {} +; cat "${CK_WT}/${tracked}")"
    for agent in $3; do
        expect_check 1 "a tracked $tracked fails the check for $agent" "$agent"
        expect_output "${dir}/commands/task.md" "the $dir conflict names the missing asset for $agent"
        expect_output "$tracked" "the $dir conflict names the tracked file for $agent"
    done
    for agent in $4; do
        expect_check 0 "a tracked $tracked does not affect $agent" "$agent"
    done
    expect_check 1 "a tracked $tracked fails the check for all agents" claude codex agy
    after="$(ck_env git -C "$CK_WT" status --porcelain; find "${CK_WT}/${dir}" -exec ls -ld {} +; cat "${CK_WT}/${tracked}")"
    if [[ "$before" == "$after" ]]; then
        printf 'PASS: %s\n' "check-toolkit leaves the existing $dir unchanged"
    else
        printf 'FAIL: %s\n' "check-toolkit leaves the existing $dir unchanged"
        failures=$((failures + 1))
    fi
}
ck_conflict .claude .claude/CLAUDE.md 'claude' 'codex agy'
ck_conflict .codex .codex/config.toml 'codex agy' 'claude'

# A real directory is fine as long as it holds the assets.
cp -a "${CK_SRC}/.codex/." "${CK_WT}/.codex/"
if [[ -d "${CK_WT}/.codex" && ! -L "${CK_WT}/.codex" ]]; then
    printf 'PASS: %s\n' 'the installed worktree keeps a real .codex directory'
else
    printf 'FAIL: %s\n' 'the installed worktree keeps a real .codex directory'
    failures=$((failures + 1))
fi
expect_check 0 'check-toolkit accepts a real directory with an installed toolkit' claude codex agy

if ((failures > 0)); then
    printf '\n%d link-worktree-untracked test(s) failed.\n' "$failures"
    exit 1
fi

printf '\nAll link-worktree-untracked tests passed.\n'
