# /work-multi

`commands/work.md` と全く同じワークフローを、標準の `git worktree add` で作成した専用の linked worktree 内で実行するための、親エージェント非依存の並行セッション利用向けエントリポイントです（Claude Code・Codex CLI・Antigravity CLI `agy` のいずれでも同じ手順で動作します）。並行セッションが同じ working tree を共有すると、一方の `git checkout` がもう一方の作業中ファイルを書き換えてしまう衝突が起こり得ます（issue #296）。worktree で物理的に working tree を分離することでこれを防ぎます。

`commands/work.md` 自体の判定ロジックは変更しません。ここで行うのは、`commands/work.md` の option 規則の先行適用、専用 worktree の作成、`${SESSION_TMP_DIR}/work-dir.txt` への記録、および未追跡アセットのリンク準備だけです。親 issue の検出、未完了の子 issue の依存関係確認、次に実行すべき子 issue の報告と終了は、`commands/work.md` が一元的に担います。

---

## Step 0: 隔離 worktree の作成と `work-dir.txt` の記録

### 0.0 option を確認する

`commands/work.md` を Read し、P-0 の option の規則だけを先に適用する。受け付けない option（廃止した `--no-container` を含む）や不正な `--agent` があれば、worktree も一時ファイルも作らず、理由を報告して終了する。残骸の worktree を作らないためである。

### 0.1 セッション ID・セッション一時ディレクトリ・元リポジトリを記録する

`commands/work.md` の「親のセッション ID（共有契約）」に従い、セッション ID を確定したうえで次を実行する:

```bash
git rev-parse --show-toplevel
```

出力された絶対パスを `ORIGINAL_WORKDIR` として記録する。これは worktree の作成先算出、インストール済み toolkit ディレクトリ（`.claude` / `.codex`）のリンク、Step 0.4 の lazy linker `prepare` 引数、および親が toolkit のスクリプトを実行する場所（0.3）にのみリテラル値として使用する（AGENTS.md の resolve-then-embed 規約に従う）。

あわせてセッション一時ディレクトリを解決し、ディレクトリを作成する:
- Claude Code: `bash .claude/hooks/lib/session-paths.sh session-tmp-dir`
- Codex CLI / `agy`: `bash .codex/hooks/lib/session-paths.sh session-tmp-dir`

出力された絶対パスを `SESSION_TMP_DIR` として保持し、`mkdir -p "<SESSION_TMP_DIR>"` を実行する。

### 0.2 標準 `git worktree add` で兄弟 worktree を作成する

元リポジトリの親ディレクトリ `<parent>`（`dirname "<ORIGINAL_WORKDIR>"`）とリポジトリ名 `<repo>`（`basename "<ORIGINAL_WORKDIR>"`）から、フラットな兄弟ディレクトリ `<parent>/<repo>-worktree-1`, `<parent>/<repo>-worktree-2`, ... のうち、ディレクトリが存在せず、`git worktree list` にも登録されていない最小の連番 `N` を選ぶ。

`git fetch --quiet origin main`（`origin/main` がない場合は `HEAD` を起点とする）を実行したうえで、標準の `git worktree add` で新規 worktree を作成する（既存 worktree への再入場はスコープ外）:

```bash
git worktree add --detach "<parent>/<repo>-worktree-<N>" origin/main
```

`--detach` を付け、worktree 用の一時ブランチは作らない。作業ブランチは plan 承認後に `/task` が作るため不要であり、作ると削除されずに残るためである（issue #688）。

以降の Git 操作・現状調査・ファイル操作はすべて作成した worktree を対象とする（シェル呼び出しごとに CWD がリセットされる親エージェントでは `git -C "<worktree>"` や worktree の絶対パスを使用する）。共有 checkout（`ORIGINAL_WORKDIR`）側でブランチ切り替えや編集を行ってはならない。

### 0.3 `${SESSION_TMP_DIR}/work-dir.txt` に worktree パスを記録する

`commands/work.md` の「親のファイルの読み書き（共有契約）」に従い、専用のファイル書き込みツールで `${SESSION_TMP_DIR}/work-dir.txt` に作成した worktree の絶対パス（1 行のみ）を書き込む。

