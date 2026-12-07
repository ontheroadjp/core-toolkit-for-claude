# `tests/scripts/test_analyze_work_runs.py`

## 目的・役割

analyzerのstatus inference、session correlation、duration/parallel metrics、invalid JSON handlingを検証するpytest suite。

## 動作の概要

synthetic JSONLからsuccess、gate-stopped、partial-failure、interrupted、parse-error incompleteを構成し、issue/session listsと各metricsを検証する。delivery_secondsは旧契約（`delivering`）、現行契約（`awaiting_pr_approval`）、起点なし（0.0）の3ケースを確認する。

根拠: `tests/scripts/test_analyze_work_runs.py:1-100`

## 統合ポイント

- target: `scripts/analyze_work_runs.py`
- runner: pytest

## 注意事項

実際のrepository logsやagent transcriptsを使わない。

## 変更履歴（git log より自動生成）

- 5f3aacf feat(#401): add structured work run observability
