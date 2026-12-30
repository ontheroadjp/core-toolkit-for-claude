# Images for delegated /task workers started by components/scripts/container-worker.sh (issue #601).
# `base` holds the shared tools; each agent has its own target, so an image never contains another
# agent's CLI (issue #657).
FROM ghcr.io/astral-sh/uv:0.9 AS uv

FROM node:24-trixie-slim AS base

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        bc ca-certificates curl file git jq less procps python3 python3-venv python3-yaml \
        ripgrep shellcheck \
    && rm -rf /var/lib/apt/lists/*

# gh for read-only investigation (issue #748). It comes from GitHub's own apt repository, because the
# version in Debian is too old for the current GitHub API.
RUN curl -fsSL -o /usr/share/keyrings/githubcli-archive-keyring.gpg \
        https://cli.github.com/packages/githubcli-archive-keyring.gpg \
    && chmod 644 /usr/share/keyrings/githubcli-archive-keyring.gpg \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
        >/etc/apt/sources.list.d/github-cli.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends gh \
    && rm -rf /var/lib/apt/lists/*

COPY --from=uv /uv /uvx /usr/local/bin/

# The worker uses the host user's IDs so that files in the mounted repository keep their owner.
# Claude Code also refuses to skip permission checks as root.
ARG WORKER_UID=1000
ARG WORKER_GID=1000
RUN userdel -r node \
    && (getent group "${WORKER_GID}" >/dev/null || groupadd -g "${WORKER_GID}" worker) \
    && useradd -m -d /opt/worker -s /bin/bash -u "${WORKER_UID}" -g "${WORKER_GID}" worker

WORKDIR /opt/worker

# A new named volume takes the owner and mode of the directory it is mounted on, so each target
# creates its configuration directory for the worker user.
FROM base AS claude

ARG AGENT_VERSION=latest
RUN npm install -g "@anthropic-ai/claude-code@${AGENT_VERSION}" && npm cache clean --force \
    && install -d -m 700 -o worker -g "$(id -g worker)" /opt/worker/.claude /opt/worker/tmp

# CLAUDE_CONFIG_DIR is a named volume at run time; setting it also keeps .claude.json in there.
# CLAUDE_CODE_TMPDIR: Docker creates the parents of a bind mount as root, so for a repository below
# /tmp/claude-<uid> the default temp directory would be refused.
# Background work is bounded by the launcher's time limit instead of the 10-minute default.
ENV CLAUDE_CONFIG_DIR=/opt/worker/.claude \
    CLAUDE_CODE_TMPDIR=/opt/worker/tmp \
    DISABLE_AUTOUPDATER=1 \
    CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=0

USER worker

FROM base AS codex

ARG AGENT_VERSION=latest
RUN npm install -g "@openai/codex@${AGENT_VERSION}" && npm cache clean --force \
    && install -d -m 700 -o worker -g "$(id -g worker)" /opt/worker/.codex

# CODEX_HOME is a named volume at run time; it holds the login and the conversations.
ENV CODEX_HOME=/opt/worker/.codex

USER worker

FROM base AS agy

# The official installer checks the download against its manifest but offers only the latest version.
# AGENT_VERSION therefore selects nothing; a new host version only invalidates the cached layer.
ARG AGENT_VERSION=latest
RUN curl -fsSL -o /tmp/install-agy.sh https://antigravity.google/cli/install.sh \
    && bash /tmp/install-agy.sh --dir /usr/local/bin \
    && rm /tmp/install-agy.sh \
    && install -d -m 700 -o worker -g "$(id -g worker)" \
        /opt/worker/.gemini /opt/worker/.gemini/antigravity-cli

# .gemini/antigravity-cli is a named volume at run time; it holds the login and the conversations.
# A container has no keyring, so the login must be stored in a file there.
ENV AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1 \
    AGY_CLI_DISABLE_AUTO_UPDATE=1

USER worker
