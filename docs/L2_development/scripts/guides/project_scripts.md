# Project-local スクリプトの利用ガイド

`components/scripts/` は対象リポジトリごとにインストールする shell スクリプトと、toolkit から直接実行する `require-pr-for-main.sh` を保持する。`install.sh` は `require-pr-for-main.sh` 以外を `.claude/scripts/` と `.codex/scripts/` の両方にリンクする。根拠: `install.sh`, `components/scripts/`。

| スクリプト | 用途 |
|---|---|
| `link-worktree-untracked.sh` | `/work-multi` の worktree に必要な untracked・ignored path の symlink や per-worktree venv を準備する |
| `worktree-status.sh` | 現在セッションが記録したリンク・venv を除外して status を取得する |
| `container-worker.sh` | `/work`（既定のコンテナ実行）の worker を、対象リポジトリに範囲を限定したコンテナ内で起動・再開する。`/review-merge` のレビュアーも `review` で読み取り専用に動かす |
| `rename-thread.sh` | Claude Code の会話スレッド名を更新する |
| `check-delivery-snapshot.sh` | verifier が固定した配送先スナップショット（GitHub 対象 repository・base・push 先・push 関連設定・サブモジュールの有無）と現在値を比較し、不一致なら停止させる（`--emit` で現在値を出力、`--scope` で現在の承認範囲に対する記録の有無だけを確認） |
| `merge-pr.sh` | CI を待ち、head SHA を固定して squash merge（`--merge-commit` 指定時は merge commit）し、ローカル `main` を同期して、merge 済みの作業ブランチを削除する |
| `clean-workspace.sh` | stage 済みの変更があれば読み取り専用コンテナ AI で論理単位に分割・コミットし、ローカル `main` の未 push コミットを一時リモートブランチ `clean-workspace`・PR・`ci-gate`・merge commit 経由で `origin/main` へ届ける（`git clean` のようにファイルを削除しない） |
| `list-backlog.sh` | open issue を `runnable`・`waiting`・`held`・`excluded` に分類し、JSON で出力する（読み取り専用。`/triage-issues` と `/work-multi-auto` が使う） |
| `require-pr-for-main.sh` | 既定ブランチへの変更を PR だけに限定し、CI の `ci-gate` を必須にする GitHub の ruleset を作る（`install.sh` のリンク対象外） |
| `verify-session-approved.sh` | 承認範囲ブロック（`approved-scope.txt`）を検証して `session-approved` を生成・照合し、検証マーカーと配送先スナップショットを固定する（`release` で Phase 1 ガード終了、`amend` で再承認後の再構築） |

worktree の準備や書き込み境界は `components/commands/work-multi.md` を、実装仕様の概要は `docs/L3_implementation/specification_summary.md` を参照する。

## 利用例

対象リポジトリで Codex CLI のインストール後に status を確認する例:

```bash
bash .codex/scripts/worktree-status.sh
```

worktree の準備・リンク操作は上記の `/work-multi` の仕様に従う。

open issue の分類を確認する例（`--exclude <番号>` は対象外にする issue で、繰り返し指定できる。失敗時は終了コード 2）:

```bash
bash .claude/scripts/list-backlog.sh --exclude 12
```

`/task` Step 2 の承認後に承認範囲を検証する例（結果は `OK` / `NG: ...` / `STOP: ...` の 1 行。終了コード 0 / 1 / 3、環境不備は 2）:

```bash
bash .claude/scripts/verify-session-approved.sh
```

承認範囲ブロックは `bash .claude/hooks/lib/session-paths.sh approved-scope` が返す session tmp 配下の `approved-scope.txt` に置く。hook はこのスクリプトが書く検証マーカー（`session-approved.verified`）が有効な間だけ `session-approved` を参照する。

Claude Code と Codex CLI 以外（`agy` など）からスクリプトを直接実行する場合は、同じセッションで同じ値の `CLAUDE_CODE_KIT_SESSION_ID` を毎回付ける。`/work` はこれを自動で行う。値がない場合、`session-paths.sh` は `no stable session id` で失敗する。

`merge-pr.sh` は、command が toolkit の `origin/main` から取り出して実行する（手順: `components/commands/review-merge.md` の「共通の merge 手順」）。

## ローカル `main` の変更を PR 経由で届ける（`clean-workspace.sh`）

`main` への直接 push を禁止する ruleset が有効なリポジトリで、ユーザーの手動変更や `install.sh` による `AGENTS.md` 更新などを `git push` の代わりに1コマンドで届けるスクリプトである（`git clean` のように作業ツリーや未追跡ファイルを削除・破棄しない）。

```bash
# stage 済みの変更を論理単位でコミットし、ローカル main の未 push コミットを PR 経由で届ける
bash .claude/scripts/clean-workspace.sh

# コミット計画に使う AI を切り替える（既定: claude）
bash .claude/scripts/clean-workspace.sh --agent codex
bash .claude/scripts/clean-workspace.sh --agent agy
```

