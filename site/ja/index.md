---
layout: home

hero:
  name: "Core Toolkit"
  text: "Claude Code と Codex CLI"
  tagline: GitHub issue の確認から実装・ドキュメント同期・PR レビューまでを進める開発ツールキット。
  image:
    src: /hero.png
    alt: Core Toolkit for Claude
  actions:
    - theme: brand
      text: はじめる
      link: /ja/guide/
    - theme: alt
      text: GitHub で見る
      link: https://github.com/ontheroadjp/core-toolkit-for-claude

features:
  - icon: <i class="fa-solid fa-code-branch"></i>
    title: Skill
    details: /work による実装、issue 整理、共通のコーディング手順。
    link: /ja/guide/#skill
  - icon: <i class="fa-solid fa-shield-halved"></i>
    title: Hook
    details: 承認、セッションの後片付け、Slack や tmux への状態通知。
    link: /ja/guide/configuration#hook
  - icon: <i class="fa-solid fa-terminal"></i>
    title: Scripts
    details: 作業ツリーの状態確認、承認範囲の検証、エージェントのログ集計。
    link: /ja/developer/#scripts
  - icon: <i class="fa-solid fa-file-lines"></i>
    title: Template
    details: issue、PR、README、ワークフローログのひな形。
    link: /ja/developer/#template
---

## /work の流れ {#work}

```text
/work #123
/work #123 #456
```

1. 変更前に指定されたすべての issue を検証します。条件を満たす単一の `agenda` issue は `/mtg` に渡し、方針を議論します。
2. プロジェクト情報を一度だけ読み込みます。実装 issue の指定がある場合、または `docs/` の変更が必要な場合は `/task`、issue 指定も docs 変更も不要な軽微修正は `/patch` に進みます。
3. プランの承認後に実装します。`/patch` は PR を作り、CI 成功後に squash merge します。変更が大きい場合や保護対象に触れる場合は AI レビューを通します。`/task` は docs 同期後に Ready PR を作り、親エージェントが新規サブエージェントで最大3回レビューします。承認されると squash merge し、ローカルの `main` に取り込みます。
4. 2〜3件を指定した場合は `/task-manager` が入力順に処理し、前の issue のマージ後に次を開始します。最後の作業環境の片付けは `/work` が行います。
