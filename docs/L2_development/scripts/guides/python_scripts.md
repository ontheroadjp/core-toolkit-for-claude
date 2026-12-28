# scripts/

このディレクトリには、このリポジトリで使用する Python スクリプトを置く。ログと PR 履歴を分析するスクリプトがある。対象リポジトリに配布する shell スクリプトは `components/scripts/`、ユーザー環境全体に導入する status line の資産は `components_global/scripts/` に置く。

## ファイル一覧

| ファイル | 用途 |
|---|---|
| `aggregate_native_logs.py` | Claude Code / Codex の native log を ISO 週で集計し `logs/native-weekly/summary.jsonl` に追記する |
| `analyze_playbook_principles.py` | PR 本文の記録と AI のログから、Playbook と原則の効果を集計する |
| `lib/analyze_common.py` | 上の2つのスクリプトが使う repo root 解決と JSON 出力の共通処理 |

## 配布用スクリプト

project-local の shell スクリプトは [Project-local スクリプトの利用ガイド](project_scripts.md)、global の status line は [Global スクリプトの利用ガイド](global_scripts.md) を参照する。

## テスト

```bash
uv sync --locked
uv run --locked pytest -q tests/scripts/
```

## native log の週次集計

```bash
python3 scripts/aggregate_native_logs.py            # 直前の完了週を追記
python3 scripts/aggregate_native_logs.py --check    # 欠週を表示（書き込まず、あれば終了コード1）
python3 scripts/aggregate_native_logs.py --backfill # 要約に未記録の完了週をすべて追記
```

`--week YYYY-Www` で完了済みの特定週を指定できる。要約は追記専用で、同じ `(week, agent, model, repo)` は再実行しても重複しない。トークン・cache ratio・セッション数・turn 数は両エージェントで取得し、`duplicate_reads` と `steps_to_first_read` は Claude Code のみ（Codex は構造化された read イベントが無いため `null`）。model・cwd が解決できない、または turn が無いセッションは行にせず、理由つきで `skipped_sessions` に報告する。native log の保持期間は短いため、`--check` を定期的に実行して欠週を回復する。

## Playbook と原則の効果の集計

```bash
python3 scripts/analyze_playbook_principles.py                     # 全期間
python3 scripts/analyze_playbook_principles.py --since 2026-12-27  # この日以降の merge とログだけ
python3 scripts/analyze_playbook_principles.py --repo org/toolkit --repo org/app --since 2026-12-27
```

ログイン済みの `gh` が必要である。GitHub とログを読むだけで、何も書き込まない。結果は JSON で標準出力に出る。見直し案まで必要な場合は、`principle-improvement` スキルを使う。

| 項目 | 意味 |
|---|---|
| `prs` | merge 済み PR の数と、記録あり・記録なし・形式不正・未知の名前の内訳 |
| `principles` | 原則ごとの、判断を変えた PR の数と、変えた判断。使われていない原則も0回で出る |
| `playbooks` | Playbook ごとの PR 数、手戻りのあった PR と率、ミス件数、停止件数。PR がなければ率は `null` |
| `mistakes`・`stops` | ログの件数、紐付けできなかった件数、種類ごとの一覧 |
| `by_repo` | `--repo` 指定時のみ。リポジトリ別の PR 数、原則、Playbook の内訳（ログを除く） |
| `mechanize_candidates` | 期間内の未解決ミスが2件以上あるカテゴリと件数、見出しの一覧 |

`--repo` を指定すると指定先だけを集計する。大文字小文字だけが違う指定は最初の表記にまとめ、PR は `owner/name#N` で示す。ログはローカルのものを一度だけ読み、複数リポジトリの集計では全件を `unlinked` に数える。

手戻りは、PR の作成より後に commit が追加されたことを指す。ログは `issue_pr` で PR に紐付ける。

読むときの注意:

- 記録の形式は `components/templates/pr.md` で定める。この節を持たない PR は「記録なし」に数える。
- PR 本文は Phase 3 より前に作るため、レビュー指摘や CI 失敗の修正だけで使った原則は含まれない。
- 数字は相関であり、Playbook や原則の良し悪しを証明しない。手戻りやミスは、作業の難しさにも左右される。
- いずれかのリポジトリで期間絞り込み前の PR 数が `--limit`（既定は1000）に達すると、不完全な数字を出さずに失敗する。値を上げて再実行する。