Codex CLI 環境では `.codex/scripts/clean-workspace.sh` を使う。

- **stage 済みの変更がある場合**: `git write-tree` で固定したスナップショットと diff を `container-worker.sh review --agent <agent>`（読み取り専用コンテナ、`CLAUDE_CODE_KIT_WORKER_LOG=/dev/null`）へ渡し、論理単位のファイル分割と英語 Conventional Commits メッセージを生成して一時 index（`GIT_INDEX_FILE`）経由で順にコミットする（本体の index は変更しないため `SIGKILL` や途中失敗でも未コミットの stage 状態が残る。確認質問なし、pre-commit フックは通常どおり実行し、フックがコミット内容や本体の index を書き換えた場合はそのコミットを巻き戻して停止する）。個人情報・秘密情報等の `warnings` や計画の検証エラーがあれば何もコミットせず停止する。Docker や対象 agent のコンテナログインが必須である。
- **stage 済みの変更がない場合**: AI コンテナを起動せず（Docker 不要）、ローカル `main` 上の既存未 push コミットだけを配信する。
- **PR 配送と merge**: `HEAD` を `main` に保ったまま `<head>:refs/heads/clean-workspace` へ push し（ローカル一時ブランチは作らない、タグ・サブモジュール・強制 push なし）、コミットメッセージから PR タイトル・本文を作成して `merge-pr.sh --merge-commit` で `ci-gate` 検証・merge commit マージ・ローカル `main` の fast-forward・リモート一時ブランチ削除まで完了する。
- **中断・失敗時の再開**: `ci_failed`（exit 3）・`pending`（exit 5）・`unconfirmed`（exit 6）・`local_main=unsynced`（未コミット変更と `origin/main` 更新の重複）のいずれでも、PR URL を表示し未コミット変更を保護する。CI 失敗後に `main` へ修正コミットを足して再実行すると同じオープン PR を再利用してマージする。

根拠: `components/scripts/clean-workspace.sh`, `components/scripts/merge-pr.sh`, `install.sh:24-29`

## `main` を PR 必須にする

`require-pr-for-main.sh` は、GitHub の認証があるホストで、リポジトリの管理者が実行する。`gh` と `jq` が必要である。`install.sh` は対象リポジトリへリンクしないため、toolkit のリポジトリルートで実行し、対象は引数で指定する。

```bash
# 設定予定の内容を表示する（変更しない）
bash components/scripts/require-pr-for-main.sh OWNER/REPO [OWNER/REPO...]

# 適用し、GitHub から読み戻して確認する
bash components/scripts/require-pr-for-main.sh --apply OWNER/REPO
```

ruleset は既定ブランチへの直接 push を拒否する。承認者数は0件で、例外（bypass）はなく、所有者にも適用される。

`ci-gate` を必須にするのは、最後に merge された PR で `ci-gate` が成功している場合だけである。それ以外では PR 必須だけを設定し、`ci=not required: <理由>` を表示する。このとき CI は merge の条件になっていない。

| `status` | 意味 |
|---|---|
| `planned` | 表示だけで、適用していない |
| `configured` | PR と `ci-gate` を必須にした |
| `pr_only` | PR だけを必須にした。CI は必須ではない |
| `unchanged` | 同じ内容の ruleset が既にある |
| `differs` | 同名の ruleset の内容が異なる。変更していない |
| `unsupported` | そのリポジトリでは ruleset を利用できない |
| `failed` | エラー。終了コードは1になる |

他の方法で作られた ruleset は変更せず、名前だけを `other_rulesets` に表示する。

### 新しいリポジトリでの手順

1. PR で動くジョブを1つの workflow にまとめ、次の `ci-gate` を加える。`needs` には、同じ workflow の他の全ジョブを書く。

   ```yaml
     ci-gate:
       if: always() && github.event_name == 'pull_request'
       needs: [test, lint]
       runs-on: ubuntu-latest
       env:
         RESULTS: ${{ join(needs.*.result, ' ') }}
       steps:
         - run: '[[ "$RESULTS" =~ ^(success|skipped)( (success|skipped))*$ && "$RESULTS" == *success* ]]'
   ```

2. この workflow の `pull_request` には `paths`・`branches` の絞り込みを付けない。起動しない PR では `ci-gate` が待機のままになり、merge できない。
3. この変更を PR で merge してから、スクリプトを `--apply` で実行する。merge 前に適用する場合は `--gate-pr <PR 番号>` でその PR を指定する。この場合、`ci-gate` を持たない他の PR は、取り込みを終えるまで merge できない。

CI がないリポジトリでは、1〜2 を省いて PR 必須だけを設定できる。後から `ci-gate` を加えた場合は、ruleset を解除して再実行する。

### 解除と作り直し

スクリプトが `remove=` に表示するコマンドを実行する。GitHub の Settings → Rules からも解除できる。

