# /init-docs specification

## 目的・役割

`components/commands/init-docs.md` は repository の実体を再観測し、L0-L3 docs、repo profile、README、AI guidance を再構築する重い初期化 workflow である。指示がない場合は standalone mode、明示された場合は documentation-only mode で動作する。

根拠: `components/commands/init-docs.md:1-35`

## 動作の概要

standalone mode では専用 branch 上で repository/tooling を観測し、docs と README の整合性を検証する。ユーザー承認後に commit・push し、`main` 宛ての Ready PR を作成する。GitHub の必須チェックとブランチ保護に従って squash merge し、ローカル main を fast-forward する。documentation-only mode では現在ブランチを維持して Phase 1〜6 の再観測・再構築だけを実行し、呼び出し元へ返る。

根拠: `components/commands/init-docs.md:13-20`, `components/commands/init-docs.md:28-44`, `components/commands/init-docs.md:352-437`

## 主要な判定ロジック

Phase 2 では生成スクリプトや `.gitattributes` などで生成先を確認できる場合、repo profile の任意項目 `generated_paths` にリポジトリルート相対の glob を記録する。手書きファイルが混在する場合は、根拠が示す生成物だけに glob の範囲を絞る。

根拠: `components/commands/init-docs.md:126-132`

実行モードは明示された指示だけで決まる。モード指定がなければ standalone mode とし、documentation-only mode が明示された場合だけ専用ブランチ作成と Phase 7 をスキップする。documentation-only mode は main ブランチ上では実行しない。

根拠: `components/commands/init-docs.md:13-20`, `components/commands/init-docs.md:43-60`, `components/commands/init-docs.md:365-370`

README scaffold の基準は `${TEMPLATES_DIR}/readme.md` である。`TEMPLATES_DIR` は Claude Code では `~/.claude/templates`、Codex CLI では `~/.codex/templates` とする。

根拠: `components/commands/init-docs.md:3-5`, `components/commands/init-docs.md:275-292`

対象 repository が `docs/` への集約と root README のみを明示している場合は、その方針に従い、既存の方針違反を報告する。方針のない repository には強制しない。 根拠: `components/commands/init-docs.md:152`。

## 重要な設計判断

template 実体を repository に保持し、agent 固有 installed path の symlink から参照することで、同じ scaffold を Claude/Codex の双方で利用する。

- **L0（`docs/L0_concept/concept.md`・`policy.md`）は存在しない場合のみ新規作成し、既に存在する場合は再実行時も一切変更しない**（issue #273）。以前は「`/init-docs` 再実行時、または設計方針の根本的変更があった場合」に L0 も再生成する設計だったが、L0 はプロジェクトの最も核となる意思決定の記録であり 100% ユーザーが管理すべきという方針に基づき変更した。既存 L0 への追記が必要な場合は `/concept-maker` がユーザー承認を経て行う唯一の経路であり、`/init-docs` はこれを代替しない。Phase 4（整合性検証）の docs → 実体検証も、L0 が生成・更新対象でない場合はこれを対象に含めない。

根拠: `components/commands/init-docs.md:23`, `components/commands/init-docs.md:153-168`, `components/commands/init-docs.md:214`, issue #273

standalone mode の Phase 7-3 では、変更ファイルを個別に `git add` し、`/git-commit` を `fixed_message` 付きで呼び出す。既存ブランチの HEAD から連続する `wip:` commit は `/git-commit` の WIP 正規化で squash される。作業ブランチの確認は Phase 7-2 で行う。

根拠: `components/commands/init-docs.md:369-403`, issue #300

Phase 7 の承認は、PR 全体の差分、公開する既存 commit とその差分、およびローカル main への取り込みまでを対象とする。GitHub の操作先は `origin` と同じ repository に固定する。Ready PR の作成後は GitHub の必須チェックを確認し、作業ブランチから push した SHA を `--match-head-commit` に指定して merge 対象を固定する。GitHub 上の merge とローカル main の取り込みをそれぞれ検証し、部分完了時は停止箇所を報告する。

根拠: `components/commands/init-docs.md:352-367`, `components/commands/init-docs.md:405-437`, issue #475

## 統合ポイント

- standalone invocation、または documentation-only mode を明示するドキュメントワークフローからの委譲
- README template: `${TEMPLATES_DIR}/readme.md`
- output: `docs/.ai/repo.profile.json`, L1-L3 docs（常時）、L0 docs（存在しない場合のみ）、README, CLAUDE.md/AGENTS.md
- L0 昇格の実行経路: `components/commands/concept-maker.md`（`/init-docs` はこの役割を代替しない）
- standalone mode の commit 実行: `components/commands/git-commit.md`（`fixed_message` 呼び出し。issue #300）

## 注意事項・既知の制限

- 通常の局所 docs 更新には使用しない
- standalone mode の公開前にユーザー確認が必須。documentation-only mode は Phase 7 全体をスキップする
- 既存 L0 の内容を更新・修正したい場合でも、このコマンドでは行えない。`/concept-maker` を使うこと

## 変更履歴（git log より自動生成）

- a3d70dc fix(#475): bind init-docs approval to the full outgoing diff
- 4194d79 feat(#475): complete standalone init-docs through merge and local sync
- 6085a27 refactor(#422): separate project and global installation (#423)
- 4e52078 feat: install agent assets per project (#417)
- 5815389 refactor(#300): delegate init-docs commit to the shared commit workflow
- 65a9329 feat(#302): resume task after docs-sync hard stop
- e6845d7 feat(#273): introduce L0 promotion queue and /concept-maker; make L0 write-once by /init-docs
- 27f1861 feat(#76): install templates for claude and codex
- 019a6b6 docs(#140): start init-docs work on branch
- b6b91f1 feat(#138): update init-docs local tooling guidance
