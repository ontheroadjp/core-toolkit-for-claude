#!/usr/bin/env bash
# shellcheck disable=SC2016  # assertion strings are literal Markdown excerpts; backticks must remain literal
# Contract of the playbooks and principles that /task and the /review-merge reviewer read (issues #628, #640).
set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
readonly MIN_LINES=15
readonly MAX_LINES=25
# A playbook names only its core principles; INDEX.md selects the general ones (issue #765).
readonly MAX_CORE_PRINCIPLES=3
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT
failures=0

pass() { printf 'PASS: %s\n' "$1"; }
fail() { printf 'FAIL: %s\n' "$1"; failures=$((failures + 1)); }
check() { # <description> <command...>
  local description=$1
  shift
  if "$@"; then pass "$description"; else fail "$description"; fi
}

# The base ToDo of task.md Phase 1. A playbook inserts its steps into one or more of these items (issue #747).
TODO_ITEMS='現状確認
プラン案策定
実装
検証とコミット'

# The *.md files of a directory, without the index itself.
markdown_files() { find "$1" -mindepth 1 -maxdepth 1 -name '*.md' ! -name INDEX.md -exec basename {} \; | LC_ALL=C sort; }
# File names in the first column of the INDEX.md table rows; duplicates are kept so they fail the comparison.
indexed() { sed -nE "s/^\| \[[^]]*\]\($2([a-z-]+\.md)\) \|.*/\1/p" "$1/principles/INDEX.md" | LC_ALL=C sort; }

# Prints one line per broken promise of the exploration modules in <components dir> (issue #749).
exploration_problems() {
  local root=$1 phrase
  local investigation="$root/playbooks/investigation.md" prototype="$root/playbooks/prototype.md"
  for phrase in '`commands/how.md`' '`commands/why.md`'; do
    grep -qF -- "$phrase" "$investigation" || echo "investigation.md lacks $phrase"
  done
  # how.md and why.md own their procedures: neither their lines nor the commands they prescribe may be copied.
  if grep -qE 'git (log|blame)|gh (pr|api|issue)' "$investigation" \
    || grep -qxFf <(grep -hE '^([0-9]+\.|-) ' "$root/commands/how.md" "$root/commands/why.md") "$investigation"; then
    echo 'investigation.md copies steps of how.md or why.md'
  fi
  # After approval the repository is writable, so these lines are the only limit on an experiment.
  for phrase in '`$TMPDIR/proto/` の中だけに書く' 'リポジトリへの書き込み' '新規パッケージの導入' '外部との通信' '承認後も禁止する'; do
    grep -qF -- "$phrase" "$prototype" || echo "prototype.md lacks $phrase"
  done
}

