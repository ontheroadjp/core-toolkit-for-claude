#!/usr/bin/env bash
# Keep the read-only GitHub token that container workers use, once for the whole host (issue #751).
#
# Usage:
#   gh-readonly-token.sh set     ask for a token and save it, replacing a saved one (needs a terminal)
#   gh-readonly-token.sh offer   for install.sh: ask only if no token is set and nobody skipped the
#                                question before; otherwise, or without a terminal, print the state
#   gh-readonly-token.sh print   print the saved token, else CLAUDE_CODE_KIT_GH_READONLY_TOKEN, else nothing
#
# A file is used because it works the same under every parent agent and without editing a shell profile:
# Codex CLI can hide variables named *TOKEN* from its commands. The state directory is never mounted into
# a worker, unlike ~/.config, which can belong to a dotfiles repository with shared Git hooks.
set -euo pipefail

TOKEN_FILE="${CLAUDE_CODE_KIT_STATE_HOME:-${XDG_STATE_HOME:-$HOME/.local/state}/claude-code-kit}/gh-readonly-token"
readonly TOKEN_FILE
readonly TOKEN_PREFIX=github_pat_ # fine-grained; a classic token cannot be limited to reading
readonly CREATE_URL='https://github.com/settings/personal-access-tokens/new?name=container-worker-read-only&contents=read&issues=read&pull_requests=read'
readonly SET_COMMAND='.toolkit/scripts/gh-readonly-token.sh set'

# The rename keeps a saved token intact if this is interrupted. mktemp creates the file with mode 600.
save_token() {
    local tmp
    mkdir -p "$(dirname "$TOKEN_FILE")"
    tmp="$(mktemp "$TOKEN_FILE.XXXXXX")"
    printf '%s' "$1" >"$tmp"
    mv "$tmp" "$TOKEN_FILE"
}

ask_token() {
    local token="" error
    printf '%s\n' \
        'Read-only GitHub token for container workers (one for all repositories on this host)' \
        "  1. Create a token: $CREATE_URL" \
        '     Choose the expiration and the repositories; the read permissions are filled in.' \
        '  2. Paste it here. The input is hidden. Press Enter to skip.'
    IFS= read -rsp 'Token: ' token || true # end of input counts as skipping
    printf '\n'
    if [ -z "$token" ]; then
        # An empty file remembers the answer, so that install.sh does not ask again.
        [ -e "$TOKEN_FILE" ] || save_token ''
        printf 'GitHub token: nothing saved. To set one later, run: %s\n' "$SET_COMMAND"
        return
    fi
    if [[ "$token" != "$TOKEN_PREFIX"* ]]; then
        printf 'GitHub token: not saved, because it is not a fine-grained token (%s...). To try again, run: %s\n' "$TOKEN_PREFIX" "$SET_COMMAND" >&2
        return 1
    fi
    if error="$(GH_TOKEN="$token" gh api --method GET user --silent 2>&1)"; then
        save_token "$token"
        printf 'GitHub token: saved. Workers use it from their next run.\n'
    elif [[ "$error" == *'HTTP 401'* ]]; then
        printf 'GitHub token: not saved, because GitHub rejected it. To try again, run: %s\n' "$SET_COMMAND" >&2
        return 1
    else
        save_token "$token"
        printf 'GitHub token: saved, but it could not be checked with GitHub.\n'
    fi
}

case "${1:-}" in
    set)
        [ -t 0 ] || { printf 'gh-readonly-token.sh: set needs an interactive terminal\n' >&2; exit 2; }
        ask_token
        ;;
    offer)
        if [ -s "$TOKEN_FILE" ] || [ -n "${CLAUDE_CODE_KIT_GH_READONLY_TOKEN:-}" ]; then
            printf 'GitHub token: already set for container workers. To replace it, run: %s\n' "$SET_COMMAND"
        elif [ ! -e "$TOKEN_FILE" ] && [ -t 0 ] && [ -t 1 ]; then
            ask_token
        else
            printf "GitHub token: not set; container workers use the host's gh login. To set a read-only one, run in a terminal: %s\n" "$SET_COMMAND"
        fi
        ;;
    print)
        token=""
        [ ! -s "$TOKEN_FILE" ] || token="$(cat "$TOKEN_FILE")"
        printf '%s' "${token:-${CLAUDE_CODE_KIT_GH_READONLY_TOKEN:-}}"
        ;;
    *)
        printf 'usage: gh-readonly-token.sh set | offer | print\n' >&2
        exit 2
        ;;
esac
