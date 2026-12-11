# `scripts/aggregate_native_logs.py` specification

## 目的・役割

エージェント標準のログ（Claude Code の transcript `~/.claude/projects/*/*.jsonl`、Codex のセッション `~/.codex/sessions/**/rollout-*.jsonl`）を読み取り専用で週次集計し、`logs/native-weekly/summary.jsonl` に追記する。native log は保持期間が短い（Claude Code 約1か月、Codex は当月分程度）ため、長期のトークン・キャッシュ・read 効率のトレンドを小さな要約として残す。廃止済みの token-usage log（`/analyze-token-usage`）の後継で、token 傾向を見る標準手段である。

根拠: `scripts/aggregate_native_logs.py:1-17`

## 動作の概要

1. `discover_sessions()` が両エージェントのファイルを列挙し、`parse_claude_session()` / `parse_codex_session()` で `Session`（`Turn` のリスト）に変換する。ファイルは1行ずつストリーム読みする
2. `collect()` が各 turn を UTC の ISO 週で振り分け、`(週, agent, model, repo)` ごとの `Group` に集計する。週をまたぐセッションは週ごとに分割される
3. `run()` が対象週（既定は直前の完了週、`--week` 指定、`--backfill` では要約に未記録の全完了週）の行だけを `build_row()` で作り、既存キーを除いて追記する
4. 結果（追記行数、既存でスキップした行数、欠週、スキップしたセッション、壊れた行数）を JSON で標準出力に出す

根拠: `scripts/aggregate_native_logs.py:149-262`, `scripts/aggregate_native_logs.py:300-385`

## 主要な判定ロジック

- Claude: 1 assistant メッセージは content block ごとに複数行へ分かれ、同じ `usage` が重複するため `message.id` で1 turn に統合する。`Read` の `file_path` と tool 呼び出し数は tool_use の `id` で重複排除する。`<synthetic>` モデルは無効扱い
- Codex: `token_count` の `last_token_usage` を加算する（`total_token_usage` は累積値なので使わない）。同じ累積 total の再送は1 turn として数える。`input` は `input_tokens - cached_input_tokens`（OpenAI 形式は input に cached を含むため）。model は直近の `turn_context`、cwd は `session_meta`
- `cache_ratio` = `cache_read / (input + cache_read + cache_write) * 100`
- repo は cwd の basename（`.claude/worktrees/` 配下は worktree の親リポジトリ名）
- 無効行の防止: セッション単位で `skip_reason()` を判定し、`parse_error` / `zero_turns` / `no_cwd` / `no_model` のいずれかなら行を作らず `skipped_sessions` に理由つきで報告する。turn 単位でも model が無効なものは集計しない。`unknown` モデル行と 0 turn 行は出力されない
- 冪等性: 追記前に要約の `(week, agent, model, repo)` を読み、既存キーは書き換えない（追記専用。初回確定値を保つ）
- 欠週: native log にデータがある完了週のうち要約に行が無い週が `missing_weeks`（`--check` は書き込まず、あれば終了コード1。`--backfill` で追記）。要約の最初の週以降で native データも要約も無い週は `gaps_without_native_data`（回復不能、情報のみ）
- 未完了の週は集計対象外（`--week` で指定するとエラー）

根拠: `scripts/aggregate_native_logs.py:149-262`, `scripts/aggregate_native_logs.py:265-297`, `scripts/aggregate_native_logs.py:320-375`

## 設計判断とその理由

- 要約は `logs/` 配下（gitignore 済み・machine-local）に JSONL で保存する。`schema` 版を各行に持たせ、native log の形式変更に備える
- `duplicate_reads` は同一セッション・同一週内で同じパスを2回目以降に `Read` した回数、`steps_to_first_read` はセッションごとの最初の `Read` までの tool call 数の中央値。native data から「目標ファイル」を一意に決められないため、定義を最初の Read に限定している。1 turn 内の他 tool call は、read 後に数えるため近似である
- Codex は構造化された read イベントが無く、read が shell コマンド内に埋もれているため、`duplicate_reads` / `steps_to_first_read` は `null`（非対応）にする。推測的な正規表現は使わない
- スケジュール実行は含めない。手動の `--check` / `--backfill` で欠週を検出・回復する（native log の保持期間内に限る）

## 統合ポイント

- 入力: `--claude-dir`（既定 `~/.claude/projects`）、`--codex-dir`（既定 `~/.codex/sessions`）
- 出力: `--summary`（既定 `logs/native-weekly/summary.jsonl`）
- 共通処理: `scripts/lib/analyze_common.py`（`repo_root()`、`emit_json()`）
- テスト: `tests/scripts/test_aggregate_native_logs.py`

## 注意事項・既知の制限

- Codex の保持が短いため、過去週の Codex データは存在する範囲だけ集計できる
- 同じ週を再実行して native log が増えていても、既存キーは更新されない

## 変更履歴（git log より自動生成）

- fb361aa feat(#487): add weekly aggregation of native agent logs