これにより、親側の全 toolkit スクリプト（`verify-session-approved.sh`・`check-delivery-snapshot.sh`・`merge-pr.sh`・`worktree-status.sh`・`link-worktree-untracked.sh`・`container-worker.sh`・`pending-log.sh`）が一貫してこの worktree を対象として動作する。

これらのスクリプトは、通常は `ORIGINAL_WORKDIR` で実行する。`work-dir.txt` が指す worktree の中で実行しても、`hooks/lib/session-paths.sh` が `ORIGINAL_WORKDIR` 側のセッション状態を解決するため、結果は同じである（issue #759）。次の場合は、実行した worktree 自身の状態を使うため、`ORIGINAL_WORKDIR` 側の承認記録は見つからない。

- `work-dir.txt` がない、別の worktree を指す、または不正（symlink、複数行、相対パス、存在しないディレクトリ）
- `ORIGINAL_WORKDIR` 自体が linked worktree である、または元のリポジトリが bare である
- コンテナ worker の中（`SESSION_ID` が `container-worker`）

0.4 の `check-toolkit` が報告した衝突への対応と `git worktree remove` は、必ず `ORIGINAL_WORKDIR` で行う。前者では worktree 側に toolkit のスクリプトがなく、後者では実行場所そのものが消えるためである。

### 0.4 lazy linker の初期化とインストール済み toolkit ディレクトリのリンク

`git worktree add` は tracked ファイルのみをチェックアウトする。

1. **lazy linker の初期化**: まず元 worktree の絶対パスを current session に記録する（`node_modules` のような大きな ignored directory は開始時点では一括リンクしない）:

Claude Code では次を実行する:

```bash
bash .claude/scripts/link-worktree-untracked.sh prepare "<0.1 で得た ORIGINAL_WORKDIR の絶対パス>"
```

Codex CLI / `agy` では次を実行する:

```bash
bash .codex/scripts/link-worktree-untracked.sh prepare "<0.1 で得た ORIGINAL_WORKDIR の絶対パス>"
```

2. **インストール済み toolkit ディレクトリ（`.claude` / `.codex`）のリンク**: 続いて `link-toolkit` を実行し、`ORIGINAL_WORKDIR` に存在する `.claude` / `.codex` を worktree へシンボリックリンクして `${SESSION_TMP_DIR}/worktree-untracked-symlinks.txt` に記録する（`worktree-status.sh` が自己作成リンクを自動除外し、`/work` Phase 3 の `unlink` で `git worktree remove` 前に安全に外せるようにするため。worktree 側に既存の tracked ディレクトリがある場合は上書きせずスキップする）:

Claude Code では次を実行する:

```bash
bash .claude/scripts/link-worktree-untracked.sh link-toolkit
```

Codex CLI / `agy` では次を実行する:

```bash
bash .codex/scripts/link-worktree-untracked.sh link-toolkit
```

3. **toolkit の検査**: `link-toolkit` は、worktree に実体の `.claude` / `.codex` があるとリンクせずに成功する（例: リポジトリが `.claude/CLAUDE.md` を追跡している場合）。そのため、使う可能性のある agent の資産が揃ったかを続けて検査する。衝突時は worktree 側に toolkit のスクリプトがないため、必ず `ORIGINAL_WORKDIR` で実行する。Claude Code では次を実行する:

```bash
bash .claude/scripts/link-worktree-untracked.sh check-toolkit <agent>...
```

Codex CLI / `agy` では `.codex/scripts/` を使う。`<agent>` は、`/work` に引き継ぐ option から決める。

| option | `<agent>` |
|---|---|
| `--agent <X>` | `<X>` だけ |
| なし | `claude codex agy` |

`--agent <X>` で `<X>` だけを検査するのは、明示指定時に `second-opinion` を省略し、プラン作成・実装・PR レビューをすべて `<X>` で行う（他の agent を起動しない）ためである。

0 以外で終了した場合は、Step 1 へ進まず、worker を起動しない。表示された不足資産・原因・対処をユーザーへ報告して終了する。既存のファイルやディレクトリを、削除・移動・上書きして回避しない。worktree は残し、そのパスと、`ORIGINAL_WORKDIR` で `link-worktree-untracked.sh unlink`、`git worktree remove "<worktree>"` の順に実行すれば片付くことも報告する。

