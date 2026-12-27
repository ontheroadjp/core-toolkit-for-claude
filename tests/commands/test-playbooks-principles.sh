#!/usr/bin/env bash
# shellcheck disable=SC2016  # assertion strings are literal Markdown excerpts; backticks must remain literal
# Contract of the playbooks and principles that /task and the /review-merge reviewer read (issues #628, #640).
set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
readonly MIN_LINES=15
readonly MAX_LINES=25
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

# The agreed set. Adding or removing an asset is a deliberate change that updates this list.
PLAYBOOKS='bugfix.md
feature.md
general.md
refactoring.md
trivial.md'
PRINCIPLES='attack-the-premise.md
boundary-discipline.md
build-the-lever.md
curate-principles.md
encode-lessons-in-structure.md
fix-root-causes.md
foundational-thinking.md
laziness-protocol.md
least-privilege-and-separation.md
make-operations-idempotent.md
migrate-callers-then-delete-legacy-apis.md
minimize-reader-load.md
model-the-domain.md
prove-it-works.md
redesign-from-first-principles.md
subtract-before-you-add.md
test-behavior-not-implementation.md
type-system-discipline.md'

markdown_files() { find "$1" -mindepth 1 -maxdepth 1 -name '*.md' -exec basename {} \; | LC_ALL=C sort; }
# File names in the first column of the INDEX.md table rows; duplicates are kept so they fail the comparison.
indexed() { sed -nE "s/^\| \[[^]]*\]\($2([a-z-]+\.md)\) \|.*/\1/p" "$1/principles/INDEX.md" | LC_ALL=C sort; }

