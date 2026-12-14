# Repository Structure

## 観測した構造

```text
core-toolkit-for-claude/
├── AGENTS.md                    # CLAUDE.md（project-local）への symlink（Codex CLI 向け入口）
├── CLAUDE.md                    # このリポジトリ自身の project-local な AI 運用指示（配布物ではない）
├── components/CLAUDE.md         # 対象 repository の agent 指示へ追記する配布用ファイル
├── README.md                    # 人間向け概要、インストール、利用手順
├── install.sh                   # agent 選択、repository-local symlink・hook 登録
├── install_global.sh            # global components の独立 installer
├── components_global/           # global に導入する status line 資産
├── .github/workflows/deploy.yml     # VitePress site を GitHub Pages へ deploy
├── .github/workflows/shellcheck.yml # 全 *.sh に ShellCheck を実行
├── components/commands/         # Claude/Codex が読む Markdown command 仕様
├── docs/                        # /init-docs が管理する L0-L3 設計 docs
├── components/hooks/            # Claude Code / Codex hook scripts
├── logs/                        # auto-approve の blocked 判定ログ、native log の週次集計
├── components/scripts/          # 配布する shell scripts
├── scripts/                     # repository で使用する Python scripts
├── site/                        # VitePress documentation site
├── components/skills/           # Claude Code / Codex skills
├── tests/                       # hook などの検証 scripts
├── diagnostics/                 # gitignore 済みの machine-local な一時調査ディレクトリ（tmux-agent-status の README と opt-in debug.log）
└── components/templates/        # issue / PR / README / AI log templates
```

根拠: `rg --files -uu`, `.gitignore`, `.github/workflows/deploy.yml:1-53`, `.github/workflows/shellcheck.yml:1-19`, `site/package.json:1-14`, `README.md`（Repository Structure）, issue #365

## ディレクトリ責務

### `components/commands/`

Claude Code / Codex CLI が読む Markdown command 仕様を置く。`work.md` が通常実装入口で、`git-pr.md` はready PR作成までを担い、その後のレビュー・merge・ローカル main 取り込みは親エージェントが `task.md` Phase 3（新規サブエージェントレビュー最大3回 → squash merge）で行う。`task-manager.md` は `/work` が検証した2〜3 issueを入力順に完全直列で1件ずつ実装し、Ready PR handoff 後は親として同 Phase 3 を入力順に実行する。

根拠: `components/commands/work.md:1-187`, `components/commands/git-pr.md:62-65`, `components/commands/task-manager.md:1-177`, `docs/L2_development/module_guides/commands.md`

### `components/skills/`

Claude Code と Codex のスキルを置く。コマンド用の wrapper は対応する command markdown を正本として読み、直接呼び出し型のスキルは自身の `SKILL.md` に手順を持つ。

根拠: `components/skills/init-docs/SKILL.md:1-14`, `components/skills/work/SKILL.md`, `docs/L2_development/module_guides/skills.md`

### `components/hooks/`

Claude Code / Codex hook scripts と共有 helper を置く。現在存在する hook は `auto-approve-readonly.sh`, `cleanup-session.sh`, `guard-destructive-cmd.sh`, `notify-slack.sh`, `tmux-agent-status.sh` の 5 本である。`components/hooks/lib/approval-safety.sh` は PreToolUse Bash safety checks を、`components/hooks/lib/workflow-status.sh` は Stop の workflow 状態判定（`cleanup-session.sh` と `tmux-agent-status.sh` が使う）を共有する helper である。

根拠: `components/hooks/` 実体一覧, `components/hooks/lib/approval-safety.sh`, `components/hooks/lib/workflow-status.sh`, `install.sh:13-28,149-175`, `docs/L2_development/module_guides/hooks.md`

### `tests/`

shell 検証 scripts と Python の pytest suite を置く。command testsにはagenda/coding/workflow/worktree契約に加え、`test-task-manager.sh`のbatch orchestration契約がある。installer、hook safety、worktree linker、analysis scriptsのtestsも配置する。

根拠: `docs/L2_development/module_guides/tests.md`, `tests/commands/test-task-manager.sh:1-132`, `tests/hooks/test-approval-hooks.sh`, `tests/install/test-install.sh`, `tests/scripts/`

### `components/templates/`

issue、PR、README scaffold、AI ログ（ミス・停止）の template 実体を置く。`install.sh` は対象 repository 内 `.claude/templates/` と `.codex/templates/` の両方へ symlink し、commands は実行 agent に応じた local path を参照する。

根拠: `components/templates/issue.md:1-25`, `components/templates/pr.md:1-32`, `components/commands/task.md:11-18`, `components/commands/new-issue.md:11-18`, `install.sh:13-28,149-175`, `docs/L2_development/module_guides/templates.md`