# Prints one line per problem in <components dir>; prints nothing when it is consistent.
problems() {
  local root=$1 playbooks principles file lines heading items item reference cited
  playbooks=$(markdown_files "$root/playbooks")
  principles=$(markdown_files "$root/principles")
  # Two empty lists would match each other, and every check below would pass without checking anything.
  if [ -z "$playbooks" ] || [ -z "$principles" ]; then
    echo 'no playbook or no principle file exists'
    return
  fi
  [ "$(indexed "$root" '')" = "$principles" ] || echo 'INDEX.md does not list each principle file exactly once'
  [ "$(indexed "$root" '\.\.\/playbooks\/')" = "$playbooks" ] || echo 'INDEX.md does not list each playbook file exactly once'
  for file in "$root"/principles/*.md; do
    [ "$(basename "$file")" != INDEX.md ] || continue
    lines=$(wc -l <"$file")
    { [ "$lines" -ge "$MIN_LINES" ] && [ "$lines" -le "$MAX_LINES" ]; } || echo "$(basename "$file") has $lines lines"
    for heading in '## 判断テスト' '## 見落としの兆候' '## やりすぎ・例外'; do
      grep -qxF -- "$heading" "$file" || echo "$(basename "$file") lacks $heading"
    done
  done
  for file in "$root"/playbooks/*.md; do
    for heading in '## 発動条件' '## 差し込む手順' '## 完了の証拠'; do
      grep -qxF -- "$heading" "$file" || echo "$(basename "$file") lacks $heading"
    done
    # INDEX.md and task.md state the ownership boundary once for every playbook.
    ! grep -qF 'が所有すること' "$file" || echo "$(basename "$file") repeats the ownership boundary"
    # Only principle files count; commands and other playbooks may be named freely.
    cited=$(grep -oE '[a-z-]+\.md' "$file" | sort -u | grep -cxFf <(printf '%s\n' "$principles") || true)
    { [ "$cited" -ge 1 ] && [ "$cited" -le "$MAX_CORE_PRINCIPLES" ]; } || echo "$(basename "$file") cites $cited principles"
    items=$(awk '/^## / { inside = ($0 == "## 差し込む手順") } inside && sub(/^### /, "")' "$file")
    [ -n "$items" ] || echo "$(basename "$file") inserts no step"
    [ -z "$(sort <<<"$items" | uniq -d)" ] || echo "$(basename "$file") names a ToDo item twice"
    while IFS= read -r item; do
      [ -z "$item" ] || grep -qxF -- "$item" <<<"$TODO_ITEMS" || echo "$(basename "$file") inserts into an unknown ToDo item: $item"
    done <<<"$items"
  done
  exploration_problems "$root"
  # Every *.md name that a playbook or principle mentions must be a principle, a playbook, a command
  # or a file directly under components/ (AGENTS.md, issue #630).
  while IFS= read -r reference; do
    [ -e "$root/principles/$reference" ] || [ -e "$root/playbooks/$reference" ] || [ -e "$root/commands/$reference" ] \
      || [ -e "$root/$reference" ] \
      || echo "broken reference: $reference"
  done < <(grep -ohE '[A-Za-z-]+\.md' "$root"/playbooks/*.md "$root"/principles/*.md | sort -u)
}

found=$(problems "$REPO_DIR/components")
check "playbooks and principles are consistent${found:+: $found}" [ -z "$found" ]

# Prints the problems of a copy of components/ after the given command has changed it.
problems_after() { # <command run inside the copy>
  local copy="$TMP_DIR/copy"
  rm -rf "$copy"
  mkdir -p "$copy"
  cp -R "$REPO_DIR/components/playbooks" "$REPO_DIR/components/principles" "$REPO_DIR/components/commands" \
    "$REPO_DIR/components/AGENTS.md" "$copy/"
  (cd "$copy" && "$@")
  problems "$copy"
}
# The check itself must notice each kind of drift.
detects() { # <description> <expected problem> <command run inside a copy of components/>
  local description=$1 expected=$2
  shift 2
  check "$description" grep -qF -- "$expected" <<<"$(problems_after "$@")"
}
detects 'a principle missing from the index is noticed' 'INDEX.md does not list each principle' sed -i '/^| \[.*(prove-it-works\.md)/d' principles/INDEX.md
detects 'a playbook missing from the index is noticed' 'INDEX.md does not list each playbook' sed -i '/playbooks\/bugfix\.md/d' principles/INDEX.md
detects 'a principle listed twice is noticed' 'INDEX.md does not list each principle' sed -i '/^| \[.*(prove-it-works\.md)/p' principles/INDEX.md
detects 'a playbook listed twice is noticed' 'INDEX.md does not list each playbook' sed -i '/^| \[.*playbooks\/bugfix\.md/p' principles/INDEX.md
detects 'a missing principle file is noticed' 'INDEX.md does not list each principle' rm principles/prove-it-works.md
detects 'a missing playbook file is noticed' 'INDEX.md does not list each playbook' rm playbooks/bugfix.md
detects 'an unlisted principle file is noticed' 'INDEX.md does not list each principle' cp principles/prove-it-works.md principles/extra.md
detects 'an empty set is noticed' 'no playbook or no principle file exists' sh -c 'rm playbooks/*.md && sed -i "/playbooks\//d" principles/INDEX.md'
detects 'an overlong principle is noticed' 'prove-it-works.md has' sed -i '1,$p' principles/prove-it-works.md
detects 'a missing judgement test is noticed' 'lacks ## 判断テスト' sed -i '/^## 判断テスト$/d' principles/prove-it-works.md
detects 'a broken reference is noticed' 'broken reference: gone.md' sed -i '$a `gone.md`' playbooks/general.md
detects 'an unlisted playbook file is noticed' 'INDEX.md does not list each playbook' cp playbooks/general.md playbooks/extra.md
detects 'a playbook without a trigger is noticed' 'general.md lacks ## 発動条件' sed -i '/^## 発動条件$/d' playbooks/general.md
detects 'a playbook that inserts nothing is noticed' 'general.md inserts no step' sed -i '/^### /d' playbooks/general.md
detects 'an unknown ToDo item is noticed' 'unknown ToDo item: 公開' sed -i 's/^### 実装$/### 公開/' playbooks/general.md
detects 'a repeated ToDo item is noticed' 'general.md names a ToDo item twice' sed -i 's/^### プラン案策定$/### 実装/' playbooks/general.md
detects 'a repeated ownership section is noticed' 'general.md repeats the ownership boundary' sed -i '$a ## `/task` が所有すること' playbooks/general.md
detects 'a fourth principle in a playbook is noticed' 'general.md cites 4 principles' sed -i '$a `prove-it-works.md`' playbooks/general.md
detects 'an investigation that drops why.md is noticed' 'investigation.md lacks `commands/why.md`' sed -i 's/`commands\/why\.md`//g' playbooks/investigation.md
detects 'a command copied from why.md is noticed' 'investigation.md copies steps' sed -i '$a `git blame` で導入時点まで遡る。' playbooks/investigation.md
detects 'a step copied from how.md is noticed' 'investigation.md copies steps' sh -c 'grep -F -- "- **一次情報**" commands/how.md >>playbooks/investigation.md'
detects 'a prototype without its isolated directory is noticed' 'prototype.md lacks `$TMPDIR/proto/`' sed -i 's/\$TMPDIR\/proto\//$TMPDIR/g' playbooks/prototype.md
detects 'a prototype that may use the network is noticed' 'prototype.md lacks 外部との通信' sed -i 's/外部との通信//g' playbooks/prototype.md
# A module may serve only some steps, such as investigation before the plan.
partial=$(problems_after sed -i -e '/^### 実装$/,/^## /{/^## /!d}' playbooks/feature.md)
check "a playbook may insert into only some ToDo items${partial:+: $partial}" [ -z "$partial" ]

INDEX="$REPO_DIR/components/principles/INDEX.md"
has() { check "$3" grep -qF -- "$2" "$1"; }
# Only text can hold these approval boundaries, so they are checked, but by their key terms:
# rewording a sentence must not fail the test (issue #763).
states() { check "$3" grep -qE -- "$2" "$1"; }
states "$INDEX" '承認ゲート.*L0.*セキュリティ.*解除されない' 'the priority order does not waive the safeguards'
states "$INDEX" '承認ゲート.*Phase 2 以降.*`/task` が所有' 'the index states the ownership boundary for every playbook'
states "$INDEX" '承認範囲.*Step 3\.0.*`hold`' 'the index sends scope changes to re-approval or hold'
has "$INDEX" 'backnotprop/pstack' 'the index credits the source'

LICENSE="$REPO_DIR/components/principles/LICENSE-pstack"
has "$LICENSE" 'Copyright (c) 2026 Lauren Tan' 'the source copyright notice is kept'
has "$LICENSE" 'Permission is hereby granted, free of charge' 'the source permission notice is kept'

TASK="$REPO_DIR/components/commands/task.md"
has "$TASK" '<Command root>/../principles/INDEX.md' 'workers resolve the index from the command root'
states "$TASK" '原則.*承認済み.*変える必要.*push もせず.*`hold`' 'Phase 3 holds when a principle would change the approved plan'
# The PR body is the durable record that scripts/analyze_playbook_principles.py aggregates (issue #651).
PR_TEMPLATE="$REPO_DIR/components/templates/pr.md"
for line in '## Playbook and principles' 'Playbooks:' '- `[playbook name]`: [why it applied, in one line]' 'Principles that changed a decision:' '- `[principle name]`: [the decision it changed, in one line]'; do
  check "the PR template has the record line: $line" grep -qxF -- "$line" "$PR_TEMPLATE"
done
has "$INDEX" 'Playbook and principles' 'the index names the record section of the PR body'
has "$TASK" 'Playbook and principles' 'task names the record section of the PR body'
copied=''
while IFS= read -r name; do
  if grep -qF -- "$name" "$TASK"; then copied+=" $name"; fi
done < <(markdown_files "$REPO_DIR/components/principles")
check "task does not copy the principle list${copied:+:$copied}" [ -z "$copied" ]

if ((failures > 0)); then
  printf '\n%d playbook and principle contract test(s) failed.\n' "$failures"
  exit 1
fi
printf '\nAll playbook and principle contract tests passed.\n'
