# Global スクリプトの利用ガイド

`components_global/scripts/` はユーザー環境全体へ導入する status line の資産を保持する。Git repository の内外を問わず `install_global.sh` を実行し、Claude Code・Codex CLI・Agy から対象を選択する。根拠: `install_global.sh`, `components_global/scripts/`。

| スクリプト | 用途 |
|---|---|
| `setup_statusline_for_claude.sh` | Claude Code の status line と設定を導入する |
| `setup_statusline_for_codex.sh` | Codex CLI の status line 設定を更新する |
| `setup_statusline_for_agy.sh` | Agy の status line 表示を提供する |
| `statusline.sh` | Claude Code の status line を表示する |

```bash
./install_global.sh
```

project-local の workflow 資産は別の `install.sh` で導入する。実装仕様は `docs/L3_implementation/components_global/scripts/` を参照する。
