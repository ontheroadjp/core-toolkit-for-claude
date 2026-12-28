# scripts/

このディレクトリには、このリポジトリで使用する Python スクリプトを置く。ログと PR 履歴を分析するスクリプトがある。対象リポジトリに配布する shell スクリプトは `components/scripts/`、ユーザー環境全体に導入する status line の資産は `components_global/scripts/` に置く。

## ファイル一覧

| ファイル | 用途 |
|---|---|
| `aggregate_native_logs.py` | ホストとコンテナ worker の Claude Code / Codex の native log を ISO 週で集計し `logs/native-weekly/summary.jsonl` に追記する |
| `analyze_playbook_principles.py` | PR 本文の記録と AI のログから、Playbook と原則の効果を集計し、短期間に続いた修正 PR を監査候補として示す |
| `analyze_worker_friction.py` | Claude Code / Codex CLI / Antigravity CLI の native log から、コンテナ worker の失敗と `--no-container` の実行を数える |
| `lib/analyze_common.py` | 上の3つのスクリプトが使う repo root 解決と JSON 出力の共通処理 |
| `lib/container_logs.py` | `aggregate_native_logs.py` が使う、コンテナ worker の Docker volume からのログの書き出し |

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

`--week YYYY-Www` で完了済みの特定週を指定できる。要約は追記専用で、同じ `(week, source, agent, model, repo)` は再実行しても重複しない。トークン・cache ratio・セッション数・turn 数は両エージェントで取得し、`duplicate_reads` と `steps_to_first_read` は Claude Code のみ（Codex は構造化された read イベントが無いため `null`）。model・cwd が解決できない、または turn が無いセッションは行にせず、理由つきで `skipped_sessions` に報告する。native log の保持期間は短いため、`--check` を定期的に実行して欠週を回復する。

### コンテナ worker のログ

worker のログは、ログイン用の Docker volume（`claude-code-kit-worker-config`、`claude-code-kit-worker-config-codex`）にある。スクリプトはこれも自動で読み、要約の行の `source` を `container` にする（ホストのログは `host`。`source` のない古い行も `host` とみなす）。欠週は週・`source`・agent ごとに判定するため、ホスト分だけを記録した週にも `--backfill` でコンテナ分を追記できる。

```bash
python3 scripts/aggregate_native_logs.py --no-container-logs         # ホストのログだけを集計
python3 scripts/aggregate_native_logs.py --export-container-logs DIR # 集計せず、ログを DIR/<agent>/ に書き出す（DIR は空か未作成）
```

volume 名は `--claude-volume`・`--codex-volume` で変えられる。volume を読めなくてもホスト側の集計は続き、agent ごとの状態が `container_logs` に出る（`--no-container-logs` では `null`）。

| 状態 | 意味 |
|---|---|
| `ok` | 読み取れた |
| `docker_unavailable` | Docker がない、または応答しない |
| `volume_missing` | volume がない（その agent の worker を使っていない） |
| `image_missing` | ローカルに worker イメージがない。`container-worker.sh build` で作成する |
| `no_transcripts` | volume にログがない |
| `read_failed` | 読み取りまたは展開に失敗した |

## コンテナ worker の失敗の集計

```bash
python3 scripts/analyze_worker_friction.py
```

`/work` や `/review-merge` を動かした親 agent のログがあるホストで実行する。読み取り専用で、結果は JSON で標準出力に出る。プロンプト・コマンド・出力の本文は含めない。ログの場所は `--claude-dir`・`--codex-dir`・`--agy-dir` で変えられる（既定は `~/.claude/projects`、`~/.codex/sessions`、`~/.gemini/antigravity-cli/brain`）。

| 項目（agent ごと） | 意味 |
|---|---|
| `sessions` | 読んだログの数。0 ならログが見つかっていない |
| `worker_runs` | 実行された `container-worker.sh start`・`resume`・`review` の数 |
| `worker_failures` | `ok` 以外で終わった実行の数（`unknown` を除く） |
| `worker_status` | 結果の内訳。`environment_error` は worker の起動前の終了（終了コード2）、`unknown` はログに結果がないもの |
| `environment_errors` | 起動前の終了の理由。`image`（イメージがない、build の失敗）、`docker_unavailable`、`other` |
| `no_container_runs` | ユーザーが `--no-container` を付けて実行した回数（`total`）と、そのうち同じセッションで worker が失敗した後の回数（`after_worker_failure`） |
| `unparsed_commands`・`bad_lines`・`unreadable_files` | 解析できなかったコマンド・行・ファイルの数 |

