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
├── logs/                        # access / auto-approval / token usage の月次ログ
├── components/scripts/          # 配布する shell scripts
├── scripts/                     # repository で使用する Python scripts
├── site/                        # VitePress documentation site
├── components/skills/           # Codex skill wrappers
├── tests/                       # hook などの検証 scripts
└── components/templates/        # issue / PR / README templates
```

根拠: `rg --files -uu`, `.github/workflows/deploy.yml:1-53`, `.github/workflows/shellcheck.yml:1-19`, `site/package.json:1-14`, `README.md`（Repository Structure）, issue #365

## ディレクトリ責務

### `components/commands/`

Claude Code / Codex CLI が読む Markdown command 仕様を置く。`work.md` が通常実装入口で、`git-pr.md` のready PR作成で `/work` と `/task` は完結する。review後の単一PR deliveryは `git-pr-merge.md` がapproved head・isolated worktree・current-head validation・squash mergeを管理する。`task-manager.md` は `/work` が検証した2〜3 issueを入力順に完全直列で1件ずつ実装し、per-issueのReady PR承認後に同delivery workflowへ入力順で委譲する。

根拠: `components/commands/work.md:1-187`, `components/commands/git-pr.md:62-65`, `components/commands/git-pr-merge.md:1-149`, `components/commands/task-manager.md:1-177`, `docs/L2_development/module_guides/commands.md`

### `components/skills/`

Codex 用 skill wrapper を置く。各 `SKILL.md` は対応する command markdown を Source of Truth として読むことを指示する。

根拠: `components/skills/init-docs/SKILL.md:1-14`, `components/skills/work/SKILL.md`, `docs/L2_development/module_guides/skills.md`

### `components/hooks/`

Claude Code / Codex hook scripts と共有 helper を置く。現在存在する hook は `auto-approve-readonly.sh`, `cleanup-session.sh`, `guard-destructive-cmd.sh`, `log-access-prompt.sh`, `log-access-stop.sh`, `log-access-tool.sh`, `log-token-usage.sh`, `notify-slack.sh`, `tmux-agent-status.sh` の 9 本である。`components/hooks/lib/approval-safety.sh` は PreToolUse Bash safety checks を共有する helper である。

根拠: `components/hooks/` 実体一覧, `components/hooks/lib/approval-safety.sh`, `install.sh:13-28,149-175`, `docs/L2_development/module_guides/hooks.md`

### `tests/`

shell 検証 scripts と Python の pytest suite を置く。command testsにはagenda/coding/workflow/worktree契約に加え、`test-task-manager.sh`のbatch orchestration契約と`test-git-pr-merge.sh`のreviewed PR delivery契約がある。installer、hook safety、worktree linker、analysis scriptsのtestsも配置する。

根拠: `docs/L2_development/module_guides/tests.md`, `tests/commands/test-task-manager.sh:1-132`, `tests/commands/test-git-pr-merge.sh:1-81`, `tests/hooks/test-approval-hooks.sh`, `tests/install/test-install.sh`, `tests/scripts/`

### `components/templates/`

issue、PR、README scaffold の template 実体を置く。`install.sh` は選択した agent の対象 repository 内 `.claude/templates/` または `.codex/templates/` へ symlink し、commands は実行 agent に応じた local path を参照する。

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

access、auto-approval、token usage の月次ログと、`logs/work-runs/<YYYY-MM>/<work_run_id>.jsonl` のlogical run eventを置く。既存metricsはwork-run JSONLへ複製せず、共通session IDで関連付ける。

根拠: `logs/` 実体一覧、`components/hooks/log-access-stop.sh`、`components/hooks/log-token-usage.sh`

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
