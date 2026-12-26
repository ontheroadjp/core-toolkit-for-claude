#!/usr/bin/env bash
# Decide how a finished /patch change is delivered (issue #599).
#
# Usage: select-patch-merge-path.sh [<head-commit>]     (default: HEAD)
#
# Compares <head-commit> with its merge base on origin/main; the caller fetches first.
# Output (key=value lines on stdout):
#   path=patch-merge    small and outside every protected area: merge after CI, no AI review
#   path=review-merge   everything else: needs an approved /review-merge
#   path=task           docs/ outside L0 changed: escalate to /task before a PR exists
#   head=<sha> files=<n> changed_lines=<n> reason=<text>
# Exit 0 when decided, 2 on error. Callers treat an error or an unknown path as review-merge.
#
# Callers run the copy extracted from the toolkit's origin/main, never the working tree
# copy: in the toolkit repository the installed symlink points at the patch branch, so a
# patch could otherwise rewrite the rules that judge it. Keep this file self-contained.
set -euo pipefail

readonly MAX_FILES=3
readonly MAX_CHANGED_LINES=30
readonly REGULAR_MODE=100644
readonly EXECUTABLE_MODE=100755
readonly ABSENT_MODE=000000

die() {
    printf 'path=review-merge\nreason=selector error: %s\n' "$*"
    exit 2
}

[ $# -le 1 ] || die 'usage: select-patch-merge-path.sh [<head-commit>]'
repo_root="$(git rev-parse --show-toplevel 2>/dev/null)" || die 'not inside a git repository'
cd "$repo_root"
head="$(git rev-parse --verify --quiet --end-of-options "${1:-HEAD}^{commit}")" || die 'head commit not found'
base="$(git merge-base origin/main "$head" 2>/dev/null)" || die 'no merge base with origin/main'

# Prints the protected area a path belongs to; returns 1 when it is unprotected.
# Over-matching only costs an AI review, so patterns lean broad.
protected_area() {
    local path="/${1,,}"
    case "$path" in
        /docs/l0_concept/*) echo 'L0' ;;
        /.github/*|/.gitlab-ci.yml|/.gitlab/*|/.circleci/*|/.buildkite/*|/.travis.yml|*/jenkinsfile|/azure-pipelines*|/bitbucket-pipelines.yml) echo 'CI' ;;
        /hooks/*|/components/hooks/*|/agy/*|/.husky/*|/.githooks/*|/lefthook.y*ml|/.pre-commit-config.yaml) echo 'hooks' ;;
        /components/scripts/*|/components/container/*|/install.sh|/install_global.sh) echo 'guard scripts' ;;
        */.claude/*|*/.codex/*|*/.agents/*|*/.gemini/*|*/.cursor/*|*/.cursorrules|*/.mcp.json|*/gemini.md|*/claude.local.md|*/agents.override.md) echo 'workflow definitions' ;;
        /components/commands/*|/components/skills/*|/components/templates/*|/commands/*|/skills/*|*/agents.md|*/claude.md) echo 'workflow definitions' ;;
        /components_global/*) echo 'global assets' ;;
        */e2e/*|*/cypress/*|*/playwright/*|*/__snapshots__/*|*/testdata/*) echo 'tests' ;;
        */jest.config.*|*/vitest.config.*|*/vitest.workspace.*|*/playwright.config.*|*/cypress.config.*|*/karma.conf.*|*/.mocharc.*|*/pytest.ini|*/tox.ini) echo 'tests' ;;
        */tests/*|*/test/*|*/__tests__/*|*/spec/*|*/specs/*|*.test.*|*.spec.*|*_test.*|*_spec.*|*/test_*|*/test-*|*/conftest.py) echo 'tests' ;;
        *.lock|*/package.json|*/package-lock.json|*/npm-shrinkwrap.json|*/pnpm-lock.yaml|*/pnpm-workspace.yaml|*/bun.lockb|*/.npmrc|*/.yarnrc*) echo 'dependencies and build' ;;
        */pyproject.toml|*/setup.py|*/setup.cfg|*/requirements*.txt|*/requirements/*|*/pipfile|*/cargo.toml|*/go.mod|*/go.sum|*/gemfile|*/composer.json|*/pom.xml|*.gradle|*.gradle.kts) echo 'dependencies and build' ;;
        */makefile|*/gnumakefile|*.mk|*/cmakelists.txt|*/dockerfile|*/dockerfile.*|*.dockerfile|*/containerfile|*/docker-compose*.y*ml|*/compose.y*ml|*/compose.*.y*ml) echo 'dependencies and build' ;;
        */tsconfig*.json|*/vite.config.*|*/webpack.config.*|*/rollup.config.*|*/next.config.*|*/babel.config.*|*/mise.toml|*/.tool-versions) echo 'dependencies and build' ;;
        *) return 1 ;;
    esac
}

# Pin every option user config or attributes could change. --no-renames lists both sides
# of a rename, so moving a file out of a protected area is still seen.
diff_opts=(--no-renames --no-ext-diff --no-textconv --no-relative --ignore-submodules=none -z)
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT
git diff --raw --no-abbrev "${diff_opts[@]}" "$base" "$head" > "$work_dir/raw" || die 'git diff failed'
git diff --numstat "${diff_opts[@]}" "$base" "$head" > "$work_dir/numstat" || die 'git diff failed'

files=0
changed_lines=0
docs_reason=''
review_reason=''
need_review() { [ -n "$review_reason" ] || review_reason="$1"; }

while IFS= read -r -d '' meta && IFS= read -r -d '' path; do
    files=$((files + 1))
    read -r old_mode new_mode _ <<<"${meta#:}"
    case "${path,,}" in
        docs/l0_concept/*) ;;
        docs/*) docs_reason='docs/ changed' ;;
    esac
    if area="$(protected_area "$path")"; then
        need_review "protected area: ${area}"
    fi
    for mode in "$old_mode" "$new_mode"; do
        case "$mode" in
            "$REGULAR_MODE"|"$EXECUTABLE_MODE"|"$ABSENT_MODE") ;;
            *) need_review 'symlink or submodule changed' ;;
        esac
    done
    if [ "$old_mode" = "$ABSENT_MODE" ]; then
        [ "$new_mode" != "$EXECUTABLE_MODE" ] || need_review 'executable file added'
    elif [ "$new_mode" != "$ABSENT_MODE" ] && [ "$old_mode" != "$new_mode" ]; then
        need_review 'file mode changed'
    fi
done < "$work_dir/raw"

while IFS=$'\t' read -r -d '' added deleted _; do
    if [ "$added" = '-' ] || [ "$deleted" = '-' ]; then
        need_review 'binary file changed'
    else
        changed_lines=$((changed_lines + added + deleted))
    fi
done < "$work_dir/numstat"

[ "$files" -gt 0 ] || need_review 'no changes against origin/main'
[ "$files" -le "$MAX_FILES" ] || need_review "more than ${MAX_FILES} files"
[ "$changed_lines" -le "$MAX_CHANGED_LINES" ] || need_review "more than ${MAX_CHANGED_LINES} changed lines"

if [ -n "$docs_reason" ]; then
    result=task reason="$docs_reason"
elif [ -n "$review_reason" ]; then
    result=review-merge reason="$review_reason"
else
    result=patch-merge reason='within limits'
fi
printf 'path=%s\nhead=%s\nfiles=%s\nchanged_lines=%s\nreason=%s\n' "$result" "$head" "$files" "$changed_lines" "$reason"
