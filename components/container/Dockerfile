# Image for delegated /task workers started by components/scripts/container-worker.sh (issue #601).
FROM ghcr.io/astral-sh/uv:0.9 AS uv

FROM node:24-trixie-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        bc ca-certificates curl file git jq less procps python3 python3-venv ripgrep shellcheck \
    && rm -rf /var/lib/apt/lists/*

COPY --from=uv /uv /uvx /usr/local/bin/

ARG CLAUDE_CODE_VERSION=latest
RUN npm install -g "@anthropic-ai/claude-code@${CLAUDE_CODE_VERSION}" && npm cache clean --force

# The worker uses the host user's IDs so that files in the mounted repository keep their owner.
# Claude Code also refuses to skip permission checks as root.
ARG WORKER_UID=1000
ARG WORKER_GID=1000
RUN userdel -r node \
    && (getent group "${WORKER_GID}" >/dev/null || groupadd -g "${WORKER_GID}" worker) \
    && useradd -m -d /opt/worker -s /bin/bash -u "${WORKER_UID}" -g "${WORKER_GID}" worker \
    && install -d -m 700 -o "${WORKER_UID}" -g "${WORKER_GID}" /opt/worker/.claude /opt/worker/tmp

# CLAUDE_CONFIG_DIR is a named volume at run time; setting it also keeps .claude.json in there.
# CLAUDE_CODE_TMPDIR: Docker creates the parents of a bind mount as root, so for a repository below
# /tmp/claude-<uid> the default temp directory would be refused.
# Background work is bounded by the launcher's time limit instead of the 10-minute default.
ENV CLAUDE_CONFIG_DIR=/opt/worker/.claude \
    CLAUDE_CODE_TMPDIR=/opt/worker/tmp \
    DISABLE_AUTOUPDATER=1 \
    CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=0

USER worker
WORKDIR /opt/worker
