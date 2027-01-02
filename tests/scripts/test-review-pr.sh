#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
mkdir -p pin/{scripts,templates} session/review-1 bin
cp "$root/components/scripts/review-pr.py" pin/scripts/
cp "$root/components/templates/review-prompt.md" pin/templates/
cp -RL "$root/components/"{commands,principles} pin/
git init -q repo
cd repo
git config user.name fixture
git config user.email fixture
echo old >file
git add file
git commit -qm old
old=$(git rev-parse HEAD)
echo new >file
git commit -qam new
git remote add origin .
export head
head=$(git rev-parse HEAD)
export tmp PATH="$tmp/bin:$PATH"
url=https://github.com/example/repo/pull/1
base="$tmp/session/review-1"
printf '{"comments":[]}' >"$tmp/comments"
cat >"$tmp/bin/gh" <<'EOF'
#!/usr/bin/env bash
set -eu
case "$2" in
view) if [[ "$5" == comments ]]; then cat "$tmp/comments"; else echo "$head"; fi ;;
diff) git diff HEAD~ HEAD ;;
checks) echo pending; exit 8 ;;
comment)
  echo post >>"$tmp/posts"
  if [[ -e "$tmp/fail" ]]; then exit 1; fi
  jq --rawfile body /dev/stdin '.comments += [{id:("new"+(.comments|length|tostring)),viewerDidAuthor:true,createdAt:"2026",body:$body}]' "$tmp/comments" >"$tmp/new"
  mv "$tmp/new" "$tmp/comments"
  exit 1 ;;
*) exit 2 ;;
esac
EOF
chmod +x "$tmp/bin/gh"
mode=work-host
review() {
  local action=$1
  shift
  python3 -IB "$tmp/pin/scripts/review-pr.py" "$action" "$tmp/session" "$mode" "$url" "$@"
}
setup_view() {
  mkdir -p "$base"
  jq -n --arg url "$url" --arg sha "$head" --arg body "$1" \
    '{number:($url|split("/")|last|tonumber),url:$url,title:"PR",headRefName:"feat",headRefOid:$sha,body:$body,state:"OPEN",baseRefName:"main",isDraft:false,isCrossRepository:false}' >"$base/pr-view.full.json"
  echo '{"issue":"#1","approved_plan":"plan","rebuttals":"none"}' >"$base/context.json"
}
prepare() {
  review prepare --agent sub-agent >"$tmp/output"
  folder=$(sed -n 's/^review_dir=//p' "$tmp/output")
  tail -c "$(wc -c <"$tmp/pin/templates/review-prompt.md")" "$base/review-prompt.md" | cmp - "$tmp/pin/templates/review-prompt.md"
  test -s "$folder/coding/coding-general.md"
  test -s "$folder/principles/INDEX.md"
}
setup_view $'Closes #1\n## Playbook and principles\r\nsecret\n## Plan Second Opinion\nhidden\n## Summary\nkept'
prepare
test "$(jq -r .body "$folder/pr-view.json")" = $'Closes #1\n## Summary\nkept'
test ! -e "$folder/previous-review.md"
test ! -e "$folder/fix-diff.patch"
grep -q initial "$base/review-prompt.md"
verdict() {
  cat >"$base/verdict.txt" <<EOF
verdict: approve
reviewed_head_sha: $head
criteria:
  1_completion: ok done
  2_scope: ok scope
  3_tests: ok tests
  4_docs: ok docs
  5_conventions: ok coding-general.md
  6_security_privacy: ok safe
EOF
}
reject() {
  if review "$@" >"$tmp/rejected" 2>&1; then exit 1; fi
}
verdict
sed '/4_docs/d' "$base/verdict.txt" >"$tmp/bad"
mv "$tmp/bad" "$base/verdict.txt"
review validate | grep 'invalid 4_docs'
prepare
verdict
sed 's/ok scope/ng scope/' "$base/verdict.txt" >"$tmp/bad"
mv "$tmp/bad" "$base/verdict.txt"
review validate | grep 'missing finding for 2_scope'
prepare
verdict
echo 'findings:
  - severity: blocking
    criterion: 2_scope
    file: file:1
    issue: bad
    suggestion: fix' >>"$base/verdict.txt"
