# skills/

Codex CLI 向けの skill wrapper を置くディレクトリ。

## 仕組み

`install.sh` が各 `skills/<name>/` ディレクトリを、対象リポジトリの `.claude/skills/<name>/` と `.codex/skills/<name>/` に symlink する。
各 skill ディレクトリには `SKILL.md` が1ファイルあり、Codex CLI が `/skill-name` で呼び出したときに読み込まれる。

`SKILL.md` は対応する `components/commands/*.md` を **Source of Truth** として Read するよう指示するだけの薄い wrapper。
コマンドのロジックは全て `components/commands/` 側に集約されており、skill 側にビジネスロジックは書かない。

workflow の開始権限は command/skill のファイル形式とは別に扱う。user-controlled workflow の wrapper はユーザーの明示的な開始意図を必要とし、internal workflow / stage と supporting capability は active workflow の定義に従って利用される。wrapper が workflow を自発的に開始・再解釈することはない。

## ディレクトリ構造

```
skills/
├── work/
│   ├── SKILL.md    ← components/commands/work.md を Read して実行するよう指示
│   └── work        ← サブディレクトリ（Codex skill の構成要素）
├── task/
│   └── SKILL.md
├── patch/
│   └── SKILL.md
└── ... (commands/ と 1:1 で対応)
```

## skill 一覧

| skill ディレクトリ | 対応コマンド | 役割 |
|---|---|---|
| `work/` | `components/commands/work.md` | 単一・複数 issue の統一実装入口と session owner |
| `work-multi/` | `components/commands/work-multi.md` | 隔離 worktree 内で `/work` を実行する入口 |
| `task-manager/` | `components/commands/task-manager.md` | `/work` が委譲する internal multi-issue orchestrator |
| `mtg/` | `components/commands/mtg.md` | agenda issue の人間主導の対話と意思決定 |
| `task/` | `components/commands/task.md` | 通常・delegated worker 共通の issue-specific 実装フロー |
| `patch/` | `components/commands/patch.md` | docs 変更不要の軽微修正 |
| `docs-sync/` | `components/commands/docs-sync.md` | docs 最小更新 |
| `init-docs/` | `components/commands/init-docs.md` | docs 再構築 |
| `review-merge/` | `components/commands/review-merge.md` | 既存 PR のレビュー・merge |
| `close-issue/` | `components/commands/close-issue.md` | issue と、完了条件を確認した親 chain の close |
| `new-issue/` | `components/commands/new-issue.md` | issue 生成 |
| `triage-issues/` | `components/commands/triage-issues.md` | issue トリアージ |
| `git-commit/` | `components/commands/git-commit.md` | コミット作成 |
| `git-pr/` | `components/commands/git-pr.md` | push と PR 作成 |
| `concept-maker/` | `components/commands/concept-maker.md` | ユーザー承認済み L0 candidate の処理 |
| `skill-improvement/` | — | 実行ログから改善案を出し、適用後の効果を記録 |
| `coding-general/` | `components/commands/coding-general.md` | 言語非依存コーディング原則 |
| `coding-py/` | `components/commands/coding-py.md` | Python コーディングルール |
| `coding-js/` | `components/commands/coding-js.md` | JavaScript コーディングルール |
| `coding-ts/` | `components/commands/coding-ts.md` | TypeScript コーディングルール |
| `coding-sh/` | `components/commands/coding-sh.md` | Shell script コーディングルール（ShellCheck） |
| `coding-react/` | `components/commands/coding-react.md` | React コーディングルールとアンチパターン |
| `coding-nextjs/` | `components/commands/coding-nextjs.md` | Next.js コーディングルールとアンチパターン |

## 使い方

```bash
# インストール（symlink 作成）
./install.sh

# Codex CLI での呼び出し例
/work
/task
```

`skill-improvement work` のように対象スキル名を指定する。初回は保持されているログを調べ、次回は対象スキルの前回の分析位置から再開する。改善案の提示後はユーザーの判断を待つ。承認された範囲と基準値を保存してから、同じ会話で `work` を開始する。改善不要の場合は記録と分析位置を更新せずに終了する。改善を適用した時点を確認できたら、適用後のログを基準値と比較する。

新しいコマンドを追加した場合は、対応する `skills/<name>/SKILL.md` も作成すること。`install.sh` は `skills/*/` を検出して自動的に symlink する。
