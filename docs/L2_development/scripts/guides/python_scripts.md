# scripts/

## 直前の実装を比較する

配布済みの利用者 repo で `quality-benchmark v0.1.0` のようにローカルの比較版を指定する。既存環境は配布元の install.sh で implementation-history.py とスキルのリンクを更新する。通常の /work 系では原文保存は既定で無効。保存を許可する場合は実装開始前に対象依頼と補足を明示する。記録は `${XDG_STATE_HOME:-$HOME/.local/state}/claude-code-kit/implementation-history/` に置く。ダイジェストだけを許可した場合は、復元の許可を別途得て --restore-stdin で元の入力 JSON を照合する。照合できない案件は比較できない。

配布元で `python3 -B -m scripts.quality_benchmark --help` を確認する。スキルの prepare 手順で対象 repo、外部保存先、信頼済み Docker イメージ ID、比較版、独立した Python assert 検査を固定する。保存先にはコードと原文が含まれるため共有しない。preflight は通信なしで CLI 互換性を確認する。除外ファイル、機微情報、解答混入、指示の選択を人が確認し、判断できない場合は停止する。

run は ChatGPT ファイル認証の Codex CLI 0.180.0 を最大8回起動する。check と report は保存結果だけで再実行できる。evaluate は別承認で最大1回。各承認値はスキルの手順に従い明示承認後だけ使う。内部リクエスト数や利用枠は保証しない。結果は report.md と summary.json を参照する。Docker 境界を検証するには信頼済みイメージの ID を BENCH_TEST_IMAGE に設定して関連 pytest を実行する。

このディレクトリには、このリポジトリで使用する Python スクリプトを置く。ログと PR 履歴を分析するスクリプトがある。対象リポジトリに配布する shell スクリプトは `components/scripts/`、ユーザー環境全体に導入する status line の資産は `components_global/scripts/` に置く。

## ファイル一覧

| ファイル | 用途 |
|---|---|
| `aggregate_native_logs.py` | ホストとコンテナ worker の Claude Code / Codex の native log を ISO 週で集計し `logs/native-weekly/summary.jsonl` に追記する |
| `analyze_playbook_principles.py` | PR 本文の記録と AI のログから、Playbook と原則の効果を集計し、短期間に続いた修正 PR を監査候補として示す |
| `analyze_worker_friction.py` | コンテナ worker の実行ログから結果と所要時間を、親 agent の native log から `--no-container` の依頼を集計する |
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

## コンテナ worker の実行の集計

```bash
python3 scripts/analyze_worker_friction.py                     # 全期間
python3 scripts/analyze_worker_friction.py --since 2026-12-27  # この日（UTC）以降の実行と依頼だけ
```

`/work` や `/review-merge` を動かしたホストで実行する。読み取り専用で、結果は JSON で標準出力に出る。プロンプト・コマンド・出力の本文は含めない。

worker の結果は、`container-worker.sh` が `start`・`resume`・`review` の終了ごとに追記する実行ログから読む。場所は `${XDG_STATE_HOME:-~/.local/state}/claude-code-kit/container-worker/runs.jsonl` で、`--worker-log` または環境変数 `CLAUDE_CODE_KIT_WORKER_LOG` で変えられる。親 agent のログの場所は `--claude-dir`・`--codex-dir`・`--agy-dir` で変えられる（既定は `~/.claude/projects`、`~/.codex/sessions`、`~/.gemini/antigravity-cli/brain`）。

| 項目 | 意味 |
|---|---|
| `worker_log` | 実行ログの状態（`ok`・`missing`・`unreadable`）、最初の記録の時刻、壊れた行の数、形式の合わない記録の数 |
| `worker_runs` | 全体（`total`）と、worker agent・リポジトリ・サブコマンドごとの集計 |
| `failures` | `ok` 以外で終わった実行ごとの時刻・リポジトリ・agent・結果・理由・所要秒数 |
| `no_container` | 親 agent ごとの、`--no-container` の依頼の数（`total`）と、そのうち同じセッションで worker が失敗した後の数（`after_worker_failure`）。数えるのは、単独の `/review-merge` と、この option の廃止前に記録された `/work` 系の依頼である |

`worker_runs` の各集計は、実行数（`runs`）、`ok` 以外の数（`failures`）、結果の内訳（`status`）、理由の内訳（`error_reasons`）、所要秒数の中央値と最大値（`duration_sec`。起動前の終了を除き、自動 build の時間を含む）を持つ。agent やリポジトリが決まる前に終わった実行は `(unresolved)` に入る。

| 理由 | 意味 |
|---|---|
| `image` | worker イメージの build に失敗した |
| `docker_unavailable` | Docker がない、または応答しない |
| `approval` | `--approved` の承認記録を確認できない |
| `conflict` | 同時に動かせない worker のコンテナがある |
| `other` | そのほかの起動前の終了（引数の誤りなど） |
| `container_start` | Docker がコンテナを起動できなかった |
| `agent_error` | agent がエラーを報告した |
| `no_result` | agent が回答もエラーも返さずに終わった |

