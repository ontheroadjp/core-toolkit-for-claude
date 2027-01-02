#!/usr/bin/env bash
# shellcheck disable=SC2016  # assertion strings are literal Markdown excerpts; backticks must remain literal
# Contract of /work-host (issue #735): independent of the routes it must outlive, and safe when it repairs the
# toolkit itself. The named code blocks of the command are extracted and run, so a broken block cannot pass as text.
set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)
COMMAND="$REPO_DIR/components/commands/work-host.md"
SKILL="$REPO_DIR/components/skills/work-host/SKILL.md"
GIT_PR="$REPO_DIR/components/commands/git-pr.md"
REVIEW_MERGE="$REPO_DIR/components/commands/review-merge.md"
TMP_DIR=$(cd "$(mktemp -d)" && pwd -P)
# Pinned copies are read-only on purpose.
trap 'chmod -R u+w "$TMP_DIR"; rm -rf "$TMP_DIR"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 XDG_CONFIG_HOME="$TMP_DIR/xdg"
failures=0

pass() { printf 'PASS: %s\n' "$1"; }
fail() { printf 'FAIL: %s\n' "$1"; failures=$((failures + 1)); }
check() { # <description> <command...>
  local description=$1
  shift
  if "$@"; then pass "$description"; else fail "$description"; fi
}
refute() { # <description> <command...>
  local description=$1
  shift
  if "$@"; then fail "$description"; else pass "$description"; fi
}
has() { check "$3" grep -qF -- "$2" "$1"; }

