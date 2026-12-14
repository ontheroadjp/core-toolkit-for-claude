# skill-improvement

`skill-improvement <skill-name>` は Claude Code と Codex の実行ログから、既存スキルの改善案を根拠付きで提示し、適用後の効果を比較する。既存のスキル配布経路で両エージェントに提供する。対象スキルへの変更は別途 `work` で行う。

## 分析範囲と帰属

初回は保持されている対象実行を調べ、次回は記録済みの分析終了時点から再開する。未完了の実行は後の分析で再確認できるよう識別子を保持する。分析中のセッションを除外し、実行との対応を確認できるイベントを集計する。

重複検索や読み取り、目的の文書への到達、トークン使用量を観測する。Codex のシェル経由の読み取りはパス・範囲を確認できる場合に集計する。ログの欠落や帰属が不明なイベントは欠測として扱う。

## 改善の記録

既定では Git の管理外にある `logs/skill-improvement/records.jsonl` に分析の進捗、提案、適用、評価を追記する。改善 ID が基準値と実装コミットを結ぶ。効果測定は適用を確認できた時点から始め、比較条件やサンプル数、完了状況も記録する。分析の進捗と適用時点を個別に管理することで、提案から適用までの実行が改善後の値に混ざることを防ぐ。

根拠: `components/skills/skill-improvement/SKILL.md`, `install.sh` の `install_claude` と `install_codex`

## 変更履歴（git log より自動生成）

- cb65d4a feat(#552): add skill improvement workflow
