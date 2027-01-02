#!/usr/bin/env bash
set -euo pipefail
scripts=$(cd "$(dirname "$0")/../../components/scripts" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
tmp=$PWD
wt="$tmp/work tree"
mkdir -p original/.toolkit/hooks/lib session
cd original
git init -qb main
git config user.name fixture
git config user.email test-fixture.invalid
echo base > tracked
git add tracked
git commit -qm base
git update-ref refs/remotes/origin/main HEAD
printf 'echo "%s/session"\n' "$tmp" > .toolkit/hooks/lib/session-paths.sh
printf '%s\n' "$wt" > ../session/work-dir.txt
linker() { bash "$scripts/link-worktree-untracked.sh" "$@"; }
cleanup() { python3 -IB "$scripts/cleanup-worktree.py" "$1" "$2"; }
start() {
    git worktree add -q --detach "$wt" origin/main
    linker prepare "$PWD"
    linker link-toolkit
}
keep() {
    if cleanup "$1" "$wt" 2>../err; then exit 1; fi
    grep -Fq "kept $wt:" ../err
    test -L "$wt/.toolkit"
}
start
git worktree add -q --detach ../other
for wrong in "$PWD" "$tmp/other"; do
    if cleanup merged "$wrong" 2>../err; then exit 1; fi
    test -d "$wrong"
done
echo changed >> "$wt/tracked"
keep merged
git -C "$wt" add tracked
keep merged
git -C "$wt" commit -qm child
keep merged
keep unstarted
git branch feat/child "$(git -C "$wt" rev-parse HEAD)"
keep merged
cleanup unstarted "$wt"
test ! -e "$wt"
# Recreate a parent delivery whose commit differs from the child.
git merge --squash feat/child
git commit -qm parent
git update-ref refs/remotes/origin/main HEAD
git branch --no-merged | grep -q feat/child
start
touch "$wt/extra"
keep merged
mv "$wt/extra" ../extra
unlink "$wt/.toolkit"
ln -s "$tmp/other" "$wt/.toolkit"
keep merged
unlink "$wt/.toolkit"
linker link-toolkit
mkdir nested
touch nested/link
linker link nested/link
touch "$wt/nested/user"
keep merged
mv "$wt/nested/user" ../user
git worktree lock "$wt"
keep merged
grep -q 'link-toolkit exit 0' ../err
git worktree unlock "$wt"
cleanup merged "$wt"
test ! -e "$wt"
test -d ../other
git show-ref --verify refs/heads/feat/child
if cleanup merged "$wt" 2>../err; then exit 1; fi
test -d .toolkit
