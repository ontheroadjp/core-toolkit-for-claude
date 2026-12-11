---
layout: home

hero:
  name: "Core Toolkit"
  text: "for Claude"
  tagline: A structured AI-driven development workflow — from implementation through documentation sync and PR publication.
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
    title: /work
    details: Main entry point for all tasks. Gates → investigates → routes to patch or task flow automatically.
    link: /guide/
  - icon: <i class="fa-solid fa-file-circle-plus"></i>
    title: /triage-issues
    details: Reviews open issues, classifies stale or unclear work, and gets them ready for /work #N.
    link: /guide/
  - icon: <i class="fa-solid fa-rotate"></i>
    title: /docs-sync
    details: Syncs docs to match implementation using git diff as truth, then publishes the draft PR.
    link: /developer/
  - icon: <i class="fa-solid fa-shield-halved"></i>
    title: Hooks
    details: Auto-approve readonly commands, guard destructive operations, and notify Slack of workflow state.
    link: /guide/configuration
---
