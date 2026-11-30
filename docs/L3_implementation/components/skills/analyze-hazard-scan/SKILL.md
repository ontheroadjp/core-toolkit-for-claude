# `components/skills/analyze-hazard-scan/SKILL.md`

Thin Codex wrapper for `components/commands/analyze-hazard-scan.md`. It preserves the command specification as the sole workflow source and forbids hook edits and unapproved GitHub issue or label changes.

根拠: `components/skills/analyze-hazard-scan/SKILL.md`

このスキルと委譲先が参照する toolkit の `commands/<name>.md` は、実行 agent に応じて `.claude/commands/<name>.md` または `.codex/commands/<name>.md` から読む。対象リポジトリ自身の `commands/` とは区別する。根拠: `components/skills/analyze-hazard-scan/SKILL.md:8`。
