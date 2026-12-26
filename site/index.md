---
layout: home

hero:
  name: "Core Toolkit"
  text: "Claude Code & Codex CLI"
  tagline: Work from a GitHub issue through implementation, documentation sync, and review.
  image:
    src: /hero.png
    alt: Core Toolkit for Claude
  actions:
    - theme: brand
      text: Get Started
      link: /guide/
    - theme: alt
      text: View on GitHub
      link: https://github.com/ontheroadjp/core-toolkit-for-claude

features:
  - icon: <i class="fa-solid fa-code-branch"></i>
    title: Skill
    details: Run /work, prepare issues, and apply shared coding guidelines.
    link: /guide/#skill
  - icon: <i class="fa-solid fa-shield-halved"></i>
    title: Hook
    details: Manage approvals, session cleanup, and Slack or tmux notifications.
    link: /guide/configuration#hook
  - icon: <i class="fa-solid fa-terminal"></i>
    title: Scripts
    details: Check workspace state, verify approved work, and summarize native logs.
    link: /developer/#scripts
  - icon: <i class="fa-solid fa-file-lines"></i>
    title: Template
    details: Start from templates for issues, pull requests, READMEs, and workflow logs.
    link: /developer/#template
---

## The /work workflow {#work}

```text
/work #123
/work #123 #456
```

1. Validate all requested issues before making changes. A single eligible issue labeled `agenda` goes to `/mtg` for discussion.
2. Load project context once. An explicit implementation issue or a change that requires `docs/` updates goes to `/task`. A small request without an issue or docs changes goes to `/patch`.
3. Approve the plan before implementation. `/patch` opens a PR and squash merges it after CI, adding an AI review when the change is larger or touches protected files. `/task` syncs docs before opening a Ready PR, then the parent agent reviews it with a fresh sub-agent (up to three rounds), squash merges on approval, and updates local `main`.
4. For two or three issues, `/task-manager` handles each issue in input order and starts the next one after the previous merge. `/work` owns final workspace cleanup.