読むときの注意:

- 実行ログの導入前の実行と、強制終了（SIGKILL）された実行は含まれない。`worker_log.status` が `missing` なら、失敗が0件なのではなく、測定できていない。
- 別の場所にある同名のリポジトリは、合算される。
- 失敗の後に別のセッションで `--no-container` を実行した場合は、`total` にだけ入る。Antigravity CLI はセッションを照合できないため、`after_worker_failure` は常に `null` である。
- 複製したセッションのログは、`no_container` で元のセッションと重複して数えることがある。`sessions` が0なら、ログが見つかっていない。
- 時刻のない依頼は、`--since` の指定時には `total` ではなく `undated` に入る。

## Playbook と原則の効果の集計

```bash
python3 scripts/analyze_playbook_principles.py                     # 全期間
python3 scripts/analyze_playbook_principles.py --since 2026-12-27  # この日以降の merge とログだけ
python3 scripts/analyze_playbook_principles.py --repo org/toolkit --repo org/app --since 2026-12-27
python3 scripts/analyze_playbook_principles.py --window-hours 24   # 後続 PR とみなす時間を変える（既定は72）
```

ログイン済みの `gh` が必要である。GitHub とログを読むだけで、何も書き込まない。結果は JSON で標準出力に出る。見直し案まで必要な場合は、`principle-improvement` スキルを使う。

`--repo` がなければローカルの `logs/` を読む。`--repo` を指定すると、各リポジトリのデフォルトブランチにある `logs/` を読み、同じリポジトリの PR にだけ紐付ける。まだ merge していないログは含まれない。`--logs-dir` は `--repo` と併用できない。

| 項目 | 意味 |
|---|---|
| `prs` | merge 済み PR の数と、記録あり・記録なし・形式不正・未知の名前の内訳 |
| `principles` | 原則ごとの、判断を変えた PR の数と、変えた判断。使われていない原則も0回で出る |
| `playbooks` | Playbook ごとの PR 数、手戻りのあった PR と率、ミス件数、停止件数と、PR ごとの選んだ理由（`uses`）。PR がなければ率は `null` |
| `mistakes`・`stops` | ログの件数、紐付けできなかった件数、種類ごとの一覧。ログファイルがなければ、Playbook ごとの件数も含めて `null`（0件ではなく未計測） |
| `missing_logs` | `--repo` 指定時のみ。ログファイルがなく、全体の件数に含まれないリポジトリ |
| `by_repo` | `--repo` 指定時のみ。上の項目（`missing_logs` を除く）と下の2項目の、リポジトリ別の内訳 |
| `mechanize_candidates` | 期間内の未解決ミスが2件以上あるカテゴリと件数、見出しの一覧。全体では、リポジトリをまたいで数える |
| `followup_candidates` | 他の PR の merge から `--window-hours` 以内に、同じファイルを変更した後続 PR の一覧（監査候補） |

後続 PR とみなすのは、タイトルが `fix`・`test` の PR（`kind` は `fix`・`test`）と、`docs/`・`README.md` 以外の変更がすべて `principles/`・`playbooks/` 配下の PR（`kind` は `rule`）である。`origins` に元の PR、経過時間、共通のファイルを示す。`docs/` と `README.md` だけが重なる PR は、ほとんどの PR が変更するため弱い候補とし、`docs_only_origins` に分ける。`--since` は後続 PR に適用し、元の PR はそれより前でもよい。変更ファイルは PR ごとに GitHub へ問い合わせるため、期間が長いほど時間がかかる。

`--repo` を指定すると指定先だけを集計する。大文字小文字だけが違う指定は最初の表記にまとめ、PR は `owner/name#N` で示す。

手戻りは、PR の作成より後に commit が追加されたことを指す。ログは `issue_pr` で PR に紐付ける。

読むときの注意:

- 記録の形式は `components/templates/pr.md` で定める。この節を持たない PR は「記録なし」に数える。
- 複数の Playbook を使った PR は、それぞれに1件ずつ数える。Playbook 別の件数を足しても PR 数にはならない。
- Playbook を1つだけ書く旧形式の PR も集計する。理由の記録がないため、`uses` の `reason` は `null` になる。
- PR 本文は Phase 3 より前に作るため、レビュー指摘や CI 失敗の修正だけで使った原則は含まれない。
- `followup_candidates` は候補であり、元の PR の欠陥を示すとは限らない。ファイルが重ならない連鎖は検出できない。
- 数字は相関であり、Playbook や原則の良し悪しを証明しない。手戻りやミスは、作業の難しさにも左右される。
- いずれかのリポジトリで期間絞り込み前の PR 数が `--limit`（既定は1000）に達すると、不完全な数字を出さずに失敗する。値を上げて再実行する。
