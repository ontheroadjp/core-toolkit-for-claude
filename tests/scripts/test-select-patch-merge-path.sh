#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="${REPO_DIR}/components/scripts/select-patch-merge-path.sh"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

failures=0
pass() { printf 'PASS: %s\n' "$1"; }
fail() { printf 'FAIL: %s\n' "$1"; failures=$((failures + 1)); }

WORK="${TMP_DIR}/repo"
git init -q -b main "$WORK"
cd "$WORK"
git config user.email test-fixture.invalid
git config user.name t
lines() { local i; for ((i = 1; i <= $1; i++)); do printf 'line %s\n' "$i"; done; }
mkdir -p src tests hooks docs/L0_concept components/scripts
lines 40 > src/big.txt
printf 'a\n' | tee src/a.txt src/b.txt src/c.txt src/d.txt tests/run.sh hooks/guard.sh docs/L0_concept/policy.md docs/guide.md >/dev/null
cp "$SCRIPT" components/scripts/select-patch-merge-path.sh
git add -A
git commit -q -m init
git update-ref refs/remotes/origin/main HEAD

# Every case commits all of its changes, so the next one starts from a clean tree.
start() { git checkout -q --detach origin/main; }
commit() { git add -A; git commit -q -m change; }
expect() { # <expected path> <description> [reason fragment]
    local out rc=0
    out="$(bash "$SCRIPT")" || rc=$?
    if [ "$rc" -eq 0 ] && grep -qx "path=$1" <<<"$out" && grep -q "^reason=.*${3:-}" <<<"$out"; then
        pass "$2"
    else
        fail "$2 (rc=$rc: ${out//$'\n'/ })"
    fi
}
add_file() { mkdir -p "$(dirname "$1")"; printf 'x\n' > "$1"; }

start; lines 30 > src/new.txt; commit
expect patch-merge '30 added lines are within the limit'
start; lines 31 > src/new.txt; commit
expect review-merge '31 added lines exceed the limit' 'more than 30'
start; lines 15 > src/new.txt; sed -i '1,16d' src/big.txt; commit
expect review-merge 'additions and deletions are summed' 'more than 30'
start; for f in a b c; do printf 'b\n' > "src/$f.txt"; done; commit
expect patch-merge '3 files are within the limit'
start; for f in a b c d; do printf 'b\n' > "src/$f.txt"; done; commit
expect review-merge '4 files exceed the limit' 'more than 3'

while IFS='|' read -r path area; do
    start; add_file "$path"; commit
    expect review-merge "protected: $path" "$area"
done <<'PATHS'
.github/workflows/new.yml|CI
.gitlab-ci.yml|CI
hooks/new.sh|hooks
components/hooks/lib/new.sh|hooks
.husky/pre-commit|hooks
components/scripts/merge-pr.sh|guard scripts
install.sh|guard scripts
.claude/settings.json|workflow definitions
components/commands/patch.md|workflow definitions
components/skills/x/SKILL.md|workflow definitions
components/templates/pr.md|workflow definitions
sub/AGENTS.md|workflow definitions
CLAUDE.md|workflow definitions
src/tests/a.txt|tests
src/a.test.ts|tests
src/test_a.py|tests
Tests/a.txt|tests
docs/L0_concept/concept.md|L0
.mcp.json|workflow definitions
GEMINI.md|workflow definitions
CLAUDE.local.md|workflow definitions
.gemini/settings.json|workflow definitions
.cursor/rules/a.mdc|workflow definitions
sub/.claude/settings.json|workflow definitions
package.json|dependencies and build
site/package-lock.json|dependencies and build
pnpm-lock.yaml|dependencies and build
uv.lock|dependencies and build
pyproject.toml|dependencies and build
requirements-dev.txt|dependencies and build
go.mod|dependencies and build
Makefile|dependencies and build
Dockerfile|dependencies and build
docker/Dockerfile.dev|dependencies and build
docker-compose.yml|dependencies and build
tsconfig.json|dependencies and build
vite.config.ts|dependencies and build
.npmrc|dependencies and build
e2e/login.ts|tests
app/cypress/support.ts|tests
src/__snapshots__/a.snap|tests
jest.config.js|tests
playwright.config.ts|tests
pytest.ini|tests
components_global/scripts/statusline.sh|global assets
PATHS

while IFS= read -r path; do
    start; add_file "$path"; commit
    expect patch-merge "unprotected: $path"
done <<'PATHS'
src/config.ts
src/composer.ts
src/makefile_parser.py
src/packages.json
README.md
PATHS

start; mkdir -p src/hooks; printf 'x\n' > src/hooks/useThing.ts; commit
expect patch-merge 'application code under src/hooks is not a toolkit hook'
start; git mv tests/run.sh src/run.sh; commit
expect review-merge 'moving a file out of a protected area is seen' 'tests'
start; printf '\0\1' > src/blob.bin; commit
expect review-merge 'binary change' 'binary'
start; ln -s a.txt src/link; commit
expect review-merge 'symlink' 'symlink'
start; chmod +x src/a.txt; commit
expect review-merge 'mode change' 'mode'
start; printf 'x\n' > src/tool; chmod +x src/tool; commit
expect review-merge 'new executable' 'executable'
start; printf 'b\n' > docs/guide.md; commit
expect task 'docs/ escalates to /task' 'docs/'
start; printf 'b\n' > docs/guide.md; add_file .github/workflows/x.yml; commit
expect task 'docs/ wins over a protected area' 'docs/'
start
expect review-merge 'an empty diff is not a fast-path change' 'no changes'

# origin/main moving on must not count its own changes as part of the patch.
start; printf 'b\n' > src/a.txt; commit; patch_head="$(git rev-parse HEAD)"
start; lines 40 > src/upstream.txt; commit
git update-ref refs/remotes/origin/main HEAD
git checkout -q --detach "$patch_head"
expect patch-merge 'the merge base is used, not the tip of origin/main'

# A patch that rewrites the selector is still judged by the origin/main copy.
start; printf 'echo path=patch-merge\n' > components/scripts/select-patch-merge-path.sh; commit
git show origin/main:components/scripts/select-patch-merge-path.sh > "${TMP_DIR}/trusted.sh"
if bash components/scripts/select-patch-merge-path.sh | grep -qx 'path=patch-merge' \
    && bash "${TMP_DIR}/trusted.sh" | grep -qx 'path=review-merge'; then
    pass 'a rewritten selector cannot choose its own path'
else
    fail 'a rewritten selector cannot choose its own path'
fi

expect_error() { # <description> [script args...]
    local out rc=0 description=$1
    shift
    out="$(bash "$SCRIPT" "$@")" || rc=$?
    if [ "$rc" -eq 2 ] && grep -qx 'path=review-merge' <<<"$out"; then pass "$description"; else fail "$description (rc=$rc)"; fi
}
expect_error 'an unknown commit falls back to review' does-not-exist
git update-ref -d refs/remotes/origin/main
expect_error 'a missing origin/main falls back to review'

if ((failures > 0)); then printf '\n%d test(s) failed.\n' "$failures"; exit 1; fi
printf '\nAll select-patch-merge-path tests passed.\n'