`install.sh` が toolkit の `scripts/link-worktree-untracked.sh` をこれらの agent 別パスへ symlink として配布するため、対象 consumer repo にこのスクリプトが tracked file として存在する必要はない。詳細: `components/scripts/link-worktree-untracked.sh`

作業中に untracked/ignored path が必要になった場合に限り、agent は次を実行する（例: `site/node_modules`）:

```bash
bash .claude/scripts/link-worktree-untracked.sh link "site/node_modules"
```

Codex CLI / `agy` では `.codex/scripts/` を使う。linker は `${SESSION_TMP_DIR}/work-dir.txt` の worktree を対象とし、source 側でその path が untracked/ignored であること、相対 path が `.git`・`.claude`・親 directory traversal を含まないこと、worktree 側に衝突する実体がないことを検証する。作成した path だけを `${SESSION_TMP_DIR}/worktree-untracked-symlinks.txt` に一度だけ記録する。`commands/work.md` G-1・`commands/task.md` Phase 2 の `worktree-status.sh` は、この manifest と完全一致する path またはその親 directory だけを自動除外する。manifest が空なら status は通常どおりであり、単体 `/work` の挙動も変わらない。

**venv/.venv の例外**: Python の仮想環境（`venv`・`.venv`）はセッション中に `pip install` 等で書き込まれるため、`node_modules` と同様に symlink 経由で共有すると書き込み衝突を招く。この2つの path 名に限り `link` ではなく `venv <relative-path>` サブコマンドを使い、`uv` で worktree 内に独立した実体の仮想環境を構築する（symlink は作らない）:

```bash
bash .claude/scripts/link-worktree-untracked.sh venv ".venv"
```

Codex CLI / `agy` では `.codex/scripts/` を使う。`venv` サブコマンドは、指定 path の basename が `venv`・`.venv` のいずれでもない場合、path が既に存在する場合、または対象 path が worktree の `.gitignore` で ignore されていない場合に失敗する（誤って `git add` の対象になることを防ぐため）。構築には `uv` があれば `uv venv` を、なければ標準ライブラリの `python3 -m venv`（pip 同梱）にフォールバックする。成功した path は他の lazy link と同じ manifest に記録され、`worktree-status.sh` の除外対象になる。

**書き込み境界（必須）**: lazy link した path は読み取り専用として扱う。単独・並行を問わず、symlink 経由でその path を書き換えるコマンドは実行してはならない。`npm install` など package manager による依存 directory への書き込みもこれに含まれる。書き込みが必要な path は link する前に、worktree 内へ独立して作成する。symlink を含む worktree を削除しても、リンク先の元 working tree に既に書き込まれた変更は元に戻らない。`venv` サブコマンドで構築した venv/.venv はこの制限の対象外であり、symlink ではなく worktree 内の独立した実体であるため、`pip install`・`uv pip install` 等の書き込みを行ってよい。

---

## Step 1: /work への委譲

`/work-multi` で作成した linked worktree はコンテナ worker に対応している。`/work` と同じく必ずコンテナ worker で実行し、`--agent <claude|codex|agy>` はそのまま引き継ぐ。

1. Step 0.0 で Read した `commands/work.md` を使う（読み直さない）。
2. その内容を一字一句そのまま実行する。再解釈・簡略化・他ワークフローとの統合はしない。
3. 指示が自分の想定と矛盾する場合は `commands/work.md` に従う。

## Scope Guard

- `commands/work.md`・`task.md` をこのファイルから編集しない。
- 親 issue の検出・子 issue の依存関係判定を含むロジック（ゲート確認・ルーティング判定・実装フロー）を重複定義しない。

## 完了時の扱い

`/work` の Phase 3 最終 cleanup が、全作業が merge 済みかつクリーンな owned worktree を通常の `git worktree remove`（`--force` なし）で自動削除する。作業ブランチは、それより前の merge 時に `merge-pr.sh` がローカル・リモートとも削除する。未完了・未 merge または dirty な worktree は削除せず残し、その worktree のパスをユーザーへ報告する。
