#!/usr/bin/env bash
set -euo pipefail
root=$(git rev-parse --show-toplevel)
export T
T=$(mktemp -d)
mkdir -p "$T"/{scripts,templates,hooks/lib,session}
cp "$root/components/scripts/deliver-pr.py" "$T/scripts/"
cp "$root/components/templates/pr.md" "$T/templates/"
cd "$T"
git init -q --bare remote
git init -q -b main repo
cd repo
git config user.name Tester
git config user.email tester@localhost
git remote add origin "$T/remote"
git commit -qm base --allow-empty
base=$(git rev-parse HEAD)
git switch -qc feature
touch file
git add file
git commit -qm 'feat(#832): deliver'
sha=$(git rev-parse HEAD)
s="$T/session"
echo "file:$PWD/file" > "$s/approved-scope.txt"
echo 'feat(#832): deliver' > "$s/pr-title.txt"
sed 's/Closes .*/Closes #832/' "$T/templates/pr.md" > "$s/pr-body.md"
printf 'repo=a/b\nremote=origin\nbase_branch=main\n' > "$T/snapshot"
echo "echo \"\$T/snapshot\"" > "$T/hooks/lib/session-paths.sh"
echo 'git status --porcelain' > "$T/scripts/worktree-status.sh"
echo "echo \"\$SNAP\"" > "$T/scripts/check-delivery-snapshot.sh"
cat > "$T/scripts/pending-log.sh" <<'EOF'
echo "$*" >> "$T/log"
if [[ $1 == check ]]; then exit "$CHECK"; fi
exit "$LINK"
EOF
cat > "$T/gh" <<'EOF'
#!/usr/bin/env bash
set -eu
case $2 in
list)
    if [[ -f "$T/pr" ]]; then cat "$T/pr"; else echo '[]'; fi ;;
create)
    echo "$*" >> "$T/created"
    cat > "$T/body"
    printf '[{"number":7,"url":"https://github.com/a/b/pull/7","headRefOid":"%s","headRefName":"feature","baseRefName":"main","headRepositoryOwner":{"login":"a"},"state":"OPEN","isDraft":false}]' "$(git rev-parse HEAD)" > "$T/pr"
    exit "$CREATE" ;;
*) exit 2 ;;
esac
EOF
chmod +x "$T/gh"
export PATH="$T:$PATH" SNAP=OK CHECK=0 LINK=0 CREATE=0
invoke() {
    python3 -IB "$T/scripts/deliver-pr.py" "$@" --session "$s" --branch "$(git branch --show-current)" --sha "$sha" \
        --base-sha "$base" --main-sha "$base" --repo a/b --remote origin --head "$(git branch --show-current)" --base main
}
reject() {
    local reason=$1 output
    shift
    if output=$(invoke "$@" 2>&1); then echo "unexpected success $reason"; exit 1; fi
    grep -Fq "$reason" <<<"$output" || { echo "$reason missing in $output"; exit 1; }
}
task=(task --issue 832)
cp "$s/pr-body.md" "$T/good"
# 2027-01-02-114953547
for sentence in 'The parent will verify and close #746 after merge' 'RESOLVES: other/b#832' 'fixed #832, #746'; do
    echo "$sentence" >> "$s/pr-body.md"
    reject closing "${task[@]}"
    cp "$T/good" "$s/pr-body.md"
done
# 2027-01-02-103533687
sed 's/^##/###/' "$T/good" > "$s/pr-body.md"
reject heading "${task[@]}"
cp "$T/good" "$s/pr-body.md"
sed '/^## Summary/d' "$T/good" > "$s/pr-body.md"
printf '\n~~~\n## Summary\n~~~\n' >> "$s/pr-body.md"
reject heading "${task[@]}"
cp "$T/good" "$s/pr-body.md"
echo '## Summary' >> "$s/pr-body.md"
reject heading "${task[@]}"
cp "$T/good" "$s/pr-body.md"
touch dirty
reject dirty "${task[@]}"
unlink dirty
SNAP=STOP reject snapshot "${task[@]}"
CHECK=1 reject pending-log "${task[@]}"
echo invalid > "$s/pr-title.txt"
reject title "${task[@]}"
echo 'feat(#832): deliver' > "$s/pr-title.txt"
echo tool:git_write > "$s/approved-scope.txt"
reject 'outside scope' "${task[@]}"
echo "file:$PWD/file" > "$s/approved-scope.txt"
invoke child --issue 832
echo 'feat(#830): combined' > "$s/pr-title.txt"
echo 'Closes #830' >> "$s/pr-body.md"
reject closing parent --issue 830 --child 832
cp "$T/good" "$s/pr-body.md"
CHECK=2 reject pending-log parent --issue 830 --child 832
grep -Fx 'check a/b #830 #832' "$T/log"
echo 'feat(#832): deliver' > "$s/pr-title.txt"
CHECK=1 reject pending-log work-host --issue 832
[[ ! -e "$T/created" && -z $(git ls-remote origin) ]]
git --git-dir="$T/remote" fetch -q "$PWD" main:refs/heads/feature
reject 'remote HEAD mismatch' "${task[@]}"
[[ ! -e "$T/created" ]]
git remote set-url origin "$T/fresh"
git init -q --bare "$T/fresh"
CREATE=1 reject 'gh pr' "${task[@]}"
[[ $(git ls-remote origin | cut -f1) == "$sha" ]]
LINK=1 reject link "${task[@]}"
invoke "${task[@]}"
invoke "${task[@]}"
[[ $(wc -l < "$T/created") == 1 ]]
grep -F -- '--repo a/b --base main --head feature' "$T/created"
grep -Fx 'link #832 / PR #7' "$T/log"
cmp "$T/body" "$T/good"
sed 's/OPEN/CLOSED/' "$T/pr" > "$T/closed"
mv "$T/closed" "$T/pr"
reject 'existing PR' "${task[@]}"
echo 'Free body' > "$s/pr-body.md"
reject 'existing PR' standalone
echo 'docs: concept' > "$s/pr-title.txt"
git switch -qc concept main
git commit -qm 'docs: concept' --allow-empty
sha=$(git rev-parse HEAD)
echo 'Closes #832' > "$s/pr-body.md"
reject closing concept-maker
echo 'Approved wording' > "$s/pr-body.md"
reject 'existing PR' concept-maker
git commit -qm 'docs: add' -m 'Signed-off-by: Someone <a@example.com>' --allow-empty
sha=$(git rev-parse HEAD)
reject 'email trailer' concept-maker
git switch -qc bad main
git commit -qm 'invalid' --allow-empty
sha=$(git rev-parse HEAD)
reject 'concept commit' concept-maker
git switch -q feature
reject 'HEAD mismatch' concept-maker
git switch -qc authors main
git commit -qm 'feat(#832): change' -m 'Co-Authored-By: Someone' --allow-empty
sha=$(git rev-parse HEAD)
reject Co-Authored-By "${task[@]}"
echo 'delivery tests passed'