```bash
gh api -X DELETE repos/OWNER/REPO/rulesets/<ID>
```

`ci-gate` の改名・削除や、`ci-gate` を加えた変更の revert は、先に ruleset を解除してから行う。スクリプトは既存の ruleset を変更しないため、内容を変える場合も解除してから再実行する。

根拠: `components/scripts/require-pr-for-main.sh`, `.github/workflows/test.yml`, `install.sh:24-29`

## コンテナ worker の準備と利用

Docker と `jq` が必要である。最初に一度、対象リポジトリで次を実行する。`login` は対話できる端末で行う。

```bash
bash .claude/scripts/container-worker.sh build
bash .claude/scripts/container-worker.sh login
```

- `build` はホストと同じ版の CLI を入れる（ホストになければ最新版。`agy` は後述）。CLI を更新する場合は再実行する。
- イメージがない場合（toolkit の更新で Dockerfile が変わった場合を含む）は、`login`・`start`・`resume`・`review` が自動で build してから続行するため、`build` の再実行は不要である。その回はダウンロードと build の分だけ時間がかかる。古いイメージは自動では削除しない。build に失敗した場合は理由を表示して停止するので、解消してから `build` で再試行する。`Docker is unavailable` と表示された場合は、Docker を使えるようにする。
- ログインと会話履歴は named volume `claude-code-kit-worker-config` に保存され、ホストの `~/.claude` とは独立している。

`build`・`login`・`start`・`resume`・`review` は `--agent claude|codex|agy` を受け取り、省略時は `claude`（`review` だけは `agy`）を使う。Codex CLI のイメージとログインは次で準備する。ChatGPT のサブスクリプションでログインし、API キーは使わない。保存先は別の named volume `claude-code-kit-worker-config-codex` である。

```bash
bash .claude/scripts/container-worker.sh build --agent codex
bash .claude/scripts/container-worker.sh login --agent codex
```

Antigravity CLI（`agy`）のイメージとログインは次で準備する。`login` が表示する URL をブラウザで開き、得られた認証コードを端末に貼り付ける。API キーは使わない。保存先は別の named volume `claude-code-kit-worker-config-agy` である。

```bash
bash .claude/scripts/container-worker.sh build --agent agy
bash .claude/scripts/container-worker.sh login --agent agy
```

公式インストーラーは版を指定できないため、`agy` のイメージにはホストの版にかかわらず build 時点の最新版が入る。ホストの版も Dockerfile も変わっていなければ、再度 `build` しても Docker のキャッシュが使われ、版は変わらない。

自明でない作業では、`/work` を動かす agent 以外の2つがプランを作り、一方が実装し、もう一方が PR をレビューする。両方の `login` を済ませておく。使えない agent がある場合、プランの作成は別の agent で代替して続ける。

直接呼び出した `/review-merge` と、プランを比較しなかった作業のレビューは `agy` が行うため、`agy` のログインも済ませておく。レビュアーのログインがないとレビューは停止し、PR は merge されずに残る。別の agent への切り替えはしない。表示された準備をした後に `/review-merge <PR>` で再開できる（この場合のレビュアーは `agy`）。コンテナを使えない環境では `/review-merge --no-container <PR>` を使う。

Codex CLI のレビュアーは、ファイルを読むためにコンテナ内でコマンドを実行できる。リポジトリには書き込めないが、差分に悪意のある指示が含まれる場合、Codex のログイン情報を読まれる危険が残る。信頼できない PR は `/review-merge`（`agy`）でレビューする。

以降は `/work #N`、または issue 番号なしの `/work` で使う（ホストで実行する場合は `--no-container` を指定する）。Codex CLI の worker を使う場合は `/work --agent codex #N`、Antigravity CLI の worker を使う場合は `/work --agent agy #N` とする。`--agent` と `--no-container` は同時に指定できない。`--agent` を指定すると、その agent が必ずプランを作り、実装も行う。`start` と `resume` は `/task-manager`、`review` は `/review-merge` が実行する。同じリポジトリで並行できるのは、agent の異なる読み取り専用の実行だけである。対象リポジトリは既定で読み取り専用であり、plan 承認後の `resume --approved` だけが書き込める。その場合も、Git のフックと設定、および agent の設定ディレクトリ（`.claude/`・`.codex/`・`.agents/`・`.agent/`・`_agents/`・`_agent/`・`.gemini/`）は変更できない。承認記録を確認できない場合、`--approved` は終了コード 2 で拒否される。コンテナの状態が `LEFT BEHIND` または `UNKNOWN` と報告された場合や、強制終了した場合は、対象リポジトリで次を実行する。`stop` は、このリポジトリの worker を実行中のものも含めてすべて除去する。Docker に確認できない間、`stop` はエラーで終わる。

```bash
bash .claude/scripts/container-worker.sh stop
```

根拠: `components/scripts/container-worker.sh`, `components/container/Dockerfile`
