# `scripts/lib/analyze_common.py` specification

## 目的・役割

`scripts/aggregate_native_logs.py` が使う、リポジトリルート解決と JSON 出力の共通処理。

根拠: `scripts/lib/analyze_common.py:1-17`

## 動作の概要

- `repo_root()`: このファイルの位置からリポジトリルートを解決する（`scripts/lib/` の2階層上）
- `emit_json(data)`: JSON を `indent=2`・`ensure_ascii=False` で標準出力へ書き出す

根拠: `scripts/lib/analyze_common.py:10-17`

## 重要な設計判断とその理由

access log 分析（`analyze_access.py`）の廃止に伴い、月解決・ログ列挙・CLI 引数定義・百分位計算など `aggregate_native_logs.py` が使わない関数は削除した（issue #489）。残した2関数は `aggregate_native_logs.py` が import している。

## 統合ポイント

- 呼び出し元: `scripts/aggregate_native_logs.py`

## 注意事項・既知の制限

- 型アノテーションは `components/commands/coding-py.md` の規約に従い全関数に付与している