### `docs/`

`/init-docs` が生成・更新する L0-L3 設計 docs と `docs/.ai/repo.profile.json` を置く。`primary_docs` は調査入口として `docs/L3_implementation/specification_summary.md` と `docs/L1_project/repository_structure.md` を指す。`docs/L0_concept/`（concept.md, policy.md）は `/init-docs` が存在しない場合のみ新規作成し、以後は `/concept-maker` によるユーザー承認付き追記でのみ更新される。`docs/.ai/l0_candidates.md` は `/docs-sync` が積む L0 昇格候補のキューで、候補がある場合のみ存在する（`/concept-maker` が消化するたびに減り、空になると削除される）。

根拠: `components/commands/init-docs.md:75-219`, `docs/.ai/repo.profile.json`, `components/commands/docs-sync.md`, `components/commands/concept-maker.md`

### `site/`

VitePress の公開サイトを置く。`site/package.json` に npm scripts と依存関係、`site/.vitepress/config.mts` に `locales` 設定（en / ja / zh）と navigation/sidebar/site metadata が定義される。コンテンツは `site/`（英語）・`site/ja/`（日本語）・`site/zh/`（中国語簡体字）に配置される。GitHub Actions は `site/` で `npm ci` と `npm run docs:build` を実行する。

根拠: `site/package.json:1-14`, `site/.vitepress/config.mts:1-183`, `.github/workflows/deploy.yml:24-42`

### `scripts/` と status line setup

`scripts/` はこのリポジトリで使用する Python スクリプトの配置先であり、用途をログ分析に限定しない。現在の一覧・実行方法は `docs/L2_development/scripts/guides/python_scripts.md` を参照する。

`components_global/scripts/setup_statusline_for_claude.sh` は `components_global/scripts/statusline.sh` を `~/.claude/statusline.sh` に symlink し、`~/.claude/settings.json` に `statusLine` を追加する。`components_global/scripts/setup_statusline_for_codex.sh` は `~/.codex/config.toml` の `[tui].status_line` を4項目へ冪等更新する。`components_global/scripts/setup_statusline_for_agy.sh` は Agy が利用する rate-limit renderer で、installer は `~/.local/bin/agy-rate-status` へ symlink する。これら status line 以外の assets は対象 repository に local install される。

根拠: `components_global/scripts/setup_statusline_for_claude.sh:6-57`, `components_global/scripts/setup_statusline_for_codex.sh:6-93`, `install_global.sh:6-30`, `components_global/scripts/statusline.sh:10-83`

### `logs/`

gitignore 済みの machine-local ディレクトリ。現行の出力は `logs/auto-approve/YYYY-MM.log`（blocked 判定のみ）と `logs/native-weekly/summary.jsonl`（native log の週次集計）の2つ。

ログ system 退役後に残る既存ファイルの扱い（issue #490）:

- 退役した機能の出力（`logs/access/`、`logs/token-usage/`、`logs/work-runs/`、`logs/reports/`）は履歴データとしてそのまま保持する。新規追記はされず、AI は削除・移動しない。不要なら利用者が手動で削除する。
- `logs/auto-approve/` の過去月ファイルは旧形式（approved・user_prompt を含む）を含み得る。同様に保持する。

根拠: `logs/` 実体一覧、`scripts/aggregate_native_logs.py`

## デプロイ構成

| 対象 | source | target | 方法 | 根拠 |
|---|---|---|---|---|
| Claude assets | components/commands/hooks/scripts/skills/templates | `<project>/.claude/` | `install.sh` が symlink と local settings 登録 | `install.sh` |
| Codex assets | components/commands/hooks/scripts/skills/templates | `<project>/.codex/` | `install.sh` が symlink と local hooks 登録 | `install.sh` |
| Claude statusline | `components_global/scripts/statusline.sh` | `~/.claude/statusline.sh` | `components_global/scripts/setup_statusline_for_claude.sh` が symlink | `components_global/scripts/setup_statusline_for_claude.sh:6-28` |
| Codex statusline | `components_global/scripts/setup_statusline_for_codex.sh` | `~/.codex/config.toml` | global installer が専用 script を実行 | `components_global/scripts/setup_statusline_for_codex.sh:1-93` |
| Agy statusline | `components_global/scripts/setup_statusline_for_agy.sh` | `~/.local/bin/agy-rate-status` | global installer が symlink | `install_global.sh:6-20` |
| site | `site/.vitepress/dist` | GitHub Pages | GitHub Actions | `.github/workflows/deploy.yml:39-52` |

## 補足

`site/.vitepress/dist/` は `.gitignore` 対象の build output であり、source of truth ではない。根拠: `.gitignore:12-15`, `.github/workflows/deploy.yml:39-42`