# Prints the content of the fenced block "<fence><info>", without the indentation of its fence.
block() { # <info string>
  awk -v info="$1" '
    !inside && match($0, /^ *`+/) && substr($0, RLENGTH + 1) == info {
      fence = substr($0, 1, RLENGTH); indent = gsub(/ /, "", fence); inside = 1; next
    }
    inside && substr($0, indent + 1) == fence { exit }
    inside { print substr($0, indent + 1) }' "$COMMAND"
}
for name in input pin review-input; do
  block "bash work-host-$name" >"$TMP_DIR/$name.sh"
  check "the block work-host-$name exists" [ -s "$TMP_DIR/$name.sh" ]
  check "the block work-host-$name parses" bash -n "$TMP_DIR/$name.sh"
done

# --- Input: exactly one issue, no options. ---
check 'one issue is accepted' [ "$(bash "$TMP_DIR/input.sh" '#123')" = 'issue=123' ]
rejects_input() { ! bash "$TMP_DIR/input.sh" "$@" >/dev/null; }
check 'no argument is rejected' rejects_input
check 'two arguments are rejected' rejects_input '#1' '#2'
for input in '' '123' '#0' '#01' '#1 #2' '#1 ' ' #1' '#1,#2' '#x' '--no-container #1' '#1 --agent codex' $'#1\n#2' 'https://github.com/o/r/issues/1'; do
  check "rejected input: ${input@Q}" rejects_input "$input"
done

# --- Independence: the host branches of these assets are removed later. ---
# One section names them to forbid them and to redirect references in shared assets.
has "$COMMAND" '出力が切れない範囲で読み取り専用のシェルコマンドも使える' 'bounded shell reads work independently'
has "$COMMAND" 'シェルに切り替えず報告する' 'failed reads cannot be bypassed'
redirect_heading='## 共有資産の読み替え'
redirects=$(awk -v heading="$redirect_heading" '/^## / { inside = ($0 == heading) } inside' "$COMMAND")
body=$(awk -v heading="$redirect_heading" '/^## / { inside = ($0 == heading) } !inside' "$COMMAND"; cat "$SKILL")
readonly FORBIDDEN='(^|[^a-z-])(work|work-multi|work-multi-auto|task|task-manager|review-merge)\.md|second-opinion|container-worker|--no-container|worker_runtime|--agent|docker (run|build|exec)'
refute 'nothing outside the redirect section uses a normal route' grep -nE -- "$FORBIDDEN" <<<"$body"
check 'the pattern would notice such a use' grep -qE -- "$FORBIDDEN" <<<'read `task.md`'
for name in work.md work-multi.md task.md task-manager.md review-merge.md skills/second-opinion container-worker.sh; do
  check "the redirect section forbids $name" grep -qF -- "\`$name\`" <<<"$(grep -F '読まず、呼ばない' <<<"$redirects")"
done

# --- Every pinned asset that the command names exists. ---
missing=''
while IFS= read -r asset; do
  compgen -G "$REPO_DIR/components/$asset" >/dev/null || missing+=" $asset"
done < <(grep -oE '<TOOLKIT>/[A-Za-z0-9_./*-]+' "$COMMAND" | sed 's/^<TOOLKIT>\///' | sort -u)
check "all named assets exist${missing:+:$missing}" [ -z "$missing" ]
refute 'after the pin, no installed script is run' grep -nE 'bash "?(\.claude|\.codex)/' "$COMMAND"

# --- Pin: assets come from origin/main of the toolkit, not from a working tree or the target repository. ---
commit_all() { git -C "$1" add -A && git -C "$1" -c user.name=t -c user.email=test-fixture.invalid commit -qm "$2"; }
TOOLKIT="$TMP_DIR/toolkit"
TARGET="$TMP_DIR/target"
SESSION="$TMP_DIR/session"
mkdir -p "$TOOLKIT/components" "$SESSION"
cp -R "$REPO_DIR/components/commands" "$REPO_DIR/components/scripts" "$REPO_DIR/components/hooks" "$TOOLKIT/components/"
git init -q -b main "$TOOLKIT"
commit_all "$TOOLKIT" base
git init -q --bare -b main "$TMP_DIR/toolkit.git"
git -C "$TOOLKIT" remote add origin "$TMP_DIR/toolkit.git"
git -C "$TOOLKIT" push -q origin main
base=$(git -C "$TOOLKIT" rev-parse HEAD)

git init -q -b main "$TARGET"
mkdir -p "$TARGET/components/scripts" "$TARGET/components/commands"
ln -s "$TOOLKIT/components" "$TARGET/.toolkit"
printf 'target decoy\n' | tee "$TARGET/components/scripts/merge-pr.sh" >"$TARGET/components/commands/work-host.md"
commit_all "$TARGET" decoy

# Local changes and unmerged commits of the toolkit must not reach the pinned copy.
printf 'broken\n' >"$TOOLKIT/components/scripts/merge-pr.sh"
commit_all "$TOOLKIT" 'unmerged change'
fixed=$(git -C "$TOOLKIT" rev-parse HEAD)
printf 'uncommitted\n' >"$TOOLKIT/components/scripts/check-delivery-snapshot.sh"

run_pin() { (cd "$TARGET" && bash "$TMP_DIR/pin.sh" "$SESSION" "$@"); }
value() { sed -n "s/^$1=//p"; }
first=$(run_pin)
pinned=$(value toolkit <<<"$first")
check 'the pin reports the merged commit' [ "$(value commit <<<"$first")" = "$base" ]
check 'the pin finds the toolkit, not the target repository' [ "$(value toolkit_root <<<"$first")" = "$TOOLKIT" ]
has "$COMMAND" '<TOOLKIT>/scripts/check-docs-sync-inputs.sh' 'Phase 2 uses the pinned input check'
has "$COMMAND" 'Phase 3 の修正と明示' 'fix reruns identify Phase 3'
for asset in scripts/merge-pr.sh scripts/check-delivery-snapshot.sh scripts/check-docs-sync-inputs.sh commands/work-host.md; do
  check "the pinned $asset is the merged version" cmp -s "$pinned/$asset" "$REPO_DIR/components/$asset"
done
printf 'new\n' >"$TARGET/untracked.txt"
check 'a pinned script runs and reports on the target repository' [ "$(cd "$TARGET" && CLAUDE_CODE_KIT_SESSION_ID=test CLAUDE_CODE_KIT_TMP_ROOT="$TMP_DIR/root" bash "$pinned/scripts/worktree-status.sh")" = '?? untracked.txt' ]
check 'pinning again gives the same result' [ "$(run_pin)" = "$first" ]
check 'pinned files are not writable' [ -z "$(find "$pinned" -type f -perm -u+w)" ]
check 'no partial copy is left' [ -z "$(find "$SESSION/work-host" -maxdepth 1 -name 'partial.*')" ]
replaced=$(run_pin "$fixed")
check 'an approved revision can replace the pin' grep -qx broken "$(value toolkit <<<"$replaced")/scripts/merge-pr.sh"
check 'the replacement keeps the first pin' cmp -s "$pinned/scripts/merge-pr.sh" "$REPO_DIR/components/scripts/merge-pr.sh"

stops() { # <expected reason> <pin arguments...>
  local reason=$1 output code=0
  shift
  output=$(run_pin "$@" 2>/dev/null) || code=$?
  [ "$code" -eq 3 ] && grep -qF -- "$reason" <<<"$output"
}
check 'an unknown revision stops' stops 'unknown toolkit revision' 0000000000000000000000000000000000000001
mv "$TMP_DIR/toolkit.git" "$TMP_DIR/toolkit.away"
check 'an unreachable origin stops instead of using local files' stops 'cannot fetch origin/main'
mv "$TMP_DIR/toolkit.away" "$TMP_DIR/toolkit.git"
unlink "$TARGET/.toolkit"
check 'a missing installation stops' stops 'not installed'
mkdir -p "$TARGET/.toolkit/commands"
printf 'copy\n' >"$TARGET/.toolkit/commands/work-host.md"
check 'a copied file does not name a toolkit' stops 'not a link into the toolkit'

# --- Review input: the reviewer sees neither the implementer choices nor unrelated comments. ---
REVIEW="$SESSION/review"
review_input() { # <PR body> <comments JSON array>
  jq -n --arg body "$1" '{number: 1, body: $body}' >"$SESSION/pr-view.full.json"
  jq -n --argjson comments "$2" '{comments: $comments}' >"$SESSION/pr-comments.json"
  bash "$TMP_DIR/review-input.sh" "$SESSION"
}
mkdir -p "$REVIEW"
printf 'stale\n' | tee "$REVIEW/previous-review.md" >"$REVIEW/fix-diff.patch"
review_input $'Closes #1\n\n## Playbook and principles\r\nhidden-a\n\n## Plan Second Opinion\nhidden-b\n\n## Summary\nkept' '[]'
check 'the two record sections are removed' [ "$(jq -r .body "$REVIEW/pr-view.json")" = $'Closes #1\n\n## Summary\nkept' ]
check 'a first review has no previous result' [ ! -e "$REVIEW/previous-review.md" ]
check 'a stale fix diff is removed' [ ! -e "$REVIEW/fix-diff.patch" ]

# The comment that /work-host posts must be found by its own next round and by the existing review command.
sha=$(printf 'a%.0s' {1..40})
result=$(block 'text work-host-result' | sed -e "s/<full sha>/$sha/" -e 's/<approve|changes_requested>/changes_requested/')
comments=$(jq -n --arg result "$result" '[
  {viewerDidAuthor: true, createdAt: "2026-01-01T00:00:00Z", body: ($result | sub("work-host"; "older"))},
  {viewerDidAuthor: true, createdAt: "2026-01-02T00:00:00Z", body: $result},
  {viewerDidAuthor: false, createdAt: "2026-01-03T00:00:00Z", body: ($result | sub("work-host"; "stranger"))},
  {viewerDidAuthor: true, createdAt: "2026-01-04T00:00:00Z", body: "- [fix] a.sh:1 reason"}]')
review_input 'body' "$comments"
check 'the latest own result is found again' [ "$(cat "$REVIEW/previous-review.md")" = "$result" ]
existing_filter=$(sed -n "/^    jq -r '\[\.comments/,/' \"<SESSION_TMP_DIR>/p" "$REVIEW_MERGE" | sed "1s/^    jq -r '//; \$s/' \"<SESSION_TMP_DIR>.*//")
check 'the existing review command finds the same result' [ "$(jq -r "$existing_filter" "$SESSION/pr-comments.json")" = "$result" ]
refute 'unreadable input fails instead of passing the full body' bash "$TMP_DIR/review-input.sh" "$TMP_DIR/no-session" 2>/dev/null

# --- Safeguards that only the text can hold. ---
has "$COMMAND" 'AI が自分の判断で選んだり、他のコマンドの失敗時に自動で切り替えたりしない' 'only the user starts the recovery route'
has "$COMMAND" '明確な承認を得るまで、1.3 へ進まない' 'the plan needs approval'
has "$COMMAND" '`verify-session-approved.sh amend` を実行する' 'a deviation needs approval again'
has "$COMMAND" '毎回 `check-delivery-snapshot.sh` を実行し、`OK` 以外なら書き込まずに停止する' 'every remote write is checked'
has "$COMMAND" '対象 head の `ci-gate` の成功が必須である' 'the merge needs ci-gate'
has "$COMMAND" '`gh pr merge` を直接実行しない' 'the merge goes through the shared script'
has "$COMMAND" '`docs/L0_concept/` は編集しない' 'L0 stays protected'
has "$COMMAND" 'メールアドレスを含む trailer を書かない' 'commit messages carry no email address'
has "$COMMAND" 'プランの承認をこの承認とみなさない' 'replacing a pinned asset needs its own approval'
has "$COMMAND" '除いた2つの節に個人情報・秘密情報がないかを、親が確認する' 'the parent checks the hidden sections'
has "$COMMAND" '結果を使わずに停止し、差分を報告する' 'a review that changed the working tree is discarded'

has "$COMMAND" '同じ失敗の記録を対象に加える' 'the logs are searched again before the status update'
has "$COMMAND" 'pending-log.sh address "#<N>" <ID>...' 'the status is updated in the PR of the fix'
has "$GIT_PR" '`/task`・`/work-host` から呼ばれた場合は、push の前に' 'git-pr checks the log entries for /work-host too'

# --- git-pr: the new caller gets the delivery checks. ---
contract=$(awk '/^### `\/work-host` から呼ばれた場合$/ { inside = 1; next } /^## / { inside = 0 } inside' "$GIT_PR")
for item in 'SESSION_TMP_DIR' 'check-delivery-snapshot.sh' '--no-follow-tags --recurse-submodules=no' 'HEAD:refs/heads/<作業ブランチ>' '`--repo`・`--base`・`--head`'; do
  check "git-pr requires for /work-host: $item" grep -qF -- "$item" <<<"$contract"
done

# --- Lists. ---
managed=$(awk '/^<!-- BEGIN core-toolkit-for-claude/ { inside = 1; next } /^<!-- END core-toolkit-for-claude/ { inside = 0 } inside' "$REPO_DIR/AGENTS.md")
check 'AGENTS.md carries the distributed block unchanged' [ "$managed" = "$(cat "$REPO_DIR/components/AGENTS.md")" ]
has "$REPO_DIR/components/AGENTS.md" '| `/work-host` (`work-host.md`) |' 'the distributed AGENTS.md lists /work-host'
check 'each rule that requires /work names the exception' [ "$(grep -cF 'ユーザーが `/work-host` を明示した場合' "$REPO_DIR/components/AGENTS.md")" -eq 3 ]
for page in site/guide/index.md site/ja/guide/index.md site/zh/guide/index.md; do
  has "$REPO_DIR/$page" '| `/work-host` |' "$page lists /work-host"
done

# --- Distribution: install twice into a fresh repository. install.sh needs PyYAML. ---
if python3 -I -c 'import yaml' 2>/dev/null; then
  PROJECT="$TMP_DIR/project"
  git init -q "$PROJECT"
  mkdir -p "$TMP_DIR/home"
  links() { (cd "$PROJECT" && find .toolkit .claude .codex -type l -printf '%p -> %l\n' | LC_ALL=C sort); }
  install_toolkit() { (cd "$PROJECT" && HOME="$TMP_DIR/home" bash "$REPO_DIR/install.sh" >/dev/null); }
  install_toolkit
  first_links=$(links)
  install_toolkit
  check 'a second install changes no link' [ "$(links)" = "$first_links" ]
  for agent in .claude .codex; do
    check "$agent skill is linked" [ "$(readlink "$PROJECT/$agent/skills/work-host")" = "$REPO_DIR/components/skills/work-host" ]
  done
elif [ -n "${CI:-}" ]; then
  fail 'the distribution check needs PyYAML in CI'
else
  printf 'SKIP: the distribution check needs PyYAML\n'
fi

if ((failures > 0)); then
  printf '\n%d /work-host test(s) failed.\n' "$failures"
  exit 1
fi
printf '\nAll /work-host tests passed.\n'