`failures` には、失敗した実行ごとの agent・セッション・時刻・リポジトリ・結果・理由を出す。

読むときの注意:

- 失敗の後に別のセッションで `--no-container` を実行した場合は、`total` にだけ入る。
- 複製したセッションのログは、元のセッションと重複して数えることがある。
- Antigravity CLI はコマンド結果の記録形式を公開していないため、結果は内容だけで実行と対応付ける。

## Playbook と原則の効果の集計

```bash
python3 scripts/analyze_playbook_principles.py                     # 全期間
python3 scripts/analyze_playbook_principles.py --since 2026-12-27  # この日以降の merge とログだけ
python3 scripts/analyze_playbook_principles.py --repo org/toolkit --repo org/app --since 2026-12-27
python3 scripts/analyze_playbook_principles.py --window-hours 24   # 後続 PR とみなす時間を変える（既定は72）
```

ログイン済みの `gh` が必要である。GitHub とログを読むだけで、何も書き込まない。結果は JSON で標準出力に出る。見直し案まで必要な場合は、`principle-improvement` スキルを使う。

| 項目 | 意味 |
|---|---|
| `prs` | merge 済み PR の数と、記録あり・記録なし・形式不正・未知の名前の内訳 |
| `principles` | 原則ごとの、判断を変えた PR の数と、変えた判断。使われていない原則も0回で出る |
| `playbooks` | Playbook ごとの PR 数、手戻りのあった PR と率、ミス件数、停止件数。PR がなければ率は `null` |
| `mistakes`・`stops` | ログの件数、紐付けできなかった件数、種類ごとの一覧 |
| `by_repo` | `--repo` 指定時のみ。リポジトリ別の PR 数、原則、Playbook、後続 PR の内訳（ログを除く） |
| `mechanize_candidates` | 期間内の未解決ミスが2件以上あるカテゴリと件数、見出しの一覧 |
| `followup_candidates` | 他の PR の merge から `--window-hours` 以内に、同じファイルを変更した後続 PR の一覧（監査候補） |

後続 PR とみなすのは、タイトルが `fix`・`test` の PR（`kind` は `fix`・`test`）と、`docs/`・`README.md` 以外の変更がすべて `principles/`・`playbooks/` 配下の PR（`kind` は `rule`）である。`origins` に元の PR、経過時間、共通のファイルを示す。`docs/` と `README.md` だけが重なる PR は、ほとんどの PR が変更するため弱い候補とし、`docs_only_origins` に分ける。`--since` は後続 PR に適用し、元の PR はそれより前でもよい。変更ファイルは PR ごとに GitHub へ問い合わせるため、期間が長いほど時間がかかる。

`--repo` を指定すると指定先だけを集計する。大文字小文字だけが違う指定は最初の表記にまとめ、PR は `owner/name#N` で示す。ログはローカルのものを一度だけ読み、複数リポジトリの集計では全件を `unlinked` に数える。

手戻りは、PR の作成より後に commit が追加されたことを指す。ログは `issue_pr` で PR に紐付ける。

読むときの注意:

- 記録の形式は `components/templates/pr.md` で定める。この節を持たない PR は「記録なし」に数える。
- PR 本文は Phase 3 より前に作るため、レビュー指摘や CI 失敗の修正だけで使った原則は含まれない。
- `followup_candidates` は候補であり、元の PR の欠陥を示すとは限らない。ファイルが重ならない連鎖は検出できない。
- 数字は相関であり、Playbook や原則の良し悪しを証明しない。手戻りやミスは、作業の難しさにも左右される。
- いずれかのリポジトリで期間絞り込み前の PR 数が `--limit`（既定は1000）に達すると、不完全な数字を出さずに失敗する。値を上げて再実行する。
