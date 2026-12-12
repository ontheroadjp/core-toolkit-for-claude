# install.sh

## 目的・役割

対象 Git repository の root で Claude Code と Codex CLI の両方の toolkit 資産を project-local に導入する。agent の選択メニューはなく、引数も対話入力も不要で `install_claude`・`install_codex` を続けて実行する。global components は別の `install_global.sh` が担当する。根拠: `install.sh:5-10`, `install.sh:220-251`, `install_global.sh:22-30`。

## 動作と統合

- `components/commands/`・`hooks/`・指定された workflow scripts（`link-worktree-untracked.sh`・`rename-thread.sh`・`verify-session-approved.sh`・`check-delivery-snapshot.sh`・`worktree-status.sh`）・`skills/`・`templates/` を `.claude/` と `.codex/` の両方に symlink する。旧パスを指す symlink も再実行時に更新される。根拠: `install.sh:13-29`, `install.sh:220-251`。
- agent ごとの install 先（`commands`・`hooks`・`hooks/lib`・`scripts`・`skills`・`templates` の直下のみ）で、リンク切れかつリンク先が toolkit root 配下の symlink を、リンク作成の前に削除して `Removed broken symlink:` と表示する。toolkit 外を指す symlink、有効な symlink、通常ファイルは削除しない。toolkit を別の場所へ移動した場合の旧パスのリンク切れは対象外。廃止済み README の旧 symlink もこの規則で削除される。根拠: `install.sh:31-52`, `install.sh:182-205`。
- `components/CLAUDE.md` を `CLAUDE.md` の管理ブロックにだけ書き、既存内容と symlink を保持する。`AGENTS.md` は `ensure_agents_symlink` が扱い、存在しなければ `CLAUDE.md` が存在する場合に限り `CLAUDE.md` への symlink を作成して `Agent instructions: created AGENTS.md as a symlink to CLAUDE.md.` と報告する。すでに `CLAUDE.md` への symlink ならそのまま維持する。別の場所への symlink と通常ファイルは変更せず、stderr に `ACTION REQUIRED:` を出す（`AGENTS.md` に管理ブロックは書かない）。BEGIN/END マーカーは CR・行末空白を許容して検出し、状態で分岐する。根拠: `install.sh:141-218`。
  - マーカーなし（未 install）: ファイル末尾に追記する（ファイルが無ければ新規作成）。
  - ちょうど1組の BEGIN→END（install 済み）: ブロック内だけを書き換える。内容が変わらなければファイルを書き換えない。
  - それ以外（END 欠落、END が BEGIN より前、ブロック複数、入れ子）は不整合として stderr に警告し、そのファイルを一切変更せず処理を続行する。手動修正後に再実行する。
  - 制限事項: マーカーを持たない旧版・手動コピーの同内容ブロックは「未 install」と扱われるため、ブロックが重複して残り得る。手動で削除する。
  - 結果報告: 状態変数を持たず、`ensure_agent_instructions` の各 return 経路でその場で1行報告する（created / appended / updated / unchanged は stdout の `Agent instructions: ...`、不整合と `components/CLAUDE.md` 不在は stderr の `ACTION REQUIRED: ...`。不整合は従来の詳細警告も維持）。両 agent の install 後に最後の処理として `ensure_agent_instructions CLAUDE.md`、`ensure_agents_symlink` の順に呼ぶため、報告が `Installation complete.` の直前に出る。終了コードは不整合・skip でも 0 のまま。根拠: `install.sh:141-218`, `install.sh:246-251`。
- `jq` がある場合に project-local hook を登録し、生成物を `.gitignore` に追加する。既存の一致する hook と ignore entry は重複させない。根拠: `install.sh:54-143`。再実行しても `.claude/settings.local.json`・`.codex/hooks.json`・`.gitignore` は変化しない（回帰テストで確認）。
- hook 登録は command の完全一致で既存を判定する（`add_hook`）。同じ event に同じ command が登録済みなら重複追加せず、その group の `matcher` だけを今回の値へ更新する。更新するのは hooks が1件だけの group に限り、他の hook と同居する group の `matcher` は変えない。内容が変わらなければ設定ファイルを書き換えない。toolkit が登録した command の `matcher` を利用者が手で変えていた場合は、再実行で上書きされる。`remove_hook` は earlier install が書いた旧登録を event と command の完全一致で削除し、空になった group も取り除く。根拠: `install.sh:63-85`。
- Claude Code の `Notification` hook（`notify-slack.sh` と `tmux-agent-status.sh auto`）は `matcher: ^(?!idle_prompt$).*` で登録する。Claude Code の matcher は英数字・`_`・`-`・空白・`,`・`|` 以外を含むと JavaScript 正規表現（非アンカー）として評価されるため、`idle_prompt` だけを除外し、他の notification_type は従来どおり拾う。`idle_prompt` は Stop の約60秒後に発火して Slack の2通目と tmux の ✅→🔴 上書きを起こしていたため、スクリプト側ではなく登録で除外する。`Stop` の tmux hook は `tmux-agent-status.sh auto`。旧登録（`... 🔴` の Notification、`... ✅` の Stop）は再実行時に削除する。Codex 側（`.codex/hooks.json`）は従来どおり `matcher: ''` と明示アイコンのまま変更しない。根拠: `install.sh:103-126`, `tests/install/test-local-install.sh`。
- hook 登録の後に `prune_stale_hooks` が、toolkit 形式（Claude: `bash "$CLAUDE_PROJECT_DIR/.claude/hooks/<name>.sh"`、Codex: `bash .codex/hooks/<name>.sh`）で参照先スクリプトが `$PROJECT_ROOT` 配下に存在しない登録を削除し、`Removed stale hook registration: <command>` を表示する。実体のあるスクリプトの登録と、他形式のユーザー独自 hook は残し、空になった matcher グループは取り除く。判定は「実体の有無」のみで toolkit 配布物かどうかは見ない（実体のない登録は必ず失敗するため）。再実行では何も削除せず冪等。根拠: `install.sh:87-101`, `install.sh:125`, `install.sh:142`, `tests/install/test-local-install.sh`。
- home directory の設定・旧 global hook は変更しない。status line は `install_global.sh` を別途実行する。根拠: `install.sh:1-251`, `tests/install/test-global-install.sh`。

## 検証

`bash tests/install/test-install.sh` と `bash tests/install/test-global-install.sh` は旧リンクの更新、両 agent、既存指示の維持、および global/project 設定の独立性を検証する。

## 変更履歴（git log より自動生成）

- 720313d fix(#537): skip idle_prompt in Notification hooks and align tmux icons with Slack
- 0cee701 feat(#535): install both agents and symlink AGENTS.md to CLAUDE.md (#536)
- 0f71da3 docs(#517): narrow deviation rule and Step 2 plan scope to Phase 1 (#523)
- 9c41f93 feat(#516): add session-approved verifier with verification marker and hook check (#522)
- 9ccb8df fix(#512): prune stale hook registrations on install (#513)
- 9b5bac0 feat(#508): remove broken toolkit symlinks on install (#509)
- 526573e feat(#489): remove the access log hooks and analyzer (#502)
- 324d1c8 feat(#488): remove the token-usage log, hook, and analyzer (#501)
- 6ff841c feat(#484): remove the work-run observability feature (#496)
- 42bb4eb feat(#461): report agent instructions result at end of install (#462)
