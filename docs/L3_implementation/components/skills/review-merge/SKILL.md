# `components/skills/review-merge/SKILL.md`

## 目的・役割

`/review-merge` を skill として利用可能にする薄い wrapper。単発（single-shot）の read-only PR レビュー・判定検証・CI/merge 前検証・squash merge・ローカル `main` 同期・`close-issue` 呼び出しのワークフロー定義は `components/commands/review-merge.md` を唯一の source of truth とする（issue #573）。

根拠: `components/skills/review-merge/SKILL.md:1-29`

## 動作概要

`commands/review-merge.md` を完全に読み、再解釈せずに単発のレビュー（Antigravity CLI `agy` プライマリ + 新規コンテキストのサブエージェントフォールバック）または merge として実行する。全モード（standalone を含む）でソースコード編集・commit・push・リトライループを行わず、`changes_requested` や `ci_failed` 時は報告または構造化結果返却で未 merge のまま終了する。

## 重要な設計判断

- command と skill に別々の workflow を持たせず仕様差分を防ぐ。
- `commands/task.md` Phase 3 への参照を廃止し、`commands/review-merge.md` 単独を正本とする。
- 実行環境固有のツール名は使わない。

## 統合ポイント

- source of truth: `components/commands/review-merge.md`
- 配布: `install.sh` が `components/skills/*/` を `~/.codex/skills/` へ symlink する

## 注意事項・既知の制限

`/work` 経由では起動されない。approve かつ `commands/review-merge.md` の全 merge 条件を満たす場合以外は merge しない。

## 変更履歴（git log より自動生成）

- 912cd0a feat(#575): use agy CLI as primary PR reviewer with sub-agent fallback
- 4181dfb feat(#573): move review-and-merge source of truth to review-merge.md (#576)
- 179997d feat(#449): add standalone /review-merge command and skill (#450)