review validate | grep 'contradicts severity'
reject prepare --agent sub-agent
grep 'limit reached' "$tmp/rejected"
new_pr() {
  url="https://github.com/example/repo/pull/$1"
  base="$tmp/session/review-$1"
  setup_view body
}
mode=standalone
new_pr 2
for stage in retry retry stopped; do
  prepare
  head="$old" verdict
  review validate | grep "status=$stage .*remaining=3"
done
mode=task-manager
new_pr 3
prepare
verdict
review validate | grep 'status=validated round=1'
reject validate
echo 'echo STOP' >"$tmp/pin/scripts/check-delivery-snapshot.sh"
reject post
test ! -e "$tmp/posts"
echo "echo OK; echo checked >>\"$tmp/checks\"" >"$tmp/pin/scripts/check-delivery-snapshot.sh"
review post | grep 'status=posted'
review post | grep 'status=posted'
test "$(wc -l <"$tmp/posts")" = 1
jq --arg old "$old" '.comments[0].body |= sub("reviewed_head_sha: [a-f0-9]+";"reviewed_head_sha: "+$old)
  | .comments += [{id:"other",createdAt:"2027",viewerDidAuthor:false,body:.comments[0].body},
                  {id:"discussion",createdAt:"2028",viewerDidAuthor:true,body:"LGTM"}]' "$tmp/comments" >"$tmp/new"
mv "$tmp/new" "$tmp/comments"
prepare
grep "$old" "$folder/previous-review.md"
grep '^+new' "$folder/fix-diff.patch"
grep 'review: fix' "$base/review-prompt.md"
verdict
review validate --security-line 8
grep 'verdict: changes_requested' "$base/review-result.md"
grep 'criterion: 6_security_privacy' "$base/review-result.md"
touch "$tmp/fail"
reject post
test "$(wc -l <"$tmp/posts")" = 5
test "$(wc -l <"$tmp/checks")" = 5
reject post
test "$(wc -l <"$tmp/posts")" = 5
mode=standalone
new_pr 4
echo '{"issue":"none","approved_plan":"none","rebuttals":"evidence"}' >"$base/context.json"
prepare
grep 'fix + rebuttals' "$base/review-prompt.md"
verdict
head="$old" review validate | grep 'reason=head mismatch'
head="$old" setup_view body
head="$old" prepare
grep 'review: rerun' "$base/review-prompt.md"
test ! -e "$folder/fix-diff.patch"
new_pr 5
jq '.comments[0].body |= sub("reviewed_head_sha: [a-f0-9]+";"reviewed_head_sha: 0000000000000000000000000000000000000000")' "$tmp/comments" >"$tmp/new"
mv "$tmp/new" "$tmp/comments"
prepare
grep 'full review' "$base/review-prompt.md"
test ! -e "$folder/fix-diff.patch"
verdict
review validate
echo changed >>"$base/review-result.md"
reject post
grep 'unchanged validated' "$tmp/rejected"
new_pr 6
setup_view $'kept\n## Plan Second Opinion\nhidden'
prepare
test "$(jq -r .body "$folder/pr-view.json")" = kept
verdict
echo 'findings:
  - severity: non-blocking
    criterion: 4_docs
    file: file:1
    issue: wording
    suggestion: clarify' >>"$base/verdict.txt"
review validate | grep 'status=validated'
mv "$tmp/fail" "$tmp/failed-before"
review post | grep 'status=posted'
test "$(wc -l <"$tmp/checks")" = 5
new_pr 7
prepare
verdict
echo 'findings:
  - severity: non-blocking
    criterion: 6_security_privacy
    file: file:1
    issue: private
    suggestion: remove' >>"$base/verdict.txt"
review validate | grep 'security must block'
prepare
verdict
review validate
echo broken >"$tmp/comments"
reject post
test "$(wc -l <"$tmp/posts")" = 7
test ! -e "$folder/fix-diff.patch"