# Prints one line per problem in <components dir>; prints nothing when it is consistent.
problems() {
  local root=$1 file lines heading reference
  [ "$(markdown_files "$root/playbooks")" = "$PLAYBOOKS" ] || echo 'the playbook files differ from the agreed set'
  [ "$(markdown_files "$root/principles" | grep -vx 'INDEX.md')" = "$PRINCIPLES" ] || echo 'the principle files differ from the agreed set'
  [ "$(indexed "$root" '')" = "$PRINCIPLES" ] || echo 'INDEX.md does not list each principle exactly once'
  [ "$(indexed "$root" '\.\.\/playbooks\/')" = "$PLAYBOOKS" ] || echo 'INDEX.md does not list each playbook exactly once'
  for file in "$root"/principles/*.md; do
    [ "$(basename "$file")" != INDEX.md ] || continue
    lines=$(wc -l <"$file")
    { [ "$lines" -ge "$MIN_LINES" ] && [ "$lines" -le "$MAX_LINES" ]; } || echo "$(basename "$file") has $lines lines"
    for heading in '## 判断テスト' '## 見落としの兆候' '## やりすぎ・例外'; do
      grep -qxF -- "$heading" "$file" || echo "$(basename "$file") lacks $heading"
    done
  done
  for file in "$root"/playbooks/*.md; do
    for heading in '## 調査と計画（Step 1〜2）' '## 実装（Step 3）' '## 検証（Step 3）' '## `/task` が所有すること'; do
      grep -qxF -- "$heading" "$file" || echo "$(basename "$file") lacks $heading"
    done
  done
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

# The check itself must notice each kind of drift.
detects() { # <description> <expected problem> <command run inside a copy of components/>
  local description=$1 expected=$2 copy="$TMP_DIR/copy"
  shift 2
  rm -rf "$copy"
  mkdir -p "$copy"
  cp -R "$REPO_DIR/components/playbooks" "$REPO_DIR/components/principles" "$REPO_DIR/components/commands" \
    "$REPO_DIR/components/AGENTS.md" "$copy/"
  (cd "$copy" && "$@")
  check "$description" grep -qF -- "$expected" <<<"$(problems "$copy")"
}
detects 'a principle missing from the index is noticed' 'INDEX.md does not list each principle' sed -i '/^| \[.*(prove-it-works\.md)/d' principles/INDEX.md
detects 'a playbook missing from the index is noticed' 'INDEX.md does not list each playbook' sed -i '/playbooks\/bugfix\.md/d' principles/INDEX.md
detects 'a missing principle file is noticed' 'the principle files differ' rm principles/prove-it-works.md
detects 'an unlisted principle file is noticed' 'the principle files differ' cp principles/prove-it-works.md principles/extra.md
detects 'a missing judgement test is noticed' 'lacks ## 判断テスト' sed -i '/^## 判断テスト$/d' principles/prove-it-works.md
detects 'a broken reference is noticed' 'broken reference: gone.md' sed -i '$a `gone.md`' playbooks/general.md

# The site describes every principle in each language, so a new principle must reach all three pages (issue #630).
site_lists_principles() { # <page>
  [ "$(sed -nE 's/^\| `([a-z-]+)` \| .+ \|$/\1.md/p' "$1" | LC_ALL=C sort)" = "$PRINCIPLES" ]
}
for page in site/developer/index.md site/ja/developer/index.md site/zh/developer/index.md; do
  check "$page describes each principle exactly once" site_lists_principles "$REPO_DIR/$page"
done
sed '/^| `prove-it-works` |/d' "$REPO_DIR/site/developer/index.md" >"$TMP_DIR/site-page.md"
if site_lists_principles "$TMP_DIR/site-page.md"; then
  fail 'a principle missing from a site page is noticed'
else
  pass 'a principle missing from a site page is noticed'
fi

INDEX="$REPO_DIR/components/principles/INDEX.md"
has() { check "$3" grep -qF -- "$2" "$1"; }
has "$INDEX" '確認済みのユーザー指示 > 必ず守る制約（L0・セキュリティ・`commands/coding-*.md`） > 原則 > 曖昧な issue の実装メモ・暗黙の慣習' 'the index states the priority order'
has "$INDEX" '承認ゲート、L0 の直接編集禁止、セキュリティ・プライバシーの指摘は、この順位では解除されない' 'the priority order does not waive the safeguards'
has "$INDEX" '黙って従わず' 'the index surfaces a conflict before following the instruction'
has "$INDEX" '明示的に確認した場合だけ' 'the index accepts an override only after explicit confirmation'
has "$INDEX" '| `/task` Phase 3 の修正 |' 'the index covers Phase 3 fixes'
has "$INDEX" '| `/task-manager` の委譲・プランの比較と統合 |' 'the index covers plan comparison by the parent'
has "$INDEX" '| `/review-merge` のレビュー |' 'the index covers independent review'
has "$INDEX" '| `/mtg` の提案・見解 |' 'the index covers mtg proposals'
has "$INDEX" '全文 Read' 'the index requires reading an applied principle in full'
has "$INDEX" 'ワイルドカード指定や一括読みは禁止' 'the index forbids wildcard and bulk reads'
has "$INDEX" '同じ会話で読んだこの索引・Playbook・原則は再読しない' 'the index forbids rereading in the same conversation'
has "$INDEX" '変えた判断' 'the index asks for the decisions a principle changed'
has "$INDEX" 'Step 3.0' 'the index sends scope changes to re-approval'
has "$INDEX" 'backnotprop/pstack' 'the index credits the source'

# trivial.md lightens Phase 1, so it must stay hard to choose by mistake and must not weaken the gates (issue #641).
TRIVIAL="$REPO_DIR/components/playbooks/trivial.md"
has "$TRIVIAL" '次をすべて満たす場合だけ使う' 'trivial.md requires every eligibility condition'
has "$TRIVIAL" '迷ったら使わない' 'trivial.md is not used when in doubt'
has "$INDEX" '`trivial.md` は、条件を1つでも満たさない場合や迷う場合は選ばず' 'the index falls back when trivial.md is in doubt'
# The upper row wins, and general.md accepts anything, so trivial.md must come after the specific playbooks and before general.md.
playbook_order=$(sed -nE 's/^\| \[[^]]*\]\(\.\.\/playbooks\/([a-z-]+)\.md\) \|.*/\1/p' "$INDEX" | tr '\n' ' ')
check 'the index prefers specific playbooks, then trivial.md, then general.md' [ "$playbook_order" = 'bugfix feature refactoring trivial general ' ]

# Deficient upstream data shapes are questioned before planning around them (issue #681).
FOUNDATIONAL="$REPO_DIR/components/principles/foundational-thinking.md"
REDESIGN="$REPO_DIR/components/principles/redesign-from-first-principles.md"
has "$INDEX" '新しいロジック・集計・変換を書く前に、データの形、入出力の契約、土台を決める' 'the index triggers foundational-thinking before new logic'
has "$FOUNDATIONAL" '下流で補わず、上流の形を直す' 'foundational-thinking fixes a deficient shape upstream'
has "$REDESIGN" '推奨しないと明記し、中断して上流を先に直すことを勧める' 'redesign recommends an upstream-first pause over a workaround'
has "$REDESIGN" '具体的な証拠' 'the pause recommendation needs concrete evidence'
has "$REDESIGN" '人間が決めた後は蒸し返さない' 'a decided pause question is not reopened'
check 'redesign does not name an approved scope before approval' [ "$(grep -cF '承認範囲' "$REDESIGN")" -eq 0 ]

LICENSE="$REPO_DIR/components/principles/LICENSE-pstack"
has "$LICENSE" 'Copyright (c) 2026 Lauren Tan' 'the source copyright notice is kept'
has "$LICENSE" 'Permission is hereby granted, free of charge' 'the source permission notice is kept'

TASK="$REPO_DIR/components/commands/task.md"
has "$TASK" '`principles/INDEX.md` を Read し、その規則に従って Playbook を1つと該当する原則を選び、全文 Read する' 'task Phase 1 reads the index, one playbook and the applicable principles'
has "$TASK" '選んだ Playbook と、適用した原則ごとに変えた判断' 'the internal plan records the playbook and the changed decisions'
has "$TASK" '<Command root>/../principles/INDEX.md' 'workers resolve the index from the command root'
has "$TASK" '`install.sh` の再実行が必要なことを内部プランと最終報告に書き' 'task continues and reports when the assets are not installed'
has "$TASK" 'Phase 2 以降はこのファイルが所有する' 'task keeps ownership of its gates and later phases'
has "$TASK" '当てはまる原則（特に「不具合と検証」）を選び直す' 'Phase 3 fixes select the applicable principles again'
has "$TASK" '`INDEX.md` と選んだ原則は、内容が会話に残っていれば再読せず' 'Phase 3 selection reuses the index already read'
has "$TASK" '承認済みの方法・範囲・完了条件を変える必要がある場合は、修正も push もせず `hold`' 'Phase 3 holds when a principle would change the approved plan'
has "$TASK" '`trivial.md` を選んだ場合だけ、各項目を1行で書いてよく' 'only trivial.md allows a concise internal plan'
has "$TASK" '完了条件・変更対象・検証方法・利用ツール・ファイル一覧・タスクリストは `N/A` にしない' 'a concise plan still fixes the approved scope'
has "$TASK" '短くしてよいのは記載だけで、ユーザーへの提示と承認' 'a concise plan still needs approval and the later gates'
# The PR body is the durable record that scripts/analyze_playbook_principles.py aggregates (issue #651).
PR_TEMPLATE="$REPO_DIR/components/templates/pr.md"
for line in '## Playbook and principles' 'Playbook: `[playbook name]`' 'Principles that changed a decision:' '- `[principle name]`: [the decision it changed, in one line]'; do
  check "the PR template has the record line: $line" grep -qxF -- "$line" "$PR_TEMPLATE"
done
has "$INDEX" 'PR テンプレートの「Playbook and principles」の形式で残す' 'the index sends the record to the PR body'
has "$INDEX" '読んだだけの原則や、判断を変えなかった原則は書かない' 'the index keeps unused principles out of the record'
has "$TASK" '判断を変えた原則だけを、テンプレートの固定形式のまま書く' 'task Phase 2 fills in the record'
copied=''
while IFS= read -r name; do
  if grep -qF -- "$name" "$TASK"; then copied+=" $name"; fi
done <<<"$PRINCIPLES"
check "task does not copy the principle list${copied:+:$copied}" [ -z "$copied" ]

if ((failures > 0)); then
  printf '\n%d playbook and principle contract test(s) failed.\n' "$failures"
  exit 1
fi
printf '\nAll playbook and principle contract tests passed.\n'
