# Consistency Checks

最終実行: 2026-11-30

## docs → 実体

### Command / skill paths

- `components/commands/` には README を除いて26個の command specification が存在する。
- `components/skills/` には26個の `SKILL.md` が存在し、command basename と1:1で対応する。
- `docs/.ai/repo.profile.json` の `active_commands` と `skills` は、この26件を漏れなく列挙する。

根拠: `components/commands/` 実体一覧、`components/skills/` 実体一覧、`docs/.ai/repo.profile.json:active_commands`、`docs/.ai/repo.profile.json:skills`

### Hooks

`install.sh` が symlink 対象とする top-level hook script は9本で、Repo Profile の `hooks` と一致する。`components/hooks/lib/` の3 helper は top-level 配置対象ではない。

根拠: `install.sh:13-28,189-215`, `components/hooks/` 実体一覧、`docs/.ai/repo.profile.json:hooks`

### Runtime / build / test commands

Repo Profile の commands はすべて実体に対応する。

| 分類 | Repo Profile の command | 実体 |
|---|---|---|
| install | `./install.sh` | executable installer |
| statusline | `./components_global/scripts/setup_statusline_for_claude.sh` | executable Claude installer |
| statusline | `./components_global/scripts/setup_statusline_for_codex.sh` | executable Codex installer |
| site | `cd site && npm ci` | CI install step |
| site | `cd site && npm run docs:dev` | `site/package.json:scripts.docs:dev` |
| site | `cd site && npm run docs:build` | package script and CI build step |
| site | `cd site && npm run docs:preview` | `site/package.json:scripts.docs:preview` |
| analyze | `python3 scripts/analyze_access.py --all` | access log aggregator |
| analyze | `python3 scripts/analyze_auto_approve.py --all` | auto-approve log aggregator |
| analyze | `python3 scripts/analyze_token_usage.py --all` | token-usage log aggregator |
| analyze | `python3 scripts/analyze_work_runs.py logs/work-runs` | logical work-run aggregator |
| shell lint | `shellcheck -x $(find ...)` | all shell scripts with CI exclusions |
| shell test | `bash tests/hooks/test-approval-hooks.sh` | hook safety contract |
| shell test | `bash tests/hooks/test-session-paths.sh` | session path resolution contract |
| shell test | `bash tests/commands/test-mtg.sh` | agenda / mtg contract |
| shell test | `bash tests/commands/test-coding-guidelines.sh` | coding guideline composition, routing, portability contract |
| shell test | `bash tests/commands/test-workflow-contracts.sh` | workflow responsibility boundary contract |
| shell test | `bash tests/commands/test-work-multi.sh` | isolated worktree contract |
| shell test | `bash tests/commands/test-task-manager.sh` | batch orchestration and delegated delivery contract |
| shell test | `bash tests/commands/test-close-issue.sh` | close-issue decision table and caller contract |
| shell test | `bash tests/commands/test-new-issue.sh` | new-issue blocked_by declaration, approval, creation, and failure-reporting contract |
| shell test | `bash tests/commands/test-hazard-workflows.sh` | hazard workflow routing contract |
| shell test | `bash tests/install/test-install.sh` | installer contract |
| shell test | `bash tests/install/test-setup-statusline-for-codex.sh` | Codex status line config contract |
| shell test | `bash tests/scripts/test-link-worktree-untracked.sh` | worktree lazy linker contract |
| shell test | `bash tests/scripts/test-rename-thread.sh` | transcript title update contract |
| shell test | `bash tests/scripts/test-worktree-status.sh` | worktree status filtering contract |
| shell test | `bash tests/scripts/test-work-run-events.sh` | work-run writer contract |
| Python test | `uv run --locked pytest tests/scripts/` | analysis-script contract |

根拠: `docs/.ai/repo.profile.json:commands`, `site/package.json:4-8`, `.github/workflows/deploy.yml:31-37`, `components/commands/analyze-access.md:27-35`, `components/commands/analyze-auto-approve.md:28-36`, `components/commands/analyze-token-usage.md:27-35`, `tests/` 実体一覧

## repo.profile.json ↔ docs

- `doc_roots` の4 directory は実在し、L0、L1、L2、L3 の生成済み構造と一致する。
- `primary_docs.investigation` と `primary_docs.structure` は実在する。
- `commands` の全31項目は `operation_model.md`、`test.md`、`cicd.md` のいずれかで説明される。
- `active_commands` 26件、`skills` 26件、`hooks` 9件は実体一覧と一致する。

根拠: `docs/.ai/repo.profile.json`, `docs/L2_development/operation_model.md`, `docs/L2_development/test.md`, `docs/L2_development/cicd.md`

## CI 定義との整合性

CI 定義は `.github/workflows/` に3件存在する。shell tests 17本のうち CI job が直接実行するのは `tests/hooks/test-approval-hooks.sh` のみで、他16本と pytest（`tests/scripts/`）は CI job に含まれない。全 shell tests は ShellCheck の対象である。

根拠: `.github/workflows/deploy.yml:1-53`, `.github/workflows/shellcheck.yml:1-18`, `.github/workflows/test.yml:1-18`, `README.md:80-98`, `docs/L2_development/cicd.md`, `docs/L2_development/test.md`

## README / AGENTS / CLAUDE

- README は template が要求する Features、Installation、Usage、Design Principles を持つ。
- README の Features は26 command のうち内部委譲用を含む全 command を列挙する。
- repository root に license file は存在しないため、根拠のない license 名は README に記載しない。
- `AGENTS.md` は `CLAUDE.md`（project-local）への symlink であり、このリポジトリで作業する両 agent は project-local な AI 運用情報を参照する。
- 配布用指示は `components/CLAUDE.md` に保持し、`install.sh` が対象 repository の `CLAUDE.md` または `AGENTS.md` に管理ブロックとして追加・更新する。既存内容と symlink は保持する。マーカーなしは追記、整合した1組は内部のみ書換、不整合（END 欠落・複数ブロック等）は警告してファイルを変更しない。終了時に `Agent instructions: ...`（stdout）または `ACTION REQUIRED: ...`（stderr、不整合・`components/CLAUDE.md` 不在）で結果を1行報告し、終了コードは変えない（`install.sh:127-215`）。
- local tooling のバージョンは環境と観測時点に依存する。

根拠: `components/templates/readme.md:5-21`, `README.md`, `readlink AGENTS.md` の結果 `CLAUDE.md`, `CLAUDE.md:95-106`, `docs/.ai/repo.profile.json`（`deploy.claude_md`, `deploy.codex_agents_md`）, issue #365

## 未確認事項

- coverage collection / threshold は定義されていない。確認先: `tests/`、`.github/workflows/`。
- `tests/hooks/test-approval-hooks.sh` は CI（`test.yml`）で実行されるが、他16本の shell tests と pytest は引き続き CI で実行されない。確認先: `.github/workflows/test.yml`。
- Python 開発用依存関係は `pyproject.toml` と `uv.lock` に記録され、`uv sync --locked` で再現する。

## 検出した不整合

過去に記録された task の `/rename` に関する workflow contract test の不整合は、現在の `components/commands/task.md` と `tests/commands/test-workflow-contracts.sh` で解消されている。同テストは今回の確認で成功した。

## Done Criteria

配布先、profile に列挙された paths、docs の具体的な source paths、CI 定義と README の必須見出しを再確認した。ルート以外のディレクトリ README は置かず、一覧と利用手順は `docs/` に集約する。根拠: `docs/.ai/repo.profile.json`, `install.sh`, `install_global.sh`, `.github/workflows/`, `docs/L2_development/scripts/guides/python_scripts.md`。
