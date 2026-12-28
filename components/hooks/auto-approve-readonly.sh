#!/bin/bash
# Claude PreToolUse / Codex PermissionRequest hook: auto-approve safe operations.
set -euo pipefail

# EPOCHREALTIME is a bash>=5.0 builtin variable (no subprocess spawn); used by
# log_decision() to record how long this hook took, without adding a timing
# subprocess of its own. Left empty (and duration_ms logged as "NA") on
# older bash (e.g. macOS default /bin/bash 3.2).
HOOK_START_TIME="${EPOCHREALTIME:-}"

# --explain "<command>": debug-only entry point (issue #283) that reports how
# a Bash command would be segmented and judged, without going through the
# real PreToolUse stdin protocol. Detected here, before payload=$(cat), so
# invoking it directly from a terminal never blocks waiting on stdin. The
# actual report (run_explain) is dispatched later, once every allow-shape
# function it inspects has been defined — see the EXPLAIN_MODE check right
# before the normal tool_name dispatch below.
EXPLAIN_MODE=0
EXPLAIN_COMMAND=""
if [ "${1:-}" = "--explain" ]; then
    EXPLAIN_MODE=1
    EXPLAIN_COMMAND="${2:-}"
fi

if [ "$EXPLAIN_MODE" = "1" ]; then
    payload='{}'
else
    payload=$(cat)
fi
tool_name=$(echo "$payload" | jq -r '.tool_name // ""')
hook_event_name=$(echo "$payload" | jq -r '.hook_event_name // ""')

# Resolve repo root (handles symlink from ~/.claude/hooks/)
HOOK_INVOKED_PATH="${BASH_SOURCE[0]}"
CODEX_HOOK_INVOCATION=0
case "$HOOK_INVOKED_PATH" in
    */.codex/hooks/*) CODEX_HOOK_INVOCATION=1 ;;
esac

_SCRIPT="$HOOK_INVOKED_PATH"
[ -L "$_SCRIPT" ] && _SCRIPT="$(readlink "$_SCRIPT")"
REPO_DIR="$(cd "$(dirname "$_SCRIPT")/../.." && pwd)"
LOG_FILE="${REPO_DIR}/logs/auto-approve/$(date '+%Y-%m').log"

# shellcheck source=components/hooks/lib/approval-safety.sh
. "${REPO_DIR}/components/hooks/lib/approval-safety.sh"
# shellcheck source=components/hooks/lib/session-id.sh
. "${REPO_DIR}/components/hooks/lib/session-id.sh"

STATE_ROOT="${CLAUDE_CODE_KIT_STATE_HOME:-${XDG_STATE_HOME:-${HOME}/.local/state}/claude-code-kit}"
SESSION_ID="$(session_id_resolve "$payload")"
SESSION_ID_IS_FALLBACK=0
case "$SESSION_ID" in process-*) SESSION_ID_IS_FALLBACK=1 ;; esac
# Session state is per repository (issue #515): the repo is resolved from the
# payload cwd (--explain has no payload, so it uses $PWD). When the repo cannot
# be determined, session-approved and the session tmp dir are not consulted at
# all and every decision falls back to the normal confirmation prompt.
HOOK_CWD=$(echo "$payload" | jq -r '.cwd // ""')
[ -z "$HOOK_CWD" ] && [ "$EXPLAIN_MODE" = "1" ] && HOOK_CWD="$PWD"
REPO_KEY="$(repo_key_resolve "$HOOK_CWD" || true)"
SESSION_DIR=""
SESSION_APPROVED_FILE=""
SESSION_TMP_ROOT="${CLAUDE_CODE_KIT_TMP_ROOT:-/tmp/claude-code-kit}"
SESSION_TMP_DIR=""
if [ -n "$REPO_KEY" ]; then
    SESSION_DIR="${CLAUDE_CODE_KIT_SESSION_DIR:-${STATE_ROOT}/sessions/${SESSION_ID}/${REPO_KEY}}"
    SESSION_APPROVED_FILE="${CLAUDE_CODE_KIT_SESSION_APPROVED_FILE:-${SESSION_DIR}/session-approved}"
    SESSION_TMP_DIR="${SESSION_TMP_ROOT}/${SESSION_ID}/${REPO_KEY}"
elif [ -n "${CLAUDE_CODE_KIT_SESSION_APPROVED_FILE:-}" ]; then
    # Explicit test/override path still applies without a repo, but the tmp dir does not.
    SESSION_DIR="${CLAUDE_CODE_KIT_SESSION_DIR:-}"
    SESSION_APPROVED_FILE="$CLAUDE_CODE_KIT_SESSION_APPROVED_FILE"
fi

is_codex_invocation() {
    [ "$CODEX_HOOK_INVOCATION" = "1" ] ||
        [ -n "${CODEX_MANAGED_BY_NPM:-}" ] ||
        [ -n "${CODEX_MANAGED_BY_BUN:-}" ] ||
        [ -n "${CODEX_CI:-}" ] ||
        [ -n "${CODEX_THREAD_ID:-}" ]
}

AGENT="claude"
is_codex_invocation && AGENT="codex"
LOG_SESSION_ID="$SESSION_ID"
[ "$SESSION_ID_IS_FALLBACK" = "1" ] && LOG_SESSION_ID="n/a"
# No usable session-approved file (repo unresolved): treat like an unresolved session id.
[ -z "$SESSION_APPROVED_FILE" ] && SESSION_ID_IS_FALLBACK=1
SESSION_UNRESOLVED="$SESSION_ID_IS_FALLBACK"

# Verification marker (issue #516): session-approved is consulted only while a
# marker written by scripts/verify-session-approved.sh exists beside it and its
# approved_sha256 matches the current session-approved content. Otherwise (no
# marker, tampered marker, edited session-approved) every decision falls back to
# the normal confirmation prompt, exactly like an unresolved repository.
SESSION_MARKER_FILE=""
[ -n "$SESSION_APPROVED_FILE" ] && SESSION_MARKER_FILE="${SESSION_APPROVED_FILE}.verified"

session_approved_is_verified() {
    local expected actual
    [ -n "$SESSION_APPROVED_FILE" ] && [ -f "$SESSION_APPROVED_FILE" ] && [ ! -L "$SESSION_APPROVED_FILE" ] || return 1
    [ -f "$SESSION_MARKER_FILE" ] && [ ! -L "$SESSION_MARKER_FILE" ] || return 1
    expected=$(sed -n 's/^approved_sha256=\([0-9a-f]\{64\}\)$/\1/p' "$SESSION_MARKER_FILE" | head -n 1)
    [ -n "$expected" ] || return 1
    if command -v sha256sum >/dev/null 2>&1; then
        actual=$(sha256sum < "$SESSION_APPROVED_FILE" | cut -d' ' -f1)
    else
        actual=$(shasum -a 256 < "$SESSION_APPROVED_FILE" | cut -d' ' -f1)
    fi
    [ "$expected" = "$actual" ]
}

SESSION_APPROVED_VERIFIED=0
if session_approved_is_verified; then
    SESSION_APPROVED_VERIFIED=1
else
    SESSION_ID_IS_FALLBACK=1
fi

ensure_session_dir() {
    [ -n "$SESSION_DIR" ] || return 1
    mkdir -p "$SESSION_DIR"
    chmod 700 "$STATE_ROOT" "${STATE_ROOT}/sessions" "${STATE_ROOT}/sessions/${SESSION_ID}" "$SESSION_DIR" 2>/dev/null || true
}

ensure_session_tmp_dir() {
    [ -n "$SESSION_TMP_DIR" ] || return 1
    [ -L "$SESSION_TMP_ROOT" ] && return 1
    [ -L "$SESSION_TMP_DIR" ] && return 1
    mkdir -p "$SESSION_TMP_DIR" || return 1
    chmod 700 "$SESSION_TMP_DIR" 2>/dev/null || true
    [ -L "$SESSION_TMP_DIR" ] && return 1
    return 0
}

is_session_approved_path() {
    local path="$1"
    local norm_path norm_approved
    [ -n "$SESSION_APPROVED_FILE" ] || return 1
    norm_path=$(realpath -m "$path" 2>/dev/null || printf '%s' "$path")
    norm_approved=$(realpath -m "$SESSION_APPROVED_FILE" 2>/dev/null || printf '%s' "$SESSION_APPROVED_FILE")
    [ "$norm_path" = "$norm_approved" ]
}

is_session_marker_path() {
    local path="$1"
    local norm_path norm_marker
    [ -n "$SESSION_MARKER_FILE" ] || return 1
    norm_path=$(realpath -m "$path" 2>/dev/null || printf '%s' "$path")
    norm_marker=$(realpath -m "$SESSION_MARKER_FILE" 2>/dev/null || printf '%s' "$SESSION_MARKER_FILE")
    case "$norm_path" in
        "$norm_marker"|"$norm_marker".*) return 0 ;;
    esac
    return 1
}

is_session_tmp_file() {
    local path="$1"
    local norm_path norm_tmp
    ensure_session_tmp_dir || return 1
    norm_path=$(realpath -m "$path" 2>/dev/null || printf '%s' "$path")
    norm_tmp=$(realpath -m "$SESSION_TMP_DIR" 2>/dev/null || printf '%s' "$SESSION_TMP_DIR")
    case "$norm_path" in
        "$norm_tmp"/*) return 0 ;;
        *) return 1 ;;
    esac
}

# Like is_session_tmp_file, but also accepts the session tmp directory itself
# (not only paths strictly beneath it) — used to approve `mkdir -p
# "$SESSION_TMP_DIR"`, which targets the directory itself rather than a file
# inside it.
is_session_tmp_dir_or_descendant() {
    local path="$1"
    local norm_path norm_tmp
    ensure_session_tmp_dir || return 1
    norm_path=$(realpath -m "$path" 2>/dev/null || printf '%s' "$path")
    norm_tmp=$(realpath -m "$SESSION_TMP_DIR" 2>/dev/null || printf '%s' "$SESSION_TMP_DIR")
    case "$norm_path" in
        "$norm_tmp"|"$norm_tmp"/*) return 0 ;;
        *) return 1 ;;
    esac
}

normalize_git_directory_prefix() {
    local seg="$1"
    local git_c_pattern
    git_c_pattern="^git[[:space:]]+-C[[:space:]]+(\"[^\"]*\"|'[^']*'|[^[:space:]]+)[[:space:]]+(.+)$"
    if [[ "$seg" =~ $git_c_pattern ]]; then
        printf 'git %s' "${BASH_REMATCH[2]}"
    else
        printf '%s' "$seg"
    fi
}

# Strip a leading absolute-path prefix from a segment's command token, but
# only for a fixed set of known-safe system directories -- restricted per the
# decision on issue #237. Unlike a bare command name (resolved via PATH at
# execution time), an absolute-path invocation bypasses PATH resolution
# entirely and runs whatever binary actually lives at that path. Normalizing
# ANY leading absolute path would let a binary planted at an
# attacker-controlled, agent-writable path (e.g. /tmp/evil/git) be
# misclassified as the trusted bare command; restricting recognition to
# directories that are not agent-writable in a normal environment avoids that.
ABSOLUTE_PATH_PREFIX_PATTERN='^(/usr/bin/|/bin/|/usr/local/bin/|/sbin/|/usr/sbin/)([^/[:space:]]+)([[:space:]].*)?$'

normalize_absolute_path_prefix() {
    local seg="$1"
    if [[ "$seg" =~ $ABSOLUTE_PATH_PREFIX_PATTERN ]]; then
        printf '%s%s' "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}"
    else
        printf '%s' "$seg"
    fi
}

has_unsupported_expansion() {
    # $() is handled separately by _subshells_are_safe; only reject backtick and process substitution
    printf '%s' "$1" | grep -qE '`|[<>]\('
}

# Return 0 if the segment contains a $ variable/parameter reference that bash
# will actually evaluate (i.e. outside single quotes). Callers use this to
# guard allowlist branches whose safety determination scans the literal text
# for the absence of a dangerous flag, or requires an exact single-token
# shape. Two distinct hazards make any such reference unsafe to auto-approve:
#   1. Unquoted: bash word-splits (and can glob-expand) the value at
#      execution time, turning what looks like one literal token into an
#      arbitrary number of argv entries / hidden flags.
#   2. Double-quoted: word-splitting does not apply, but the resolved value
#      is still opaque to this literal-text scan and can itself BE a single
#      dangerous flag (e.g. OUT='--output=/tmp/x'; git diff "$OUT"), which
#      defeats an exclusion scan just as effectively.
# Only single-quoted $ is exempt: bash performs no expansion at all inside
# single quotes, so e.g. an awk/sed script's own '$1' field syntax is inert
# and safe regardless of content. $(...) subshells are validated and
# placeholder-stripped by the caller before this runs, so any remaining $
# here is a plain variable/parameter reference, not a command substitution.
_has_variable_expansion() {
    local input="$1"
    local i char quote="" escaped=0
    local n="${#input}"
    for ((i = 0; i < n; i++)); do
        char="${input:i:1}"

        # No escape mechanism inside single quotes (POSIX): a literal
        # backslash there does not escape the closing quote, so this check
        # must run before escape handling or a stray backslash just before
        # the closing quote (e.g. 'foo\') is misread as escaping it.
        if [ "$quote" = "'" ]; then
            [ "$char" = "'" ] && quote=""
            continue
        fi

        if [ "$escaped" = "1" ]; then
            escaped=0
            continue
        fi
        if [ "$char" = "\\" ]; then
            escaped=1
            continue
        fi

        [ "$char" = '$' ] && return 0

        # A quote character only changes state when it is not itself a
        # literal character inside the OTHER quote style: a ' inside "..."
        # (and a " inside '...', already handled by the early continue
        # above) has no special meaning in bash and must not toggle state.
        case "$char" in
            "'") [ -z "$quote" ] && quote="'" ;;
            '"')
                if [ "$quote" = '"' ]; then
                    quote=""
                elif [ -z "$quote" ]; then
                    quote='"'
                fi
                ;;
        esac
    done
    return 1
}

# Return 0 if $input contains a '>' that bash would actually interpret as a
# file-write redirect: unquoted, and not immediately followed by '&' (fd
# duplication, e.g. 2>&1, handled separately by split_shell_segments). Reuses
# the same single/double-quote + backslash-escape grammar as
# _has_variable_expansion so that a '>' used as a comparison operator inside
# a quoted string (e.g. awk -F: '$1>130 && $1<200') is not misread as a
# redirect. $(...) subshells are not tracked here — any '>' inside one is
# still unquoted shell syntax at this scan's level and is correctly flagged;
# the subshell's own content is independently validated later by
# _subshells_are_safe.
_has_unquoted_write_redirect() {
    local input="$1"
    local i char quote="" escaped=0
    local n="${#input}"
    for ((i = 0; i < n; i++)); do
        char="${input:i:1}"

        if [ "$quote" = "'" ]; then
            [ "$char" = "'" ] && quote=""
            continue
        fi

        if [ "$escaped" = "1" ]; then
            escaped=0
            continue
        fi
        if [ "$char" = "\\" ]; then
            escaped=1
            continue
        fi

        if [ "$char" = '>' ] && [ -z "$quote" ] && [ "${input:i+1:1}" != '&' ]; then
            return 0
        fi

        case "$char" in
            "'") [ -z "$quote" ] && quote="'" ;;
            '"')
                if [ "$quote" = '"' ]; then
                    quote=""
                elif [ -z "$quote" ]; then
                    quote='"'
                fi
                ;;
        esac
    done
    return 1
}

# Placeholder substituted for the body of a heredoc recognized by
# _mask_quoted_heredoc_bodies. Contains no newline, so it can never be
# re-split by split_shell_segments' newline handling.
HEREDOC_BODY_PLACEHOLDER='__HEREDOC_BODY_SAFE__'

# Recognize top-level heredocs whose delimiter is fully single- or
# double-quoted (`<<'DELIM'` / `<<"DELIM"`, no `<<-`) and collapse the
# (possibly multi-line) body plus its terminator line into a single,
# newline-free placeholder token. Any other shape — unquoted delimiter,
# `<<-`, trailing tokens after the delimiter word on the same line, or no
# matching terminator line — is left completely unmodified.
#
# Why this is safe: quoting any part of a heredoc delimiter disables ALL
# expansion inside the body (no $(...), no backticks, no $VAR — see bash's
# own `help <<`). The body is therefore inert data piped verbatim to the
# reading command's stdin, never parsed as shell syntax by bash itself.
# Collapsing it to one placeholder cannot hide a command substitution that
# was never going to run, so it is safe to strip the body from every
# downstream text-based scanner (write-redirect detection, the destructive
# command guard, and split_shell_segments) that would otherwise misread the
# body's own newlines/characters as shell syntax. Everything before the
# `<<` operator (e.g. the `--force` in `git push --force <<'EOF'`) is left
# untouched and remains fully visible to those scanners.
#
# Deliberately narrow to the quoted-delimiter shape actually used by
# commands/git-pr.md, commands/new-issue.md, and commands/triage-issues.md
# (`... --body-file - <<'EOF' ... EOF`): an unquoted delimiter heredoc body
# IS subject to expansion, so it is not safe to treat as inert text and is
# left to fall through to the existing (conservative) behavior.
#
# Given $2 = the index of the first '<' of a candidate "<<" token in $1,
# determine whether it opens a masking-eligible heredoc (quoted delimiter,
# no `<<-`, nothing but whitespace between the delimiter word and the end of
# that line, and a later line consisting of exactly the delimiter). On
# success, print "<after> <line_end>" (0-based): <after> is the index right
# past the delimiter word's closing quote (so the caller can keep the
# opening `<<'DELIM'` text visible), and <line_end> is the index of the
# newline ending the terminator line (or the input length, if the
# terminator is the last line) — the index scanning should resume from to
# skip the (now-inert) body and terminator. Prints nothing and returns 1 for
# any other shape, leaving the '<' character to the caller's normal
# per-character handling.
#
# Single source of truth for this boundary grammar, shared by
# _mask_quoted_heredoc_bodies (which needs both indices to build the masked
# placeholder) and _find_top_level_subshell_spans (which only needs
# <line_end>, to skip a heredoc body's characters from quote/paren
# tracking) — same single-tokenizer rationale as
# _find_top_level_subshell_spans itself (see its own docstring): duplicating
# this grammar in two places is what let a fix land in one function but not
# the other across past review rounds.
_heredoc_skip_end_index() {
    local input="$1" i="$2"
    local n="${#input}"
    local j qch delim word_start k after m nl1 body_start scan line_end line term_start

    j=$((i + 2))
    while [ "${input:j:1}" = ' ' ] || [ "${input:j:1}" = $'\t' ]; do j=$((j + 1)); done
    qch="${input:j:1}"
    [ "$qch" = "'" ] || [ "$qch" = '"' ] || return 1

    word_start=$((j + 1))
    k=$word_start
    while [ "$k" -lt "$n" ] && [ "${input:k:1}" != "$qch" ]; do k=$((k + 1)); done
    [ "$k" -lt "$n" ] && [ "$k" -gt "$word_start" ] || return 1
    delim="${input:word_start:k-word_start}"
    after=$((k + 1))

    m=$after
    while [ "${input:m:1}" = ' ' ] || [ "${input:m:1}" = $'\t' ]; do m=$((m + 1)); done
    { [ "${input:m:1}" = $'\n' ] || [ "$m" -eq "$n" ]; } || return 1

    nl1=$m
    if [ "$nl1" -lt "$n" ]; then body_start=$((nl1 + 1)); else body_start=$n; fi
    scan=$body_start
    term_start=-1
    while [ "$scan" -le "$n" ]; do
        line_end=$scan
        while [ "$line_end" -lt "$n" ] && [ "${input:line_end:1}" != $'\n' ]; do
            line_end=$((line_end + 1))
        done
        line="${input:scan:line_end-scan}"
        if [ "$line" = "$delim" ]; then
            term_start=$scan
            break
        fi
        [ "$line_end" -ge "$n" ] && break
        scan=$((line_end + 1))
    done
    [ "$term_start" -ge 0 ] || return 1

    printf '%s %s\n' "$after" "$line_end"
}

# Single-level scan: masks quoted-delimiter heredocs that appear directly at
# THIS text's own top level (quote=="" throughout, no awareness of $(...)
# nesting). Correct on its own only for text that contains no top-level
# $(...) — callers must not feed it text containing one, or a heredoc nested
# inside a quoted "...$(...)..." span would be missed (the bug #257/#258
# fix). _mask_quoted_heredoc_bodies (below) is the public entry point that
# handles $(...) nesting by delegating the text outside/inside each span to
# this function and to itself (recursively), respectively.
_mask_quoted_heredoc_bodies_toplevel() {
    local input="$1"
    local n="${#input}"
    local i=0 char quote="" escaped=0 result=""
    local heredoc_after heredoc_line_end

    while [ "$i" -lt "$n" ]; do
        char="${input:i:1}"

        if [ "$quote" = "'" ]; then
            result+="$char"
            [ "$char" = "'" ] && quote=""
            i=$((i + 1)); continue
        fi
        if [ "$escaped" = "1" ]; then
            result+="$char"; escaped=0; i=$((i + 1)); continue
        fi
        if [ "$char" = "\\" ]; then
            result+="$char"; escaped=1; i=$((i + 1)); continue
        fi
        if [ "$quote" = '"' ]; then
            result+="$char"
            [ "$char" = '"' ] && quote=""
            i=$((i + 1)); continue
        fi
        if [ "$char" = "'" ] || [ "$char" = '"' ]; then
            quote="$char"; result+="$char"; i=$((i + 1)); continue
        fi

        if [ "$char" = '<' ] && [ "${input:i+1:1}" = '<' ] && [ "${input:i+2:1}" != '<' ] \
            && read -r heredoc_after heredoc_line_end < <(_heredoc_skip_end_index "$input" "$i"); then
            result+="${input:i:heredoc_after-i} ${HEREDOC_BODY_PLACEHOLDER}"
            i=$heredoc_line_end
            continue
        fi

        result+="$char"
        i=$((i + 1))
    done
    printf '%s' "$result"
}

# Public entry point (issue #258). Recognizes quoted-delimiter heredocs
# regardless of how deeply they are nested inside $(...) command
# substitutions -- including the common `git commit -m "$(cat <<'EOF' ...
# EOF)"` shape, where the heredoc sits inside a $(...) that is itself inside
# a "..." string.
#
# Splices _find_top_level_subshell_spans' span list over $input: text
# strictly between/around the top-level $(...) spans is masked by the
# single-level scan above (correct there, since by construction it contains
# no top-level $(...)); the content of each span is a fresh nested shell
# context (real bash restarts quoting/heredoc parsing inside $(...), even
# inside a surrounding "..."), so it is masked by recursing into this same
# function.
#
# Why this works now but didn't before #257: _find_top_level_subshell_spans
# itself is heredoc-aware (skips a heredoc body's characters from its own
# quote/paren tracking), so calling it on the raw, not-yet-masked $input is
# safe -- a heredoc body containing an apostrophe or unbalanced-looking
# parens (both common in commit-message / PR-body text) can no longer desync
# span detection. Before #257, doing this would have been circular: the
# span-finder needed heredoc bodies to already be masked to track quotes
# reliably, but masking needed the span boundaries to recognize a
# quote-nested heredoc in the first place.
_mask_quoted_heredoc_bodies() {
    local input="$1"
    local start end pos=0 result=""

    while read -r start end; do
        result+="$(_mask_quoted_heredoc_bodies_toplevel "${input:pos:start-pos}")"
        result+="${input:start:2}"
        result+="$(_mask_quoted_heredoc_bodies "${input:start+2:end-start-2}")"
        result+="${input:end:1}"
        pos=$((end + 1))
    done < <(_find_top_level_subshell_spans "$input")

    result+="$(_mask_quoted_heredoc_bodies_toplevel "${input:pos}")"
    printf '%s' "$result"
}

# Single source of truth for bash's quoting/escaping grammar as it relates to
# $(...) command substitution. Scans $input once, tracking single quotes (no
# escapes), double quotes, ANSI-C $'...' quotes (escapes apply, but $(...) and
# nested quoting are not recognized inside them), backslash escapes, and
# $(...) nesting (recognized even inside "...", sharing one paren-depth
# counter with any bare "(" / ")" once already inside a substitution) to find
# the start/end index of every TOP-LEVEL $(...) span. _extract_subshell_contents
# and _strip_subshells both build on this single pass instead of each
# reimplementing the grammar, which is what let fixes land in one function
# but not the other across past review rounds.
#
# Prints "<start> <end>" (0-based, end = index of the matching ')') one pair
# per line, in the order each top-level span closes.
#
# Also recognizes and skips quoted-delimiter heredoc bodies (via
# _heredoc_skip_end_index — see its docstring), the same narrow shape
# _mask_quoted_heredoc_bodies masks. This matters because a heredoc body is
# inert data that can contain arbitrary quote/paren characters (e.g. a
# commit message body with "don't" or "(#123)"); without skipping it, those
# characters would desync this function's own quote/depth tracking.
_find_top_level_subshell_spans() {
    local input="$1"
    local i char n="${#input}"
    local depth=0 quote="" escaped=0 start=0 stack_top
    local -a quote_stack=()
    local ansiq="ANSI_C_QUOTE"
    local heredoc_after heredoc_line_end

    for ((i = 0; i < n; i++)); do
        char="${input:i:1}"

        # Single quotes: POSIX defines no escape mechanism inside them, so
        # this must be checked before the generic escape handling below —
        # otherwise a literal backslash immediately before the closing quote
        # (e.g. the trailing \ in 'foo\') would be misread as escaping it,
        # leaving the quote incorrectly open for the rest of the input.
        if [ "$quote" = "'" ]; then
            [ "$char" = "'" ] && quote=""
            continue
        fi

        # Generic backslash-escape handling, shared by double quotes, ANSI-C
        # quotes, and unquoted text. Real bash's double-quote escape set
        # (\$, \`, \", \\) is a subset of "escape consumes the next character
        # verbatim" — the extra characters this over-approximates never carry
        # special meaning to this tokenizer anyway (they are not one of
        # $ ' " ( )), so the wider rule is a safe simplification for the
        # narrow job of finding matching quotes/parens, not a behavior change.
        if [ "$escaped" = "1" ]; then
            escaped=0
            continue
        fi
        if [ "$char" = "\\" ]; then
            escaped=1
            continue
        fi

        # ANSI-C quoting ($'...'): escapes apply (handled above), but unlike
        # "..." real bash does not recognize $(...) or nested quoting inside
        # it, so this closes on the next unescaped ' without looking for
        # anything else.
        if [ "$quote" = "$ansiq" ]; then
            [ "$char" = "'" ] && quote=""
            continue
        fi

        # $(...) command substitution is recognized even inside "..." in real
        # bash, so this runs before the quote='"' consume-check below. A
        # top-level open (depth 0 -> 1) records the span start; nested opens
        # push the enclosing quote state so it cannot leak into (and later
        # desync) the nested level's own tracking.
        if [ "$char" = '$' ] && [ "${input:i+1:1}" = '(' ]; then
            [ "$depth" -eq 0 ] && start=$i
            quote_stack+=("$quote"); quote=""
            depth=$((depth + 1)); i=$((i + 1)); continue
        fi

        # $'...' is a lexical token recognized only when not already inside
        # another quote at this nesting level — real bash gives $' no special
        # meaning inside "..." or '...'.
        if [ "$char" = '$' ] && [ "${input:i+1:1}" = "'" ] && [ -z "$quote" ]; then
            quote="$ansiq"; i=$((i + 1)); continue
        fi

        if [ "$quote" = '"' ]; then
            [ "$char" = '"' ] && quote=""
            continue
        fi

        # Reaching here means quote=="" at the current nesting level (single
        # quotes, ANSI-C quotes, and double quotes all `continue`d above),
        # which is exactly the unquoted-position requirement real bash
        # applies to heredoc redirects — the same condition
        # _mask_quoted_heredoc_bodies uses at its own (single-level)
        # top-level scan.
        if [ "$char" = '<' ] && [ "${input:i+1:1}" = '<' ] && [ "${input:i+2:1}" != '<' ] \
            && read -r heredoc_after heredoc_line_end < <(_heredoc_skip_end_index "$input" "$i"); then
            i=$((heredoc_line_end - 1)); continue
        fi

        case "$char" in
            "'") quote="'" ;;
            '"') quote='"' ;;
            '(')
                if [ "$depth" -gt 0 ]; then
                    quote_stack+=("$quote"); quote=""
                    depth=$((depth + 1))
                fi
                ;;
            ')')
                if [ "$depth" -gt 0 ]; then
                    depth=$((depth - 1))
                    stack_top=$((${#quote_stack[@]} - 1))
                    quote="${quote_stack[$stack_top]}"
                    unset "quote_stack[$stack_top]"
                    [ "$depth" -eq 0 ] && printf '%s %s\n' "$start" "$i"
                fi
                ;;
        esac
    done
}

# Extract the contents of each top-level $(...) group, one per line, for
# recursive safety validation. Thin wrapper over _find_top_level_subshell_spans
# — content is sliced directly from the span indices rather than
# re-accumulated character by character.
_extract_subshell_contents() {
    local input="$1"
    local start end
    while read -r start end; do
        printf '%s\n' "${input:start+2:end-start-2}"
    done < <(_find_top_level_subshell_spans "$input")
}

# Replace each top-level $(...) with the __SUBSHELL_SAFE__ placeholder.
# The caller must have already verified the subshell contents via
# _subshells_are_safe. Thin wrapper over _find_top_level_subshell_spans.
_strip_subshells() {
    local input="$1"
    local result="" pos=0
    local start end
    while read -r start end; do
        result+="${input:pos:start-pos}__SUBSHELL_SAFE__"
        pos=$((end + 1))
    done < <(_find_top_level_subshell_spans "$input")
    result+="${input:pos}"
    printf '%s' "$result"
}

# Emit "<start> <end>" (0-based, end exclusive) one pair per line for each
# top-level (i.e. outside any quoting) whitespace-delimited word in $1. Quote
# handling (single quote: no escapes; double quote + backslash escape: same
# grammar as _has_variable_expansion) matches the rest of this file, so a
# quoted space does not split a token. Used by _xargs_wrapped_command and
# _find_exec_clauses_are_safe to locate option/argument boundaries without
# re-tokenizing (word-splitting) the text themselves — the original substring
# is sliced directly from these indices, so quoting in the wrapped command
# itself is preserved exactly as written.
_top_level_tokens() {
    local input="$1"
    local i char n="${#input}"
    local quote="" escaped=0
    local in_token=0 start=0

    for ((i = 0; i < n; i++)); do
        char="${input:i:1}"

        if [ "$quote" = "'" ]; then
            [ "$char" = "'" ] && quote=""
            continue
        fi
        if [ "$escaped" = "1" ]; then
            escaped=0
            continue
        fi
        if [ "$char" = "\\" ]; then
            escaped=1
            [ "$in_token" = "0" ] && { start=$i; in_token=1; }
            continue
        fi
        if [ "$quote" = '"' ]; then
            [ "$char" = '"' ] && quote=""
            continue
        fi

        case "$char" in
            ' '|$'\t')
                if [ "$in_token" = "1" ]; then
                    printf '%s %s\n' "$start" "$i"
                    in_token=0
                fi
                ;;
            "'") quote="'"; [ "$in_token" = "0" ] && { start=$i; in_token=1; } ;;
            '"') quote='"'; [ "$in_token" = "0" ] && { start=$i; in_token=1; } ;;
            *) [ "$in_token" = "0" ] && { start=$i; in_token=1; } ;;
        esac
    done
    [ "$in_token" = "1" ] && printf '%s %s\n' "$start" "$n"
}

# Return (via stdout) the substring of $1 (a `xargs ...` segment, WITHOUT the
# leading `xargs` word) starting at the first token that is not one of a
# narrow, known-safe subset of xargs's own options — i.e. the wrapped command
# and its initial-args, exactly as written (quoting preserved). Print nothing
# and return 1 if any token is an unrecognized option, a value-taking
# option's value is missing, or no command token is found at all.
#
# Recognized options (deliberately a narrow allow-shape, not a denylist — an
# unrecognized flag falls through to the normal confirmation prompt rather
# than being guessed at):
#   boolean, no value:        -0 -r -t -p -x
#   value-taking:              -I -n -P -L -s -a -d
#     (value either attached, e.g. -I{}, or a separate following token, e.g. -I {})
#   optional-value, attached only: -i -l
#     (GNU xargs itself never accepts these as a separate token, so neither
#     does this scanner — a bare -i/-l takes no value, an attached -i{}/-l5
#     supplies one)
#   -- end-of-options marker
#
# GNU long options (--replace, --max-args, ...) are NOT recognized and fall
# through to reject (narrower initial scope; can be extended later if a real
# need arises). Clustering (-rt for two booleans in one
# token) is likewise NOT recognized, to keep token classification
# unambiguous — each option must be its own token.
_xargs_wrapped_command() {
    local rest="$1"
    local start end tok idx=0 total next_start
    local -a starts=() ends=()

    while read -r start end; do
        starts+=("$start"); ends+=("$end")
    done < <(_top_level_tokens "$rest")
    total="${#starts[@]}"

    while [ "$idx" -lt "$total" ]; do
        start="${starts[$idx]}"
        end="${ends[$idx]}"
        tok="${rest:start:end-start}"
        case "$tok" in
            --)
                idx=$((idx + 1))
                if [ "$idx" -lt "$total" ]; then
                    next_start="${starts[$idx]}"
                    printf '%s' "${rest:next_start}"
                    return 0
                fi
                return 1
                ;;
            -0|-r|-t|-p|-x)
                idx=$((idx + 1))
                ;;
            -I|-n|-P|-L|-s|-a|-d)
                idx=$((idx + 1))
                [ "$idx" -ge "$total" ] && return 1
                idx=$((idx + 1))
                ;;
            -i|-l)
                idx=$((idx + 1))
                ;;
            -I*|-n*|-P*|-L*|-s*|-a*|-d*|-i*|-l*)
                idx=$((idx + 1))
                ;;
            -*)
                return 1
                ;;
            *)
                printf '%s' "${rest:start}"
                return 0
                ;;
        esac
    done
    return 1
}

# Return 0 if every -exec/-execdir/-ok/-okdir clause in $1 (the full `find
# ...` segment) wraps a read-only command. Each clause is delimited by an
# unquoted terminator: `\;` (escaped semicolon — the common shell-quoted
# form) or a standalone `+` token (the batching form). Quoted terminator
# forms (e.g. `';'`) are not recognized and cause that clause (and therefore
# the whole find command) to be rejected — narrower initial scope, not a
# correctness gap: an unrecognized shape falls through to the normal
# confirmation prompt rather than being guessed at.
#
# Multiple -exec/-execdir/-ok/-okdir clauses in the same find command are
# each extracted and validated independently; all must be read-only for the
# find command as a whole to be approved.
_find_exec_clauses_are_safe() {
    local seg="$1"
    local start end tok idx=0 total
    local -a starts=() ends=()
    local cmd_start cmd_end_idx inner

    while read -r start end; do
        starts+=("$start"); ends+=("$end")
    done < <(_top_level_tokens "$seg")
    total="${#starts[@]}"

    while [ "$idx" -lt "$total" ]; do
        tok="${seg:${starts[$idx]}:${ends[$idx]}-${starts[$idx]}}"
        case "$tok" in
            -exec|-execdir|-ok|-okdir)
                idx=$((idx + 1))
                cmd_start="$idx"
                while [ "$idx" -lt "$total" ]; do
                    tok="${seg:${starts[$idx]}:${ends[$idx]}-${starts[$idx]}}"
                    case "$tok" in
                        '+'|'\;') break ;;
                    esac
                    idx=$((idx + 1))
                done
                [ "$idx" -ge "$total" ] && return 1
                cmd_end_idx=$((idx - 1))
                [ "$cmd_end_idx" -lt "$cmd_start" ] && return 1
                start="${starts[$cmd_start]}"
                end="${ends[$cmd_end_idx]}"
                inner="${seg:start:end-start}"
                is_safe_segment "$inner" || return 1
                idx=$((idx + 1))
                ;;
            *)
                idx=$((idx + 1))
                ;;
        esac
    done
    return 0
}

# --- Option scanning for allowlisted commands (issue #598) -----------------
#
# Some otherwise read-only commands accept options that run a program or write
# a file. The predicates below judge the words bash would actually pass, not
# the raw text: quoting ("--output=x"), escaping (-del\ete), ANSI-C quoting and
# abbreviated long options would all slip past a literal-text regex.

# Split $1 into the global arrays WORDS (quotes and escapes removed) and
# WORD_STARTS / WORD_ENDS (offsets of the raw text, end exclusive). Returns 1
# when a brace expansion could produce an option word (e.g. {-o,/tmp/x}), since
# the words are then not what the text shows. src/{a,b} stays acceptable.
_split_words() {
    local input="$1"
    local n="${#1}" i=0 char next quote="" in_word=0 word="" start=0 literal
    # $word with quoted brace syntax masked: bash only expands unquoted braces.
    local shadow="" risky=0
    WORDS=(); WORD_STARTS=(); WORD_ENDS=()

    while [ "$i" -le "$n" ]; do
        char="${input:i:1}"
        if [ "$i" -eq "$n" ] || { [ -z "$quote" ] && [[ "$char" == [[:space:]] ]]; }; then
            if [ "$in_word" = "1" ]; then
                WORDS+=("$word"); WORD_STARTS+=("$start"); WORD_ENDS+=("$i")
                _brace_expands_to_option "$shadow" && risky=1
                word=""; shadow=""; in_word=0
            fi
            i=$((i + 1)); continue
        fi
        [ "$in_word" = "0" ] && { in_word=1; start=$i; }
        next="${input:i+1:1}"
        literal=""

        if [ "$quote" = "'" ]; then
            if [ "$char" = "'" ]; then quote=""; else literal="$char"; fi
        elif [ "$char" = "\\" ]; then
            # Inside "..." a backslash only escapes these four characters.
            if [ "$quote" = '"' ] && [[ "$next" != [\"\\\$\`] ]]; then
                literal="$char"
            else
                literal="$next"; i=$((i + 1))
            fi
        elif [ "$quote" = '"' ]; then
            if [ "$char" = '"' ]; then quote=""; else literal="$char"; fi
        elif [ "$char" = '$' ] && [ "$next" = "'" ]; then
            i=$((i + 2))
            while [ "$i" -lt "$n" ] && [ "${input:i:1}" != "'" ]; do
                [ "${input:i:1}" = "\\" ] && { literal+="\\"; i=$((i + 1)); }
                literal+="${input:i:1}"; i=$((i + 1))
            done
            printf -v literal '%b' "$literal"
        elif [ "$char" = "'" ] || [ "$char" = '"' ]; then
            quote="$char"
        else
            word+="$char"; shadow+="$char"
        fi
        word+="$literal"; shadow+="${literal//[\{\},.]/q}"
        i=$((i + 1))
    done
    [ "$risky" = "0" ]
}

_brace_expands_to_option() {
    local expands='\{.*(,|\.\.).*\}' option='[{,]-|^-[-A-Za-z0-9]*\{|^\{.*\}-'
    [[ "$1" =~ $expands ]] && [[ "$1" =~ $option ]]
}

# Return 0 if any word after the command name in WORDS is a denied option.
#   $1 denied long names   $2 permitted long names that are a prefix of a denied one
#   $3 denied short letters   $4 short letters that take a value
# Abbreviations count as the denied option (getopt_long accepts any unique
# prefix). A value-taking letter ends its cluster: -tx is `-t x`, not -t -x.
# "--" does not stop the scan: it may itself be an option's value, so what
# follows can still be an option.
_words_have_option() {
    local denied_longs="$1" permitted_longs=" $2 " denied_shorts="$3" valued_shorts="$4"
    local i j word name denied letter
    for ((i = 1; i < ${#WORDS[@]}; i++)); do
        word="${WORDS[$i]}"
        case "$word" in
            # Sort keys legitimately start with "-" (--sort -committerdate).
            --sort) i=$((i + 1)) ;;
            --?*)
                name="${word#--}"; name="${name%%=*}"
                [[ "$permitted_longs" == *" $name "* ]] && continue
                for denied in $denied_longs; do
                    [ -n "$name" ] && [[ "$denied" == "$name"* ]] && return 0
                done
                ;;
            --) ;;
            -?*)
                for ((j = 1; j < ${#word}; j++)); do
                    letter="${word:j:1}"
                    [[ "$denied_shorts" == *"$letter"* ]] && return 0
                    [[ "$valued_shorts" == *"$letter"* ]] && break
                done
                ;;
        esac
    done
    return 1
}

# fd -x/-X run a command per result. Accept them only when the wrapped command
# is itself read-only, as for find -exec. $1 is the raw segment.
_fd_exec_clauses_are_safe() {
    local seg="$1" i j total word letter first last
    # is_safe_segment below re-enters _split_words, so keep a private copy.
    local -a words=("${WORDS[@]}") starts=("${WORD_STARTS[@]}") ends=("${WORD_ENDS[@]}")
    total="${#words[@]}"
    for ((i = 1; i < total; i++)); do
        word="${words[$i]}"
        case "$word" in
            --exec|--exec-batch|-x|-X) ;;
            --exec=*|--exec-batch=*) return 1 ;;
            --*) continue ;;
            -?*)
                for ((j = 1; j < ${#word}; j++)); do
                    letter="${word:j:1}"
                    [[ "xX" == *"$letter"* ]] && return 1
                    [[ "dteEcjSoC" == *"$letter"* ]] && break
                done
                continue
                ;;
            *) continue ;;
        esac
        first=$((i + 1)); last=$first
        while [ "$last" -lt "$total" ] && [ "${words[$last]}" != ";" ]; do last=$((last + 1)); done
        [ "$last" -gt "$first" ] || return 1
        is_safe_segment "${seg:${starts[$first]}:${ends[$last-1]}-${starts[$first]}}" || return 1
        i=$last
    done
    return 0
}

# uniq's second operand is an output file.
_uniq_writes_file() {
    local i word operands=0
    for ((i = 1; i < ${#WORDS[@]}; i++)); do
        word="${WORDS[$i]}"
        case "$word" in
            --skip-fields|--skip-chars|--check-chars) i=$((i + 1)) ;;
            [\<\>]|[0-9][\<\>]) i=$((i + 1)) ;;
            [\<\>]*|[0-9][\<\>]*) ;;
            -|[!-]*) operands=$((operands + 1)) ;;
            --*) ;;
            -*[fsw]) i=$((i + 1)) ;;
        esac
    done
    [ "$operands" -gt 1 ]
}

# Option checks for the tools in is_safe_unix_read_tool_command that are not
# read-only for every flag. Variable values are deliberately not inspected
# here: `rg foo "$DIR"` is ordinary work, so an option smuggled through a
# variable is an accepted residual limitation.
_read_tool_options_are_safe() {
    local seg="$1" name="${1%%[[:space:]]*}"
    case "$name" in
        rg|fd|man|uniq|file|ss|apt-cache|printf) ;;
        *) return 0 ;;
    esac
    _split_words "$seg" || return 1
    case "$name" in
        rg) ! _words_have_option "pre hostname-bin" "" "" "" ;;
        fd) _fd_exec_clauses_are_safe "$seg" ;;
        man) ! _words_have_option "pager html config-file" "" "PHC" "LmMSseEprRT" ;;
        uniq) ! _uniq_writes_file ;;
        file) ! _words_have_option "compile" "" "C" "mFfPe" ;;
        ss) ! _words_have_option "kill diag" "" "KD" "fAFN" ;;
        apt-cache)
            [[ " ${WORDS[*]} " != *" gencaches "* ]] &&
                ! _words_have_option "option config-file" "" "oc" "sp"
            ;;
        # -v assigns a variable, and evaluates $(...) in an array subscript.
        printf) [[ "${WORDS[1]:-}" != -v* ]] ;;
    esac
}

# Index just past the unescaped delimiter $3 that closes the text starting at
# index $2 of $1. $4=1 means the text is a regex, where a delimiter inside
# [...] is literal. Returns 1 if it is not closed.
_skip_delimited() {
    local input="$1" i="$2" delim="$3" is_regex="$4"
    local n="${#1}" char in_bracket=0
    while [ "$i" -lt "$n" ]; do
        char="${input:i:1}"
        if [ "$in_bracket" = "1" ]; then
            [ "$char" = "]" ] && in_bracket=0
        elif [ "$char" = "\\" ]; then
            i=$((i + 1))
        elif [ "$char" = "$delim" ]; then
            SKIP_END=$((i + 1)); return 0
        elif [ "$is_regex" = "1" ] && [ "$char" = "[" ]; then
            in_bracket=1
            [ "${input:i+1:1}" = "^" ] && i=$((i + 1))
            [ "${input:i+1:1}" = "]" ] && i=$((i + 1))
        fi
        i=$((i + 1))
    done
    return 1
}

# Return 0 if sed script $1 has no e / w / W command and no e / w flag on s.
# Walks the grammar so letters inside a regex, a label or appended text are not
# mistaken for commands. Anything unrecognized is rejected.
_sed_script_is_safe() {
    local script="$1" n="${#1}" i=0 char delim newline=$'\n'
    while [ "$i" -lt "$n" ]; do
        char="${script:i:1}"
        case "$char" in
            [[:space:]]|';'|'{'|'}'|'!'|,|[0-9]|'$'|'~'|'+'|[=dDgGhHnNpPxzFlLqQ]) i=$((i + 1)) ;;
            /)
                _skip_delimited "$script" $((i + 1)) / 1 || return 1
                i=$SKIP_END
                while [[ "${script:i:1}" == [IM] ]]; do i=$((i + 1)); done
                ;;
            "\\")
                _skip_delimited "$script" $((i + 2)) "${script:i+1:1}" 1 || return 1
                i=$SKIP_END
                while [[ "${script:i:1}" == [IM] ]]; do i=$((i + 1)); done
                ;;
            s|y)
                delim="${script:i+1:1}"
                [ -n "$delim" ] || return 1
                if [ "$char" = s ]; then
                    _skip_delimited "$script" $((i + 2)) "$delim" 1 || return 1
                else
                    _skip_delimited "$script" $((i + 2)) "$delim" 0 || return 1
                fi
                _skip_delimited "$script" "$SKIP_END" "$delim" 0 || return 1
                i=$SKIP_END
                if [ "$char" = s ]; then
                    while [[ "${script:i:1}" == [gpiImM0-9] ]]; do i=$((i + 1)); done
                fi
                ;;
            # Text or file name (read only) up to an unescaped newline.
            a|i|c|r|R|'#')
                while [ "$i" -lt "$n" ] && [ "${script:i:1}" != "$newline" ]; do
                    [ "$char" != '#' ] && [ "${script:i:1}" = "\\" ] && i=$((i + 1))
                    i=$((i + 1))
                done
                ;;
            :|b|t|T|v)
                while [ "$i" -lt "$n" ] && [[ "${script:i:1}" != [\;$newline] ]]; do i=$((i + 1)); done
                ;;
            *) return 1 ;;
        esac
    done
    return 0
}

# Check the script operand(s) of a sed command held in WORDS.
_sed_scripts_are_safe() {
    local i word name operand="" has_operand=0 scripts="" has_scripts=0 newline=$'\n'
    for ((i = 1; i < ${#WORDS[@]}; i++)); do
        word="${WORDS[$i]}"
        case "$word" in
            --line-length) i=$((i + 1)) ;;
            --?*)
                name="${word#--}"; name="${name%%=*}"
                [[ expression == "$name"* ]] || continue
                has_scripts=1
                if [[ "$word" == *=* ]]; then
                    scripts+="${word#*=}$newline"
                else
                    i=$((i + 1)); scripts+="${WORDS[$i]:-}$newline"
                fi
                ;;
            -l) i=$((i + 1)) ;;
            -[!-]*)
                [[ "$word" == *e* ]] || continue
                has_scripts=1; word="${word#*e}"
                [ -n "$word" ] || { i=$((i + 1)); word="${WORDS[$i]:-}"; }
                scripts+="$word$newline"
                ;;
            -|--) ;;
            *) [ "$has_operand" = "1" ] || { operand="$word"; has_operand=1; } ;;
        esac
    done
    [ "$has_scripts" = "1" ] || scripts="$operand"
    _sed_script_is_safe "$scripts"
}

# Return 0 if awk program text $1 has no pipe to or from a command, no
# @load/@include/@indirect call, no system and no print redirect. Strings,
# comments and regexes are blanked first so /a|b/ and "|" are not misread.
_awk_program_is_safe() {
    local program="$1" n="${#1}" i=0 char code="" before rest
    local operand_end='([]A-Za-z0-9_$)"]|\+\+|--)$'
    local keyword_end='(^|[^A-Za-z0-9_])(print|printf|return|in|case|do|else|getline)$'
    local ambiguous_end='(\)|\+\+|--)$'
    while [ "$i" -lt "$n" ]; do
        char="${program:i:1}"
        case "$char" in
            '"')
                _skip_delimited "$program" $((i + 1)) '"' 0 || return 1
                code+='""'; i=$SKIP_END; continue
                ;;
            '#')
                while [ "$i" -lt "$n" ] && [ "${program:i:1}" != $'\n' ]; do i=$((i + 1)); done
                continue
                ;;
            "\\") [ "${program:i+1:1}" = $'\n' ] && { code+=" "; i=$((i + 2)); continue; } ;;
            /)
                before="${code%"${code##*[![:space:]]}"}"
                if [[ "$before" =~ $operand_end ]] && ! [[ "$before" =~ $keyword_end ]]; then
                    # After ")" or "++" this may be division or a regex. If the
                    # two readings could hide code from this scan, give up.
                    rest="${program:i+1}"; rest="${rest%%$'\n'*}"
                    if [[ "$before" =~ $ambiguous_end ]] && [[ "$rest" == */* ]] &&
                        [[ "${rest%%/*}" == *[\"\|\#]* ]]; then
                        return 1
                    fi
                else
                    _skip_delimited "$program" $((i + 1)) / 1 || return 1
                    # Some awks end the regex at a "/" inside [...]; reject when
                    # that reading would expose or hide other syntax.
                    rest="${program:i+1:SKIP_END-i-2}"
                    [[ "${rest//\\\//}" == */*[\"\|\#]* ]] && return 1
                    code+='R'; i=$SKIP_END; continue
                fi
                ;;
            '|')
                [ "${program:i+1:1}" = '|' ] || return 1
                code+='||'; i=$((i + 2)); continue
                ;;
            @) return 1 ;;
        esac
        code+="$char"; i=$((i + 1))
    done
    local system_word='(^|[^A-Za-z0-9_])system([^A-Za-z0-9_]|$)' redirect='print[^;}]*>'
    [[ "$code" =~ $system_word ]] && return 1
    while IFS= read -r rest; do
        [[ "$rest" =~ $redirect ]] && return 1
    done <<< "$code"
    return 0
}

# Check every word of an awk command in WORDS that could be program text.
_awk_programs_are_safe() {
    local i word
    for ((i = 1; i < ${#WORDS[@]}; i++)); do
        word="${WORDS[$i]}"
        case "$word" in
            -F|-v|--field-separator|--assign) i=$((i + 1)); continue ;;
            -e) continue ;;
            -e*) word="${word#-e}" ;;
            --source=*) word="${word#--source=}" ;;
            -*) continue ;;
        esac
        _awk_program_is_safe "$word" || return 1
    done
    return 0
}

# curl options that write their value to a file are fine when it is a standard
# stream (curl -D - URL is a common way to show headers).
_curl_writes_file() {
    local i j word name value letter denied
    for ((i = 1; i < ${#WORDS[@]}; i++)); do
        word="${WORDS[$i]}"; name=""; value="${WORDS[$i+1]:-}"
        case "$word" in
            --*=*) name="${word#--}"; name="${name%%=*}"; value="${word#*=}" ;;
            --?*) name="${word#--}" ;;
            -?*)
                for ((j = 1; j < ${#word}; j++)); do
                    letter="${word:j:1}"
                    case "$letter" in
                        D|c) name="dump-header" ;;
                        w) name="write-out" ;;
                        [AbCeEHhmPrtuUxyYz]) break ;;
                        *) continue ;;
                    esac
                    [ "$((j + 1))" -lt "${#word}" ] && value="${word:j+1}"
                    break
                done
                ;;
        esac
        [ -n "$name" ] || continue
        if [ "$name" = "write-out" ]; then
            [[ "$value" == *'%output{'* ]] && return 0
            continue
        fi
        for denied in dump-header cookie-jar trace trace-ascii stderr; do
            [[ "$denied" == "$name"* ]] || continue
            case "$value" in
                -|/dev/stdout|/dev/stderr|/dev/null) ;;
                *) return 0 ;;
            esac
        done
    done
    return 1
}

# A date operand that is not +FORMAT sets the clock. BSD date's -j never does.
_date_sets_clock() {
    local i word
    for ((i = 1; i < ${#WORDS[@]}; i++)); do
        case "${WORDS[$i]}" in -[!-]*j*|-j*) return 1 ;; esac
    done
    for ((i = 1; i < ${#WORDS[@]}; i++)); do
        word="${WORDS[$i]}"
        case "$word" in
            --date|--file|--reference|-d|-f|-r|-v|-z|-[!-dfrvzI]*[dfrvz]) i=$((i + 1)) ;;
            [\<\>]*|[0-9][\<\>]*|-*|+*) ;;
            *) return 0 ;;
        esac
    done
    return 1
}

# Names whose assignment changes which program later commands run, or what they
# load or trace to. Matched as exact names or documented families so ordinary
# names such as GIT_BRANCH or MY_PATH stay assignable.
_is_execution_variable() {
    case "$1" in
        PATH|IFS|ENV|BASH_ENV|BASH_FUNC_*|SHELLOPTS|BASHOPTS|CDPATH|HOME|SHELL|PROMPT_COMMAND|PS4) return 0 ;;
        XDG_CONFIG_HOME|LD_*|DYLD_*) return 0 ;;
        PAGER|MANPAGER|MANOPT|LESS|LESSOPEN|LESSCLOSE|EDITOR|VISUAL|BROWSER|SSH_ASKPASS) return 0 ;;
        GIT_DIR|GIT_WORK_TREE|GIT_INDEX_FILE|GIT_EXEC_PATH|GIT_CONFIG*|GIT_SSH*|GIT_EXTERNAL_DIFF) return 0 ;;
        GIT_PAGER|GIT_EDITOR|GIT_SEQUENCE_EDITOR|GIT_ASKPASS|GIT_PROXY_COMMAND|GIT_TEMPLATE_DIR|GIT_TRACE*) return 0 ;;
        GH_PAGER|GH_BROWSER|GH_EDITOR|GH_CONFIG_DIR|GH_HOST|GH_PATH) return 0 ;;
        NODE_OPTIONS|NODE_PATH|NPM_CONFIG_*|npm_config_*|PYTHON*|PERL5*|RUBY*) return 0 ;;
        RIPGREP_CONFIG_PATH|CURL_HOME|AWKPATH|AWKLIBPATH) return 0 ;;
    esac
    return 1
}

# Return 0 if the segment looks like a pure variable assignment with no command execution.
# Accepts: VAR=value, VAR="quoted string", VAR='quoted', VAR=__SUBSHELL_SAFE__
# Rejects: VAR=value cmd arg  (env-var prefix — unquoted space after the value)
_is_pure_assignment() {
    local seg="$1"
    printf '%s' "$seg" | grep -qE '^[A-Za-z_][A-Za-z0-9_]*=' || return 1
    _is_execution_variable "${seg%%=*}" && return 1
    local value="${seg#*=}" i char q=""
    for ((i = 0; i < ${#value}; i++)); do
        char="${value:i:1}"
        if [ "$q" = "'" ]; then [ "$char" = "'" ] && q=""; continue; fi
        if [ "$q" = '"' ]; then [ "$char" = '"' ] && q=""; continue; fi
        case "$char" in
            "'") q="'" ;;
            '"') q='"' ;;
            ' '|$'\t') return 1 ;;
        esac
    done
    return 0
}

# Return 0 if every $(...) in the input contains only read-only commands.
# Recursively calls is_safe_segment on the content of each subshell.
# Caveat (issue #200): _find_top_level_subshell_spans only emits spans when paren depth
# returns to 0; if an unknown quoting/escaping desync ever leaves depth > 0,
# _extract_subshell_contents emits nothing and this vacuously returns 0.
_subshells_are_safe() {
    local input="$1"
    printf '%s' "$input" | grep -qE '\$\(' || return 0
    local content norm_content seg
    while IFS= read -r content; do
        [ -z "$content" ] && continue
        norm_content=$(printf '%s' "$content" | \
            sed 's/\\|/__ESCAPED_PIPE__/g; s/[0-9]*>>\/dev\/null//g; s/[0-9]*>\/dev\/null//g; s/&>>\/dev\/null//g; s/&>\/dev\/null//g')
        while IFS= read -r seg; do
            seg=$(printf '%s' "$seg" | sed 's/__ESCAPED_PIPE__/\\|/g; s/^[[:space:]]*//; s/[[:space:]]*$//')
            [ -z "$seg" ] && continue
            is_safe_segment "$seg" || return 1
        done < <(split_shell_segments "$norm_content")
    done < <(_extract_subshell_contents "$input")
    return 0
}

is_safe_test_expression() {
    local expression="$1"
    has_unsupported_expansion "$expression" && return 1
    printf '%s' "$expression" | grep -qE '[;&|<>]' && return 1
    # -v evaluates $(...) in an array subscript, even a single-quoted one.
    if [[ "$expression" == *'['*'['* || "$expression" == test*'['* ]]; then
        local i
        _split_words "$expression" || return 1
        for ((i = 1; i < ${#WORDS[@]}; i++)); do
            [ "${WORDS[$i]}" = "-v" ] && [[ "${WORDS[$i+1]:-}" == *'['* ]] && return 1
        done
    fi
    printf '%s' "$expression" | grep -qE '^(test[[:space:]]+.+|\[[[:space:]].*[[:space:]]\])$'
}

# Return 0 if $1 is a `for VAR in WORD...` loop header. This shape executes
# nothing on its own — it only assigns VAR to each WORD, so there is no
# command to classify here; actual execution happens in the do/done body,
# which split_shell_segments already emits as separate segments and which
# is_safe_segment validates independently (recursively, via the do[[:space:]]*
# case below). Any $(...) already embedded in the WORD list was recursively
# validated and placeholder-stripped by the caller before this runs.
#
# Deliberately narrow to `for VAR in LIST`: C-style `for ((i=0;i<n;i++))`
# does not match (no " in "), which is correct — split_shell_segments has no
# concept of arithmetic-context `;`, so such a header would otherwise be
# mis-split into meaningless fragments. It falls through to the normal
# confirmation prompt instead of being silently misclassified.
is_safe_for_in_list() {
    local header='^for[[:space:]]+([A-Za-z_][A-Za-z0-9_]*)[[:space:]]+in[[:space:]]+.+$'
    [[ "$1" =~ $header ]] || return 1
    ! _is_execution_variable "${BASH_REMATCH[1]}"
}

# Return 0 if $1 is `dpkg` invoked with exactly one read-only query flag
# (-l/--list, -L/--listfiles, -s/--status, -S/--search) and no other flag.
# dpkg mixes read-only query modes with destructive install/remove/configure
# modes in the same command, so — unlike apt-cache, which has no mutating
# subcommand at all — this must be a narrow positive allow-shape rather than
# a blanket allow. Deliberately stricter than the git branch/tag read-only-
# mode pattern: only a single recognized flag token is accepted, so even
# combining two allowed flags (e.g. `dpkg -l -L pkg`) is rejected, not just
# combining an allowed flag with a mutating one.
is_safe_dpkg_query_command() {
    local seg="$1" stripped
    _has_variable_expansion "$seg" && return 1
    printf '%s' "$seg" | grep -qE '(^|[[:space:]])(-l|--list|-L|--listfiles|-s|--status|-S|--search)([[:space:]]|$)' || return 1
    stripped=$(printf '%s' "$seg" | sed -E 's/(^|[[:space:]])(-l|--list|-L|--listfiles|-s|--status|-S|--search)([[:space:]]|$)/\1\3/')
    printf '%s' "$stripped" | grep -qE '(^|[[:space:]])-' && return 1
    return 0
}

is_safe_git_read_command() {
    local seg
    # Checked on the raw, pre-normalization argument: normalize_git_directory_prefix
    # discards the "-C <dir>" operand entirely from its output, and
    # normalize_absolute_path_prefix discards the leading system-directory
    # path, so a variable reference hidden in either (e.g.
    # DIR='repo branch -D victim'; git -C $DIR diff) would otherwise be
    # invisible to this guard.
    _has_variable_expansion "$1" && return 1
    # Ordering invariant (#237/#244): normalize_absolute_path_prefix must run before
    # normalize_git_directory_prefix so `/usr/bin/git -C <dir> ...` becomes `git -C <dir> ...`
    # before `-C` is stripped.
    seg=$(normalize_git_directory_prefix "$(normalize_absolute_path_prefix "$1")")

    has_unsupported_expansion "$seg" && return 1
    # --output exclusion (and the branch/tag exclusion-then-allow checks below)
    # scan literal text for a dangerous flag; a variable reference can smuggle
    # that flag past them at execution time, so refuse to classify any git
    # segment referencing one as read-only.
    printf '%s' "$seg" | grep -qE '(^|[[:space:]])--output([=[:space:]]|$)' && return 1

    if printf '%s' "$seg" | grep -qE '^git[[:space:]]+(status|log|diff|show|describe|rev-parse|ls-files|ls-tree|cat-file|blame|shortlog|merge-base|stash|worktree|branch|remote|tag|reflog|config)([[:space:]]|$)'; then
        _split_words "$seg" || return 1
        _words_have_option "output ext-diff textconv filters" "text filter" "" "" && return 1
    fi

    printf '%s' "$seg" | grep -qE '^git[[:space:]]+(status|log|diff|show|describe|rev-parse|ls-files|ls-tree|cat-file|blame|shortlog|merge-base)([[:space:]]|$)' && return 0
    printf '%s' "$seg" | grep -qE '^git[[:space:]]+stash[[:space:]]+list([[:space:]]|$)' && return 0
    printf '%s' "$seg" | grep -qE '^git[[:space:]]+worktree[[:space:]]+list([[:space:]]|$)' && return 0

    [ "$seg" = "git branch" ] && return 0
    if printf '%s' "$seg" | grep -qE '^git[[:space:]]+branch[[:space:]]+'; then
        printf '%s' "$seg" | grep -qE '(^|[[:space:]])(-d|-D|-m|-M|-c|-C|--delete|--move|--copy|--edit-description|--set-upstream-to|--unset-upstream)([=[:space:]]|$)' && return 1
        _words_have_option "delete move copy force edit-description set-upstream-to unset-upstream" "" "dDmMcCfu" "" && return 1
        printf '%s' "$seg" | grep -qE '(^|[[:space:]])(--list|--show-current|--contains|--no-contains|--merged|--no-merged|-a|-r|-v|-vv)([=[:space:]]|$)' && return 0
        return 1
    fi

    printf '%s' "$seg" | grep -qE '^git[[:space:]]+remote([[:space:]]+-v)?[[:space:]]*$' && return 0
    printf '%s' "$seg" | grep -qE '^git[[:space:]]+remote[[:space:]]+(show|get-url)([[:space:]]|$)' && return 0

    [ "$seg" = "git tag" ] && return 0
    if printf '%s' "$seg" | grep -qE '^git[[:space:]]+tag[[:space:]]+'; then
        printf '%s' "$seg" | grep -qE '(^|[[:space:]])(-d|-a|-s|-u|-m|-F|-f|--delete|--annotate|--sign|--local-user|--message|--file|--force)([=[:space:]]|$)' && return 1
        _words_have_option "delete annotate sign local-user message file force" "" "dasumFf" "" && return 1
        printf '%s' "$seg" | grep -qE '(^|[[:space:]])(-l|-n|-v|--list|--contains|--no-contains|--points-at|--merged|--no-merged)([=[:space:]]|$)' && return 0
        return 1
    fi

    [ "$seg" = "git reflog" ] && return 0
    printf '%s' "$seg" | grep -qE '^git[[:space:]]+reflog[[:space:]]+(show|exists)([[:space:]]|$)' && return 0

    printf '%s' "$seg" | grep -qE '^git[[:space:]]+config[[:space:]]+(-l|--list|--get|--get-all|--get-regexp|--get-urlmatch)([=[:space:]]|$)' && return 0

    return 1
}

# git add / commit / fetch / checkout main / switch main in their narrow
# known-safe shapes: unlike tool:git_write (which requires one-time
# per-session user consent because it also covers push/checkout/branch/
# stash), these cannot affect anything outside the local repository — add
# only stages, commit only records local history, the accepted fetch shape
# only updates local remote-tracking refs, and checkout/switch to the fixed,
# non-force literal "main" target cannot discard uncommitted changes (git
# itself refuses without --force). Approved unconditionally, independent of
# session-approved state. Each branch is a positive allow-shape (not a
# denylist of dangerous flags), per docs/L0_concept/policy.md's
# allowlist-shape design principle.
is_safe_local_git_write_command() {
    local seg
    # See is_safe_git_read_command for why this must run on the raw,
    # pre-normalization argument.
    _has_variable_expansion "$1" && return 1
    # Ordering invariant (#237/#244): normalize_absolute_path_prefix must run before
    # normalize_git_directory_prefix so `/usr/bin/git -C <dir> ...` becomes `git -C <dir> ...`
    # before `-C` is stripped.
    seg=$(normalize_git_directory_prefix "$(normalize_absolute_path_prefix "$1")")

    has_unsupported_expansion "$seg" && return 1

    # git add: one or more explicit path arguments only. No flags at all
    # (blocks -A/--all/-p/-i/-u/-n/...) and no "." / "*" blanket-add tokens —
    # see docs/L0_concept/policy.md's "git add -A / git add . を使う" prohibition.
    if printf '%s' "$seg" | grep -qE '^git[[:space:]]+add(\s|$)'; then
        printf '%s' "$seg" | grep -qE '(^|[[:space:]])(-[^[:space:]]*|\.|\*)([[:space:]]|$)' && return 1
        printf '%s' "$seg" | grep -qE '^git[[:space:]]+add[[:space:]]+[^[:space:]]' && return 0
        return 1
    fi

    # git commit: exact "-m/--message <single quoted message>" shape only, no
    # other flag — excludes --amend (rewrites history), --no-verify/-n (skips
    # commit hooks such as secret scanning), -a/--all (implicit staging), and
    # any other combination.
    if printf '%s' "$seg" | grep -qE '^git[[:space:]]+commit(\s|$)'; then
        printf '%s' "$seg" | grep -qE '^git[[:space:]]+commit[[:space:]]+(-m|--message)[[:space:]]+"[^"]*"[[:space:]]*$' && return 0
        printf '%s' "$seg" | grep -qE "^git[[:space:]]+commit[[:space:]]+(-m|--message)[[:space:]]+'[^']*'[[:space:]]*\$" && return 0
        return 1
    fi

    # git fetch: bare, a single plain remote-name argument, or a remote name
    # plus a single branch-name argument. No refspec (":") and no flags —
    # in particular no force ("+") refspec, which could overwrite a local
    # branch non-fast-forward. Both tokens share the same safe character
    # class, which already excludes "+" and ":".
    if printf '%s' "$seg" | grep -qE '^git[[:space:]]+fetch(\s|$)'; then
        [ "$seg" = "git fetch" ] && return 0
        printf '%s' "$seg" | grep -qE '^git[[:space:]]+fetch[[:space:]]+[A-Za-z0-9][A-Za-z0-9._/-]*([[:space:]]+[A-Za-z0-9][A-Za-z0-9._/-]*)?[[:space:]]*$' && return 0
        return 1
    fi

    # git checkout main / git switch main: exact literal "main" target only,
    # no flags, no extra tokens. Mirrors check_session_approved()'s existing
    # (session-gated) checkout/switch allow-shape but narrows it to a single
    # named, non-force target so it can be granted unconditionally.
    if printf '%s' "$seg" | grep -qE '^git[[:space:]]+(checkout|switch)(\s|$)'; then
        printf '%s' "$seg" | grep -qE '^git[[:space:]]+(checkout|switch)[[:space:]]+main[[:space:]]*$' && return 0
        return 1
    fi

    return 1
}

split_shell_segments() {
    local input="$1" current="" quote="" char next prev
    local escaped=0 i
    for ((i = 0; i < ${#input}; i++)); do
        char="${input:i:1}"
        next="${input:i+1:1}"
        prev=""
        [ "$i" -gt 0 ] && prev="${input:i-1:1}"

        if [ "$quote" = "'" ]; then
            current+="$char"
            [ "$char" = "'" ] && quote=""
            continue
        fi
        if [ "$escaped" = "1" ]; then
            current+="$char"
            escaped=0
            continue
        fi
        if [ "$char" = "\\" ]; then
            current+="$char"
            escaped=1
            continue
        fi
        if [ "$quote" = '"' ]; then
            current+="$char"
            [ "$char" = '"' ] && quote=""
            continue
        fi
        if [ "$char" = "'" ] || [ "$char" = '"' ]; then
            quote="$char"
            current+="$char"
            continue
        fi

        case "$char" in
            $'\n'|';'|'|')
                printf '%s\n' "$current"
                current=""
                [ "$next" = "$char" ] && i=$((i + 1))
                ;;
            '&')
                # fd-duplication redirect (e.g. 2>&1, >&2, >&-): the '&' directly
                # follows a '>' and is followed by a bare fd number or '-', not a
                # filename. Real bash treats `>&word` as a file-write redirect
                # when word is NOT numeric/'-' (equivalent to `&>word`), so this
                # must stay narrow — only the fd-duplication shape is exempted
                # from background-operator treatment; `>&somefile` still falls
                # through to the else branch below and is correctly rejected.
                if [ "$prev" = '>' ] && [[ "${input:i+1}" =~ ^(-|[0-9]+)([[:space:]\;\&\|]|$) ]]; then
                    current+="$char"
                elif [ "$next" = '&' ]; then
                    printf '%s\n' "$current"
                    current=""
                    i=$((i + 1))
                else
                    printf '%s\n' "$current"
                    printf '%s\n' '__UNSUPPORTED_BACKGROUND_OPERATOR__'
                    current=""
                fi
                ;;
            *) current+="$char" ;;
        esac
    done
    printf '%s\n' "$current"
}

_hook_duration_ms() {
    if [ -z "$HOOK_START_TIME" ]; then
        HOOK_DURATION_MS="NA"
        return
    fi
    local now="$EPOCHREALTIME"
    local start_sec="${HOOK_START_TIME%.*}" start_usec="${HOOK_START_TIME#*.}"
    local now_sec="${now%.*}" now_usec="${now#*.}"
    # Right-pad to 6 digits so a short fractional part (e.g. leading-zero
    # microseconds bash prints without them) doesn't shrink the magnitude.
    start_usec="${start_usec}000000"
    start_usec="${start_usec:0:6}"
    now_usec="${now_usec}000000"
    now_usec="${now_usec:0:6}"
    # 10# forces base-10 so a leading-zero usec segment (e.g. "007123") isn't
    # parsed as an invalid octal literal.
    local start_us=$((10#$start_sec * 1000000 + 10#$start_usec))
    local now_us=$((10#$now_sec * 1000000 + 10#$now_usec))
    HOOK_DURATION_MS=$(( (now_us - start_us) / 1000 ))
}

log_decision() {
    local result="$1" tool="$2" detail="${3:-}"
    # Only blocked decisions are logged (issue #485); approved / user_prompt
    # are not recorded.
    [ "$result" = "blocked" ] || return 0
    mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null || return 0
    local single_line
    single_line=$(printf '%s' "$detail" | tr '\n' ' ')
    _hook_duration_ms
    printf '[%s] agent=%s session=%s result=%-12s tool=%-10s duration_ms=%-6s %s\n' \
        "$(date '+%Y-%m-%d %H:%M:%S')" "$AGENT" "$LOG_SESSION_ID" \
        "$result" "$tool" "$HOOK_DURATION_MS" "$single_line" >> "$LOG_FILE" || true
}

emit_approval() {
    if is_codex_invocation; then
        if [ "$hook_event_name" = "PermissionRequest" ]; then
            cat <<'EOF'
{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}
EOF
        else
            # Codex only honors auto-approval at PermissionRequest. A stale
            # PreToolUse registration must fall back to Codex's normal policy.
            echo '{}'
        fi
    else
        echo '{"decision": "approve"}'
    fi
}

# Claude Code treats empty stdout as "hook has no opinion, use the normal
# permission flow". Codex uses a valid neutral JSON object for both
# PreToolUse compatibility and PermissionRequest prompt fallback. `{}` carries
# no decision, so Codex continues with its normal permission flow. Claude's
# behavior is unchanged (still no output).
emit_fallback() {
    if is_codex_invocation; then
        if [ "$hook_event_name" = "PermissionRequest" ]; then
            local notifier="${HOOK_INVOKED_PATH%/*}/notify-slack.sh"
            if [ -f "$notifier" ]; then
                bash "$notifier" <<< "$payload" >/dev/null 2>&1 || true
            fi
        fi
        echo '{}'
    fi
    return 0
}

is_session_approved_file() {
    local path="$1"
    [ -f "$SESSION_APPROVED_FILE" ] || return 1
    while IFS= read -r line; do
        case "$line" in
            ''|\#*) continue ;;
            file:*)
                local approved="${line#file:}"
                local norm_path norm_approved
                norm_path=$(realpath -m "$path" 2>/dev/null || printf '%s' "$path")
                norm_approved=$(realpath -m "$approved" 2>/dev/null || printf '%s' "$approved")
                [ "$norm_path" = "$norm_approved" ] && return 0
                ;;
        esac
    done < "$SESSION_APPROVED_FILE"
    return 1
}

# Invariant: Bash Step 1 (session-approved fast path) runs BEFORE approval_safety_destructive_reason.
# This is safe only because tool:git_write excludes all destructive git ops via the shared
# approval_safety_is_force_* predicates (plus reset --hard, clean, stash drop, non-ff pull),
# so destructive commands always fall through to the destructive block guard.
check_session_approved() {
    local seg
    seg=$(normalize_git_directory_prefix "$1")
    [ -f "$SESSION_APPROVED_FILE" ] || return 1
    # These options name a program to run on either end of the transport, which
    # a grant for ordinary git writes does not cover.
    if printf '%s' "$seg" | grep -qE '^git[[:space:]]+(fetch|pull|push)(\s|$)'; then
        _split_words "$seg" || return 1
        _words_have_option "upload-pack receive-pack exec" "" "" "" && return 1
    fi
    while IFS= read -r category; do
        case "$category" in
            ''|\#*) continue ;;
            tool:git_write)
                printf '%s' "$seg" | grep -qE '^git[[:space:]]+add(\s|$)' && return 0
                printf '%s' "$seg" | grep -qE '^git[[:space:]]+commit(\s|$)' && return 0
                printf '%s' "$seg" | grep -qE '^git[[:space:]]+merge(\s|$)' && return 0
                printf '%s' "$seg" | grep -qE '^git[[:space:]]+fetch(\s|$)' && return 0
                if printf '%s' "$seg" | grep -qE '^git[[:space:]]+pull(\s|$)'; then
                    if printf '%s' "$seg" | grep -qE '(^|[[:space:]])--ff-only([[:space:]]|$)' \
                        && ! printf '%s' "$seg" | grep -qE '(^|[[:space:]])(--no-ff|--rebase|-r|--force|-f)([=[:space:]]|$)'; then
                        return 0
                    fi
                fi
                printf '%s' "$seg" | grep -qE '^git[[:space:]]+stash([[:space:]]+(push|pop|apply)(\s|$)|[[:space:]]*$)' && return 0
                if printf '%s' "$seg" | grep -qE '^git[[:space:]]+push(\s|$)'; then
                    approval_safety_is_force_push "$seg" || return 0
                fi
                if printf '%s' "$seg" | grep -qE '^git[[:space:]]+(checkout|switch)(\s|$)'; then
                    if ! printf '%s' "$seg" | grep -qE '([[:space:]]--([[:space:]]|$)|^git[[:space:]]+(checkout|switch)[[:space:]]+\.)' \
                        && ! approval_safety_is_force_checkout "$seg"; then
                        return 0
                    fi
                fi
                if printf '%s' "$seg" | grep -qE '^git[[:space:]]+branch(\s|$)'; then
                    approval_safety_is_force_branch_delete "$seg" || return 0
                fi
                ;;
            # Scoped to numeric <N> to limit prompt-injection blast radius on untrusted issue/PR
            # bodies; empty/non-numeric <N> fails closed. `create` has no target number yet, and
            # `gh pr checkout` intentionally matches numeric PR numbers only (rejects branch/URL)
            # as a safety narrowing (issue #297).
            tool:gh_issue_write:*)
                local gh_issue_n="${category#tool:gh_issue_write:}"
                case "$gh_issue_n" in
                    ''|*[!0-9]*) continue ;;
                esac
                printf '%s' "$seg" | grep -qE '^gh[[:space:]]+issue[[:space:]]+create(\s|$)' && return 0
                printf '%s' "$seg" | grep -qE "^gh[[:space:]]+issue[[:space:]]+(edit|close|delete|comment|reopen)[[:space:]]+${gh_issue_n}(\s|\$)" && return 0
                ;;
            tool:gh_pr_write:*)
                local gh_pr_n="${category#tool:gh_pr_write:}"
                case "$gh_pr_n" in
                    ''|*[!0-9]*) continue ;;
                esac
                printf '%s' "$seg" | grep -qE '^gh[[:space:]]+pr[[:space:]]+create(\s|$)' && return 0
                printf '%s' "$seg" | grep -qE "^gh[[:space:]]+pr[[:space:]]+(edit|close|comment|reopen|ready|review|checkout|merge)[[:space:]]+${gh_pr_n}(\s|\$)" && return 0
                ;;
            # Un-numbered bare category because `gh label create` operates on labels and has no
            # existing target resource number (issue #301).
            tool:gh_label_write)
                printf '%s' "$seg" | grep -qE '^gh[[:space:]]+label[[:space:]]+create(\s|$)' && return 0
                ;;
        esac
    done < "$SESSION_APPROVED_FILE"
    return 1
}

detect_working_repo_root() {
    git -C "$PWD" rev-parse --show-toplevel 2>/dev/null
}

is_in_working_repo() {
    local path="$1"
    local repo_root
    repo_root=$(detect_working_repo_root) || return 1
    local norm_path norm_root
    norm_path=$(realpath -m "$path" 2>/dev/null || printf '%s' "$path")
    norm_root=$(realpath -m "$repo_root" 2>/dev/null || printf '%s' "$repo_root")
    case "$norm_path" in
        "$norm_root"/*) return 0 ;;
        *) return 1 ;;
    esac
}

# .git and agent settings take effect immediately and outlive the work branch
# (.git/hooks and hook registrations even run programs), so discarding the
# branch does not undo a write to them. Checked both as written and with
# symlinks resolved; case-insensitively because .GIT is .git on macOS.
is_protected_config_path() {
    local path="$1" candidate
    case "$path" in /*) ;; *) path="${PWD}/${path}" ;; esac
    for candidate in "$(realpath -ms "$path" 2>/dev/null || printf '%s' "$path")" \
        "$(realpath -m "$path" 2>/dev/null || printf '%s' "$path")"; do
        printf '%s' "$candidate" | grep -qiE '(/\.git(/|$)|/\.claude/settings(\.local)?\.json$|/\.codex/(hooks\.json|config\.toml)$|/\.mcp\.json$)' && return 0
    done
    return 1
}

# A recursive delete of the agent directory itself takes the settings with it.
_is_agent_settings_dir() {
    local dir="${1%/}"
    case "${dir##*/}" in
        .claude) [ -e "$dir/settings.json" ] || [ -e "$dir/settings.local.json" ] ;;
        .codex) [ -e "$dir/hooks.json" ] || [ -e "$dir/config.toml" ] ;;
        *) return 1 ;;
    esac
}

# Return 0 if an apply_patch payload ($1) touches a protected path that has no
# explicit file: grant.
_patch_touches_protected_config() {
    local path
    while IFS= read -r path; do
        is_protected_config_path "$path" || continue
        [ "$SESSION_ID_IS_FALLBACK" = "0" ] && is_session_approved_file "$path" && continue
        return 0
    done < <(printf '%s' "$1" | jq -r '.tool_input | .. | strings' |
        sed -nE 's/^[[:space:]]*\*\*\* (Add File|Update File|Delete File|Move to):[[:space:]]*//p' |
        sed 's/[[:space:]]*$//')
    return 1
}

# Best-effort safety net (callers ignore failure via `|| true` so git/disk errors never block
# normal editing). On main or detached HEAD no WIP recovery point is created.
do_wip_commit() {
    local detail="${1:-write}"
    local repo_root branch
    repo_root=$(detect_working_repo_root) || return 1
    # Never stage or commit on main or when HEAD is not a named branch.
    branch=$(git -C "$repo_root" symbolic-ref --quiet --short HEAD 2>/dev/null) || return 0
    [ "$branch" != "main" ] || return 0
    git -C "$repo_root" status --porcelain 2>/dev/null | grep -q . || return 0
    git -C "$repo_root" add -A >/dev/null 2>&1 &&
        git -C "$repo_root" commit --no-verify \
            -m "wip: $(date '+%Y-%m-%d %H:%M:%S') before $detail" >/dev/null 2>&1
}

is_rm_rf_on_working_repo_path() {
    local cmd="$1"
    printf '%s' "$cmd" | grep -qE '^rm[[:space:]]+-[a-zA-Z]*r[a-zA-Z]*f[a-zA-Z]*[[:space:]]+\S' || \
        printf '%s' "$cmd" | grep -qE '^rm[[:space:]]+-[a-zA-Z]*f[a-zA-Z]*r[a-zA-Z]*[[:space:]]+\S' || return 1
    local path
    path=$(printf '%s' "$cmd" | sed 's/^rm[[:space:]]*-[a-zA-Z]*[[:space:]]*//')
    case "$path" in
        ''|*' '*|*$'\t'*|*'$'*|*';'*|*'|'*|*'&'*|*'>'*|*'<'*|*'`'*|*'*'*|*'?'*) return 1 ;;
    esac
    local abs_path
    case "$path" in
        /*) abs_path="$path" ;;
        ./*) abs_path="${PWD}/${path#./}" ;;
        *) abs_path="${PWD}/${path}" ;;
    esac
    is_protected_config_path "$abs_path" && return 1
    _is_agent_settings_dir "$abs_path" && return 1
    local repo_root norm_abs norm_root
    repo_root=$(detect_working_repo_root) || return 1
    norm_abs=$(realpath -m "$abs_path" 2>/dev/null || printf '%s' "$abs_path")
    norm_root=$(realpath -m "$repo_root" 2>/dev/null || printf '%s' "$repo_root")
    # Exclude repo root and .git so working-repo rm approval cannot destroy the repo/WIP safety net.
    [ "$norm_abs" = "$norm_root" ] && return 1
    case "$norm_abs" in
        "$norm_root/.git"|"$norm_root/.git/"*) return 1 ;;
    esac
    case "$norm_abs" in
        "$norm_root"/*) return 0 ;;
        *) return 1 ;;
    esac
}

# Paths that must never be auto-approved for rm, even when they would
# otherwise match a safe rm target category. The session's own
# session-approved file is a security-control state file, not disposable or
# WIP-commit-recoverable data — deleting it without a real human
# confirmation lets an agent silently reset the Write scope-expansion
# guard's baseline (see the guard in the Write tool handler below). Add
# future per-session control/state files here rather than special-casing
# them inside is_rm_f_on_safe_literal_path.
is_rm_protected_path() {
    local path="$1"
    is_session_approved_path "$path" && return 0
    is_session_marker_path "$path" && return 0
    is_protected_config_path "$path" && return 0
    return 1
}

# rm [-f] <literal-path>: approve when the path has no variable expansion,
# quoting, glob, or extra arguments, is not a protected path (see
# is_rm_protected_path), and resolves to a path inside the working repo.
# This is the counterpart to Write's is_session_approved_path handling
# (commands/work.md G-0) for callers that must use Bash: the agent resolves
# the runtime value via a separate read-only step first, then embeds the
# literal result here — the hook never expands or executes anything to
# decide (issue #248).
is_rm_f_on_safe_literal_path() {
    local cmd="$1"
    printf '%s' "$cmd" | grep -qE '^rm([[:space:]]+-f)?[[:space:]]+[^[:space:]]+$' || return 1
    local path
    path=$(printf '%s' "$cmd" | sed -E 's/^rm([[:space:]]+-f)?[[:space:]]+//')
    case "$path" in
        ''|-*|*' '*|*$'\t'*|*'$'*|*';'*|*'|'*|*'&'*|*'>'*|*'<'*|*'`'*|*'*'*|*'?'*|*"'"*|*'"'*) return 1 ;;
    esac
    is_rm_protected_path "$path" && return 1
    is_in_working_repo "$path" || return 1
    local repo_root norm_path norm_root
    repo_root=$(detect_working_repo_root) || return 1
    norm_path=$(realpath -m "$path" 2>/dev/null || printf '%s' "$path")
    norm_root=$(realpath -m "$repo_root" 2>/dev/null || printf '%s' "$repo_root")
    # Exclude repo root and .git so working-repo rm approval cannot destroy the repo/WIP safety net.
    [ "$norm_path" = "$norm_root" ] && return 1
    case "$norm_path" in
        "$norm_root/.git"|"$norm_root/.git/"*) return 1 ;;
    esac
    return 0
}

# Approve only the soft reset used by /git-commit to squash the WIP commits
# created by this hook's working-repository defense. The command shape alone
# is not sufficient: verify the current first-parent history so that the
# target is exactly the first non-WIP commit before HEAD's WIP range.
is_wip_squash_soft_reset() {
    local cmd="$1"
    local target repo_root resolved_target commit subject expected_target=""

    printf '%s' "$cmd" | grep -qE '^git[[:space:]]+reset[[:space:]]+--soft[[:space:]]+[0-9a-fA-F]{40}([0-9a-fA-F]{24})?$' || return 1
    target=$(printf '%s' "$cmd" | awk '{print $4}')
    repo_root=$(detect_working_repo_root) || return 1
    resolved_target=$(git -C "$repo_root" rev-parse --verify "${target}^{commit}" 2>/dev/null) || return 1

    while IFS= read -r commit; do
        subject=$(git -C "$repo_root" log -1 --format='%s' "$commit" 2>/dev/null) || return 1
        case "$subject" in
            wip:*) ;;
            *)
                expected_target="$commit"
                break
                ;;
        esac
    done < <(git -C "$repo_root" rev-list --first-parent HEAD 2>/dev/null)

    [ -n "$expected_target" ] && [ "$resolved_target" = "$expected_target" ]
}

# Each is_safe_<name>_command function below is a self-contained allow-shape
# predicate: it checks the command-name prefix itself, so calling it on a
# segment that belongs to a different command family simply returns 1 (no
# match) rather than raising an error. is_safe_segment (dispatcher, below)
# therefore calls them as a flat, order-independent sequence — the command-
# name prefixes are mutually exclusive, so which one "claims" a given segment
# is never ambiguous. This also makes each function independently callable
# (and independently reportable) for hooks/auto-approve-readonly.sh --explain
# without touching the allow-shape logic itself (issue #283).

# tee writes to files — block unconditionally regardless of future allowlist additions
is_blocked_tee_command() {
    printf '%s' "$1" | grep -qE '^tee(\s|$)'
}

is_safe_gh_command() {
    local seg="$1"
    printf '%s' "$seg" | grep -qE '^gh[[:space:]]+(issue|pr|label|repo|release|run|workflow)[[:space:]]+(list|view|status)(\s|$)' && return 0
    printf '%s' "$seg" | grep -qE '^gh[[:space:]]+pr[[:space:]]+checks(\s|$)' && return 0
    printf '%s' "$seg" | grep -qE '^gh[[:space:]]+auth[[:space:]]+status(\s|$)' && return 0
    if printf '%s' "$seg" | grep -qE '^gh[[:space:]]+api(\s|$)'; then
        # A variable reference can smuggle -X/-f/-F/etc past this exclusion scan.
        _has_variable_expansion "$seg" && return 1
        # -X/-f/-F accept an attached value with no separator (e.g. -XPOST, -fkey=value)
        printf '%s' "$seg" | grep -qE '(^|[[:space:]])(-X[^[:space:]]*|-f[^[:space:]]*|-F[^[:space:]]*|--method([=[:space:]]|$)|--field([=[:space:]]|$)|--raw-field([=[:space:]]|$)|--input([=[:space:]]|$))' && return 1
        _split_words "$seg" || return 1
        _words_have_option "method field raw-field input" "" "XfF" "Hqtp" && return 1
        return 0
    fi
    return 1
}

is_safe_cd_command() {
    printf '%s' "$1" | grep -qE '^cd(\s|$)'
}

# Standard read-only Unix tools (prefer fd over find). Most are safe
# regardless of arguments/flags (see _has_variable_expansion's docstring), so
# normalizing a known-safe absolute-path prefix here needs no additional
# variable-expansion guard; the few that are not are checked by
# _read_tool_options_are_safe.
is_safe_unix_read_tool_command() {
    local seg
    seg=$(normalize_absolute_path_prefix "$1")
    printf '%s' "$seg" | grep -qE '^(ls|ll|la|cat|head|tail|grep|egrep|fgrep|rg|fd|wc|uniq|cut|tr|echo|printf|pwd|which|type|du|df|stat|file|basename|dirname|uname|whoami|id|groups|ps|pgrep|jq|column|nl|sha256sum|strings|readlink|ss|apt-cache|desktop-file-validate|man|diff|sleep)(\s|$)' || return 1
    _read_tool_options_are_safe "$seg"
}

is_safe_find_command() {
    local seg="$1"
    printf '%s' "$seg" | grep -qE '^find(\s|$)' || return 1
    # A variable reference can smuggle -delete/-exec/etc past this exclusion scan.
    _has_variable_expansion "$seg" && return 1
    # -delete/-fls/-fprint* mutate or write files directly and don't wrap
    # a command — always reject, no recursive validation applies.
    local i
    _split_words "$seg" || return 1
    for ((i = 1; i < ${#WORDS[@]}; i++)); do
        case "${WORDS[$i]}" in
            -delete|-fls|-fprint|-fprint0|-fprintf) return 1 ;;
            # A quoted spelling would be missed by the clause parser below.
            -exec|-execdir|-ok|-okdir)
                [ "${seg:${WORD_STARTS[$i]}:${WORD_ENDS[$i]}-${WORD_STARTS[$i]}}" = "${WORDS[$i]}" ] || return 1
                ;;
        esac
    done
    # -exec/-execdir/-ok/-okdir wrap an arbitrary command; validate each
    # clause's wrapped command recursively instead of rejecting outright
    # (see _find_exec_clauses_are_safe).
    if printf '%s' "$seg" | grep -qE '(^|[[:space:]])-(exec|execdir|ok|okdir)([[:space:]]|$)'; then
        _find_exec_clauses_are_safe "$seg" && return 0
        return 1
    fi
    return 0
}

is_safe_xargs_command() {
    local seg="$1" xargs_rest xargs_cmd
    printf '%s' "$seg" | grep -qE '^xargs(\s|$)' || return 1
    # A variable reference can smuggle a dangerous xargs option or the
    # wrapped command itself past this scan.
    _has_variable_expansion "$seg" && return 1
    xargs_rest=$(printf '%s' "$seg" | sed -E 's/^xargs[[:space:]]*//')
    xargs_cmd=$(_xargs_wrapped_command "$xargs_rest") || return 1
    is_safe_segment "$xargs_cmd"
}

is_safe_sed_command() {
    local seg="$1"
    printf '%s' "$seg" | grep -qE '^sed(\s|$)' || return 1
    # A variable reference can smuggle -i/e/w past this exclusion scan.
    _has_variable_expansion "$seg" && return 1
    printf '%s' "$seg" | grep -qE '(^|[[:space:]])(-i|--in-place)([^[:space:]]*|$)' && return 1
    printf '%s' "$seg" | grep -qE "(^|[^[:alnum:]_-])([0-9,$]+)?[ew]([[:space:]]|['\"]|$)" && return 1
    _split_words "$seg" || return 1
    # -f runs a script file whose content this scan cannot see.
    _words_have_option "in-place file" "" "if" "el" && return 1
    _sed_scripts_are_safe
}

is_safe_sort_command() {
    local seg="$1"
    printf '%s' "$seg" | grep -qE '^sort(\s|$)' || return 1
    # A variable reference can smuggle -o/--output past this exclusion scan.
    _has_variable_expansion "$seg" && return 1
    printf '%s' "$seg" | grep -qE '(^|[[:space:]])(-o|--output)([=[:space:]]|$)' && return 1
    _split_words "$seg" || return 1
    ! _words_have_option "output compress-program" "" "o" "kStT"
}

is_safe_yq_command() {
    local seg="$1"
    printf '%s' "$seg" | grep -qE '^yq(\s|$)' || return 1
    # A variable reference can smuggle -i/--inplace past this exclusion scan.
    _has_variable_expansion "$seg" && return 1
    printf '%s' "$seg" | grep -qE '(^|[[:space:]])(-i|--inplace)([=[:space:]]|$)' && return 1
    printf '%s' "$seg" | grep -qE '(^|[^[:alnum:]_])system[[:space:]]*\(' && return 1
    _split_words "$seg" || return 1
    ! _words_have_option "inplace in-place split-exp split-exp-file" "" "is" "oIpf"
}

is_safe_awk_command() {
    local seg="$1"
    printf '%s' "$seg" | grep -qE '^awk(\s|$)' || return 1
    # Quote-tracked, so an awk script's single-quoted $1-style field refs
    # are not flagged — only a genuinely unquoted $ outside the script
    # rejects. A variable reference could otherwise smuggle system()/
    # getline past this exclusion scan.
    _has_variable_expansion "$seg" && return 1
    printf '%s' "$seg" | grep -qE 'system[[:space:]]*\(' && return 1
    printf '%s' "$seg" | grep -qE '\|[[:space:]]*getline([[:space:](;}]|$)' && return 1
    # awk's own print/printf output-redirect operator (e.g. print $1 >
    # "file", printf "%s" >> "file") writes files independently of the
    # shell-level write-redirect check above, which only sees the
    # single-quoted script as opaque text. Reject the whole segment if a
    # '>' appears anywhere after a print/printf keyword — deliberately
    # coarse (it also catches a literal '>' inside a print argument
    # string, e.g. print "a>b") since a false prompt-fallback here is
    # harmless but a missed file write is not.
    printf '%s' "$seg" | grep -qE '\b(print|printf)\b.*>' && return 1
    _split_words "$seg" || return 1
    # Program files, extensions and profile/dump outputs are opaque or write.
    _words_have_option "file exec include load pretty-print dump-variables profile" "" "fEilodpW" "Fve" && return 1
    _awk_programs_are_safe
}

# Only with a variable name: a bare printenv prints every value (issue #692).
is_safe_printenv_command() {
    printf '%s' "$1" | grep -qE '^printenv([[:space:]]+(-0|--null))*[[:space:]]+[A-Za-z_]'
}

is_safe_date_command() {
    local seg="$1"
    printf '%s' "$seg" | grep -qE '^date(\s|$)' || return 1
    # A variable reference can smuggle -s/--set past this exclusion scan.
    _has_variable_expansion "$seg" && return 1
    printf '%s' "$seg" | grep -qE '(^|[[:space:]])(-s|--set)([=[:space:]]|$)' && return 1
    _split_words "$seg" || return 1
    _words_have_option "set" "" "s" "dfrvzI" && return 1
    ! _date_sets_clock
}

is_safe_hostname_command() {
    printf '%s' "$1" | grep -qE '^hostname[[:space:]]*$'
}

# journalctl — read-only log query; exclude maintenance/mutating operations
is_safe_journalctl_command() {
    local seg="$1"
    printf '%s' "$seg" | grep -qE '^journalctl(\s|$)' || return 1
    # A variable reference can smuggle --vacuum-*/--rotate/etc past this exclusion scan.
    _has_variable_expansion "$seg" && return 1
    printf '%s' "$seg" | grep -qE '(^|[[:space:]])(--vacuum-size|--vacuum-time|--vacuum-files|--rotate|--flush|--sync|--relinquish-var|--smart-relinquish-var|--setup-keys|--update-catalog|--force)([=[:space:]]|$)' && return 1
    _split_words "$seg" || return 1
    ! _words_have_option "vacuum-size vacuum-time vacuum-files rotate flush sync relinquish-var smart-relinquish-var setup-keys update-catalog force cursor-file" "cursor" "" ""
}

# gsettings — allow read-only introspection subcommands only
is_safe_gsettings_command() {
    printf '%s' "$1" | grep -qE '^gsettings[[:space:]]+(get|list-schemas|list-relocatable-schemas|list-keys|list-children|list-recursively|range|describe|writable)(\s|$)'
}

# gnome-extensions — allow read-only introspection subcommands only
is_safe_gnome_extensions_command() {
    printf '%s' "$1" | grep -qE '^gnome-extensions[[:space:]]+(info|list)(\s|$)'
}

# gdbus — allow read-only introspection subcommand only; call/emit/wait/
# monitor can invoke arbitrary D-Bus methods with unknowable side effects
is_safe_gdbus_command() {
    printf '%s' "$1" | grep -qE '^gdbus[[:space:]]+introspect(\s|$)'
}

# dpkg — allow read-only query flags only (see is_safe_dpkg_query_command)
is_safe_dpkg_command() {
    printf '%s' "$1" | grep -qE '^dpkg(\s|$)' || return 1
    is_safe_dpkg_query_command "$1"
}

# gresource — allow read-only introspection subcommands only; compile
# writes a binary resource bundle to disk and must remain excluded
is_safe_gresource_command() {
    printf '%s' "$1" | grep -qE '^gresource[[:space:]]+(list|list-sections)(\s|$)'
}

# tmux — allow read-only introspection subcommands only; send-keys can
# inject input into another pane/session and kill-* can terminate them
is_safe_tmux_command() {
    printf '%s' "$1" | grep -qE '^tmux[[:space:]]+(display-message|list-windows|list-sessions|list-panes|show-options)(\s|$)' || return 1
    local i
    _split_words "$1" || return 1
    for ((i = 1; i < ${#WORDS[@]}; i++)); do
        # #(...) in a format runs a shell command; a trailing ";" chains
        # another tmux command such as run-shell.
        [[ "${WORDS[$i]}" == *'#('* || "${WORDS[$i]}" == *';' ]] && return 1
    done
    return 0
}

# Runtime version / help-only invocations
is_safe_runtime_version_command() {
    local seg="$1"
    printf '%s' "$seg" | grep -qE '^(node|npm|npx|ruby|gh)[[:space:]]+(--version|-v)[[:space:]]*$' && return 0
    printf '%s' "$seg" | grep -qE '^(python3?|pip3?|cargo|rustc)[[:space:]]+(--version|-V)[[:space:]]*$' && return 0
    printf '%s' "$seg" | grep -qE '^go[[:space:]]+version[[:space:]]*$' && return 0
    printf '%s' "$seg" | grep -qE '^(bash|zsh)[[:space:]]+--version[[:space:]]*$' && return 0
    printf '%s' "$seg" | grep -qE '^codex[[:space:]]+(--version|--help|-h)[[:space:]]*$' && return 0
    return 1
}

# bash -n / node --check: an allowlist of exactly "<cmd> <flag> <file>" with
# no other tokens, rather than a denylist of dangerous flags. node in
# particular treats -/_ as interchangeable in long option names and can
# preload modules via --experimental-config-file, so any denylist of
# specific flag spellings is provably incomplete; only the single-argument
# shape is safe to auto-approve.
# A variable reference — quoted or not — is opaque here: unquoted, bash
# word-splits it into an arbitrary number of argv entries at execution
# time; quoted, its resolved value can still itself start with "-" and
# be parsed as a flag despite the leading-non-dash literal-text check
# below. Either way it can defeat the single-argument shape these two
# patterns require, so reject rather than trust the literal-text token.
is_safe_bash_syntax_check_command() {
    local seg="$1"
    _has_variable_expansion "$seg" && return 1
    printf '%s' "$seg" | grep -qE '^bash[[:space:]]+-n[[:space:]]+[^-[:space:]][^[:space:]]*[[:space:]]*$'
}

is_safe_node_syntax_check_command() {
    local seg="$1"
    _has_variable_expansion "$seg" && return 1
    printf '%s' "$seg" | grep -qE '^node[[:space:]]+(--check|-c)[[:space:]]+[^-[:space:]][^[:space:]]*[[:space:]]*$'
}

# command -v <name>: read-only path/function/alias lookup, equivalent
# to `type`. Same single-argument shape rationale as bash -n / node
# --check above — a variable reference could otherwise smuggle extra
# tokens or a leading-dash flag past a literal-text check.
is_safe_command_v_command() {
    local seg="$1"
    _has_variable_expansion "$seg" && return 1
    printf '%s' "$seg" | grep -qE '^command[[:space:]]+-v[[:space:]]+[^-[:space:]][^[:space:]]*[[:space:]]*$'
}

# kill -0 <pid...>: signal 0 sends no actual signal — it only tests
# whether the process exists and is signalable — so this is a read-only
# liveness check, not a mutation. Deliberately narrow: only digit-only
# PIDs (no leading '-', which would target a process GROUP instead) and
# no other signal/flag are accepted; any other `kill` invocation falls
# through to the normal prompt.
is_safe_kill_probe_command() {
    local seg="$1"
    printf '%s' "$seg" | grep -qE '^kill(\s|$)' || return 1
    _has_variable_expansion "$seg" && return 1
    printf '%s' "$seg" | grep -qE '^kill[[:space:]]+-0([[:space:]]+[0-9]+)+[[:space:]]*$'
}

# mkdir -p restricted to the session tmp directory (or a descendant of
# it): this repo's own documented convention for AI-agent scratch files
# (see AGENTS.md "一時ファイルの作成"). Only the exact `-p <single-path>`
# shape is accepted — no other flags, no multiple paths — and the target
# must resolve under SESSION_TMP_DIR, mirroring the Write/Edit tool's
# existing is_session_tmp_file check.
is_safe_mkdir_session_tmp_command() {
    local seg="$1" mk_path
    printf '%s' "$seg" | grep -qE '^mkdir(\s|$)' || return 1
    _has_variable_expansion "$seg" && return 1
    if printf '%s' "$seg" | grep -qE '^mkdir[[:space:]]+-p[[:space:]]+[^[:space:]]+[[:space:]]*$'; then
        mk_path=$(printf '%s' "$seg" | sed -E 's/^mkdir[[:space:]]+-p[[:space:]]+//; s/[[:space:]]*$//')
        case "$mk_path" in
            \"*\") mk_path="${mk_path#\"}"; mk_path="${mk_path%\"}" ;;
            \'*\') mk_path="${mk_path#\'}"; mk_path="${mk_path%\'}" ;;
        esac
        case "$mk_path" in
            *[\"\'\ ]*) return 1 ;;
        esac
        is_session_tmp_dir_or_descendant "$mk_path" && return 0
    fi
    return 1
}

# curl — allow default GET/HEAD requests only; reject writes and custom methods
is_safe_curl_command() {
    local seg="$1"
    printf '%s' "$seg" | grep -qE '^curl(\s|$)' || return 1
    # A variable reference can smuggle -o/-X/--data/etc past this exclusion scan.
    _has_variable_expansion "$seg" && return 1
    printf '%s' "$seg" | grep -qE '(^|[[:space:]])(-[^-[:space:]]*[oOXdFTK][^[:space:]]*|--output|--remote-name|--remote-name-all|--request|--data[^[:space:]]*|--form[^[:space:]]*|--upload-file|--json|--config)([=[:space:]]|$)' && return 1
    _split_words "$seg" || return 1
    _words_have_option "output remote-name remote-name-all request data form upload-file json config etag-save hsts alt-svc libcurl output-dir remote-header-name quote engine mail-from mail-rcpt mail-auth" \
        "" "oOXdFTKJQ" "AbcCDeEHhmPrtuUwxyYz" && return 1
    ! _curl_writes_file
}

# npm — allow metadata inspection only; scripts and package mutations require a prompt
is_safe_npm_command() {
    local seg="$1"
    printf '%s' "$seg" | grep -qE '^npm(\s|$)' || return 1
    _split_words "$seg" || return 1
    # Each of these names a program to run or a config file that can name one.
    _words_have_option "viewer git node-options script-shell userconfig globalconfig" "global" "" "" && return 1
    printf '%s' "$seg" | grep -qE '^npm[[:space:]]+(view|info|show|search|list|ls|outdated|explain|why|prefix|root|help)([[:space:]]|$)' && return 0
    printf '%s' "$seg" | grep -qE '^npm[[:space:]]+config[[:space:]]+(get|list|ls)([[:space:]]|$)' && return 0
    printf '%s' "$seg" | grep -qE '^npm[[:space:]]+run[[:space:]]*$' && return 0
    return 1
}

# mise — allow read-only introspection subcommands only (`current`/`ls`/
# `list` report active/installed tool versions with no destructive flags);
# `use`/`install`/`settings set`/`trust`/etc. are not matched and fall
# through to the normal confirmation prompt.
is_safe_mise_command() {
    printf '%s' "$1" | grep -qE '^mise[[:space:]]+(current|ls|list)([[:space:]]|$)'
}

is_safe_segment() {
    local seg condition
    seg=$(printf '%s' "$1" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    [ -z "$seg" ] && return 0

    has_unsupported_expansion "$seg" && return 1

    # If the segment contains $(), validate each subshell's content recursively,
    # then strip them out so the remaining command can be checked against the allowlist.
    if printf '%s' "$seg" | grep -qE '\$\('; then
        _subshells_are_safe "$seg" || return 1
        seg=$(_strip_subshells "$seg")
    fi

    # Pure variable assignment with a safe RHS (e.g. VAR=$(safe_cmd), VAR="string")
    _is_pure_assignment "$seg" && return 0

    case "$seg" in
        then|else|fi|do|done) return 0 ;;
        then[[:space:]]*) is_safe_segment "${seg#then}" && return 0; return 1 ;;
        else[[:space:]]*) is_safe_segment "${seg#else}" && return 0; return 1 ;;
        do[[:space:]]*) is_safe_segment "${seg#do}" && return 0; return 1 ;;
    esac
    case "$seg" in
        if[[:space:]]*)
            condition="${seg#if}"
            condition=$(printf '%s' "$condition" | sed 's/^[[:space:]]*//')
            is_safe_test_expression "$condition" && return 0
            return 1
            ;;
        for[[:space:]]*)
            is_safe_for_in_list "$seg" && return 0
            return 1
            ;;
    esac
    is_safe_test_expression "$seg" && return 0

    is_blocked_tee_command "$seg" && return 1

    is_safe_git_read_command "$seg" && return 0
    is_wip_squash_soft_reset "$seg" && return 0
    is_safe_local_git_write_command "$seg" && return 0
    is_safe_gh_command "$seg" && return 0
    is_safe_cd_command "$seg" && return 0
    is_safe_unix_read_tool_command "$seg" && return 0
    is_safe_find_command "$seg" && return 0
    is_safe_xargs_command "$seg" && return 0
    is_safe_sed_command "$seg" && return 0
    is_safe_sort_command "$seg" && return 0
    is_safe_yq_command "$seg" && return 0
    is_safe_awk_command "$seg" && return 0
    is_safe_printenv_command "$seg" && return 0
    is_safe_date_command "$seg" && return 0
    is_safe_hostname_command "$seg" && return 0
    is_safe_journalctl_command "$seg" && return 0
    is_safe_gsettings_command "$seg" && return 0
    is_safe_gnome_extensions_command "$seg" && return 0
    is_safe_gdbus_command "$seg" && return 0
    is_safe_dpkg_command "$seg" && return 0
    is_safe_gresource_command "$seg" && return 0
    is_safe_tmux_command "$seg" && return 0
    is_safe_runtime_version_command "$seg" && return 0
    is_safe_bash_syntax_check_command "$seg" && return 0
    is_safe_node_syntax_check_command "$seg" && return 0
    is_safe_command_v_command "$seg" && return 0
    is_safe_kill_probe_command "$seg" && return 0
    is_safe_mkdir_session_tmp_command "$seg" && return 0
    is_safe_curl_command "$seg" && return 0
    is_safe_npm_command "$seg" && return 0
    is_safe_mise_command "$seg" && return 0

    [ "$SESSION_ID_IS_FALLBACK" = "0" ] && check_session_approved "$seg" && return 0

    return 1
}

# Named allow-shape functions is_safe_segment dispatches to, in the same
# order it tries them, plus is_blocked_tee_command. Used by run_explain to
# report which one (if any) matched a given segment, without re-implementing
# any allow-shape logic (issue #283).
_EXPLAIN_CHECK_FUNCS=(
    is_blocked_tee_command
    is_safe_git_read_command
    is_safe_local_git_write_command
    is_safe_gh_command
    is_safe_cd_command
    is_safe_unix_read_tool_command
    is_safe_find_command
    is_safe_xargs_command
    is_safe_sed_command
    is_safe_sort_command
    is_safe_yq_command
    is_safe_awk_command
    is_safe_printenv_command
    is_safe_date_command
    is_safe_hostname_command
    is_safe_journalctl_command
    is_safe_gsettings_command
    is_safe_gnome_extensions_command
    is_safe_gdbus_command
    is_safe_dpkg_command
    is_safe_gresource_command
    is_safe_tmux_command
    is_safe_runtime_version_command
    is_safe_bash_syntax_check_command
    is_safe_node_syntax_check_command
    is_safe_command_v_command
    is_safe_kill_probe_command
    is_safe_mkdir_session_tmp_command
    is_safe_curl_command
    is_safe_npm_command
    is_safe_mise_command
)

# Reports why a single segment does or does not auto-approve. Mirrors
# is_safe_segment's own control flow step by step (subshell stripping, pure
# assignment, control keywords, if/for headers, bare test expressions, then
# the flat named-function dispatch) instead of just calling is_safe_segment
# once, so each intermediate decision is visible. Returns 0 if the segment
# is safe, 1 otherwise — same contract as is_safe_segment.
_explain_segment() {
    local seg="$1" trimmed
    trimmed=$(printf '%s' "$seg" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    printf 'segment: %s\n' "$seg"

    if [ -z "$trimmed" ]; then
        printf '  verdict: safe (empty segment)\n\n'
        return 0
    fi

    if has_unsupported_expansion "$trimmed"; then
        printf '  verdict: user_prompt (backtick / process substitution / unsupported background operator)\n\n'
        return 1
    fi

    local check_seg="$trimmed"
    if printf '%s' "$check_seg" | grep -qE '\$\('; then
        if _subshells_are_safe "$check_seg"; then
            check_seg=$(_strip_subshells "$check_seg")
            # shellcheck disable=SC2016  # literal "$(...)" in the message, not an expansion
            printf '  subshells: all $(...) content is safe (stripped to a placeholder for the checks below)\n'
        else
            # shellcheck disable=SC2016  # literal "$(...)" in the message, not an expansion
            printf '  verdict: user_prompt ($(...) subshell contains an unsafe command)\n\n'
            return 1
        fi
    fi

    if _is_pure_assignment "$check_seg"; then
        printf '  matched: _is_pure_assignment (VAR=safe-value)\n  verdict: safe\n\n'
        return 0
    fi

    case "$check_seg" in
        then|else|fi|do|done|then[[:space:]]*|else[[:space:]]*|do[[:space:]]*)
            printf '  matched: control-structure keyword (then/else/do/fi/done) — body is evaluated as its own segment\n  verdict: safe\n\n'
            return 0
            ;;
    esac
    case "$check_seg" in
        if[[:space:]]*)
            local condition
            condition=$(printf '%s' "${check_seg#if}" | sed 's/^[[:space:]]*//')
            if is_safe_test_expression "$condition"; then
                printf '  matched: is_safe_test_expression (if condition)\n  verdict: safe\n\n'
                return 0
            fi
            printf '  verdict: user_prompt (if condition is not a safe test expression)\n\n'
            return 1
            ;;
        for[[:space:]]*)
            if is_safe_for_in_list "$check_seg"; then
                printf '  matched: is_safe_for_in_list (for-header; body is evaluated as its own segment)\n  verdict: safe\n\n'
                return 0
            fi
            printf '  verdict: user_prompt (for-header is not a safe "for VAR in LIST" shape)\n\n'
            return 1
            ;;
    esac
    if is_safe_test_expression "$check_seg"; then
        printf '  matched: is_safe_test_expression (bare test)\n  verdict: safe\n\n'
        return 0
    fi

    local func matched=""
    for func in "${_EXPLAIN_CHECK_FUNCS[@]}"; do
        if "$func" "$check_seg"; then
            matched="$func"
            break
        fi
    done

    if [ "$matched" = "is_blocked_tee_command" ]; then
        printf '  matched: is_blocked_tee_command\n  verdict: user_prompt (tee writes files, always blocked)\n\n'
        return 1
    fi

    if [ -n "$matched" ]; then
        printf '  matched: %s\n  verdict: safe\n\n' "$matched"
        return 0
    fi

    printf '  matched: none of the %d named allow-shape checks\n' "${#_EXPLAIN_CHECK_FUNCS[@]}"

    if [ "$SESSION_UNRESOLVED" = "1" ]; then
        printf '  session-approved: not consulted (no resolvable session id or repository)\n'
    elif [ ! -f "$SESSION_APPROVED_FILE" ]; then
        printf '  session-approved: no file at %s\n' "$SESSION_APPROVED_FILE"
    elif [ "$SESSION_APPROVED_VERIFIED" = "0" ]; then
        printf '  session-approved: not consulted (no valid verification marker at %s)\n' "$SESSION_MARKER_FILE"
    else
        local listed_categories
        listed_categories=$(grep -oE '^tool:[A-Za-z_]+' "$SESSION_APPROVED_FILE" 2>/dev/null | paste -sd, -)
        printf '  session-approved: %s (listed categories: %s)\n' "$SESSION_APPROVED_FILE" "${listed_categories:-none}"
        if check_session_approved "$check_seg"; then
            printf '  matched: check_session_approved\n  verdict: safe\n\n'
            return 0
        fi
        printf '  check_session_approved: no listed category covers this segment\n'
    fi

    printf '  verdict: user_prompt (no allow-shape or session-approved category matched)\n\n'
    return 1
}

# --explain "<command>" report (issue #283). Re-derives command_for_analysis
# and command_normalized the same way the real Bash decision path does
# (below), then reports the session fast path / dynamic-defense / destructive
# guard / write-redirect checks and, for each segment, which named
# allow-shape function (if any) matched via _explain_segment. Read-only: it
# calls do_wip_commit nowhere and never touches SESSION_APPROVED_FILE or the
# decision log, so running it has no side effects on real session state.
run_explain() {
    local raw_command="$1"
    if [ -z "$raw_command" ]; then
        printf 'usage: %s --explain "<command>"\n' "${0##*/}"
        return 0
    fi

    local command_for_analysis command_normalized

    printf '=== hooks/auto-approve-readonly.sh --explain ===\n'
    printf 'command: %s\n\n' "$raw_command"

    command_for_analysis=$(_mask_quoted_heredoc_bodies "$raw_command")
    if [ "$command_for_analysis" != "$raw_command" ]; then
        printf 'command_for_analysis (after heredoc-body masking): %s\n\n' "$command_for_analysis"
    fi

    # Step 1 (fast path): every segment already covered by a session-approved category
    if [ "$SESSION_ID_IS_FALLBACK" = "0" ] && [ -f "$SESSION_APPROVED_FILE" ]; then
        local _sa_norm _sa_all=1 _sa_seg
        _sa_norm=$(printf '%s' "$command_for_analysis" \
            | sed 's/\\|/__ESCAPED_PIPE__/g; s/[0-9]*>>\/dev\/null//g; s/[0-9]*>\/dev\/null//g; s/&>>\/dev\/null//g; s/&>\/dev\/null//g')
        while IFS= read -r _sa_seg; do
            _sa_seg=$(printf '%s' "$_sa_seg" | sed 's/__ESCAPED_PIPE__/\\|/g; s/^[[:space:]]*//; s/[[:space:]]*$//')
            [ -z "$_sa_seg" ] && continue
            check_session_approved "$_sa_seg" || { _sa_all=0; break; }
        done < <(split_shell_segments "$_sa_norm")
        if [ "$_sa_all" = "1" ]; then
            printf 'verdict: approve (session-approved fast path — every segment matches a listed category)\n'
            return 0
        fi
    fi

    # Step 2: rm -rf / rm -f on a working-repo path — dynamic defense
    if is_rm_rf_on_working_repo_path "$command_for_analysis"; then
        printf 'verdict: approve (rm -rf on a working-repo path — dynamic defense: WIP commit then approve)\n'
        return 0
    fi
    if is_rm_f_on_safe_literal_path "$command_for_analysis"; then
        printf 'verdict: approve (rm [-f] on a literal working-repo path — dynamic defense: WIP commit then approve)\n'
        return 0
    fi

    local destructive_reason
    if destructive_reason=$(approval_safety_destructive_reason "$command_for_analysis"); then
        printf 'verdict: block (%s)\n' "$destructive_reason"
        return 0
    fi
    if approval_safety_dumps_environment "$command_for_analysis"; then
        printf 'verdict: block (prints all environment variables)\n'
        return 0
    fi

    command_normalized=$(printf '%s' "$command_for_analysis" \
        | sed 's/\\|/__ESCAPED_PIPE__/g; s/[0-9]*>>\/dev\/null//g; s/[0-9]*>\/dev\/null//g; s/&>>\/dev\/null//g; s/&>\/dev\/null//g')

    if _has_unquoted_write_redirect "$command_normalized"; then
        printf 'verdict: user_prompt (unquoted file-write redirect detected)\n'
        return 0
    fi

    printf 'segments (split on newline / ; / | / || / &&, quote-aware):\n\n'

    local overall_safe=1 segment
    while IFS= read -r segment; do
        segment=$(printf '%s' "$segment" | sed 's/__ESCAPED_PIPE__/\\|/g')
        [ -z "$(printf '%s' "$segment" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')" ] && continue
        _explain_segment "$segment" || overall_safe=0
    done < <(split_shell_segments "$command_normalized")

    if [ "$overall_safe" = "1" ]; then
        printf 'verdict: approve (every segment matched a safe allow-shape or session-approved category)\n'
    else
        printf 'verdict: user_prompt (at least one segment matched no safe allow-shape or session-approved category)\n'
    fi
}

if [ "$EXPLAIN_MODE" = "1" ]; then
    run_explain "$EXPLAIN_COMMAND"
    exit 0
fi

# Always approve Read tool
if [ "$tool_name" = "Read" ]; then
    file_path=$(echo "$payload" | jq -r '.tool_input.file_path // "-"')
    log_decision "approved" "Read" "$file_path"
    emit_approval
    exit 0
fi

# Container worker: temporary files belong in the session temp directory (issue #675). Bash commands
# are checked by guard-destructive-cmd.sh, which Codex CLI also runs before every command.
if [ "$tool_name" = "Write" ] || [ "$tool_name" = "Edit" ]; then
    file_path=$(echo "$payload" | jq -r '.tool_input.file_path // ""')
    if approval_safety_is_container_worker && approval_safety_is_forbidden_tmp_path "$file_path"; then
        log_decision "blocked" "$tool_name" "$file_path (outside the session temp directory)"
        approval_safety_emit_tmp_block "$file_path"
        exit 0
    fi
fi

# Write tool: guard session file against scope expansion; approve other paths if session-listed
if [ "$tool_name" = "Write" ]; then
    file_path=$(echo "$payload" | jq -r '.tool_input.file_path // ""')
    if is_session_tmp_file "$file_path"; then
        log_decision "approved" "Write" "$file_path (session-tmp)"
        emit_approval
        exit 0
    fi
    if is_session_marker_path "$file_path"; then
        reason='The session-approved verification marker is written only by scripts/verify-session-approved.sh and must not be written directly.'
        log_decision "blocked" "Write" "$file_path (verification marker)"
        printf '%s' "$reason" | jq -Rs '{"decision": "block", "reason": .}'
        exit 0
    fi
    if is_session_approved_path "$file_path"; then
        ensure_session_dir || true
        # Not verified (no/invalid marker): the file is never consulted, so (re)writing
        # it is safe and is how the AI regenerates it after a verifier NG.
        if [ "$SESSION_APPROVED_VERIFIED" = "0" ]; then
            log_decision "approved" "Write" "$file_path (session-file unverified)"
            emit_approval
            exit 0
        fi
        # Initial write (file absent) - approve
        if [ ! -f "$SESSION_APPROVED_FILE" ]; then
            log_decision "approved" "Write" "$file_path (session-file initial)"
            emit_approval
            exit 0
        fi
        new_content=$(echo "$payload" | jq -r '.tool_input.content // ""')
        existing_content=$(cat "$SESSION_APPROVED_FILE")
        # Identical content - approve (idempotent)
        if [ "$new_content" = "$existing_content" ]; then
            log_decision "approved" "Write" "$file_path (session-file idempotent)"
            emit_approval
            exit 0
        fi
        # Detect scope expansion: any non-comment line in new content absent from existing
        expanded=""
        while IFS= read -r line; do
            case "$line" in ''|\#*) continue ;; esac
            grep -qxF "$line" "$SESSION_APPROVED_FILE" 2>/dev/null || expanded="${expanded}+ ${line}\n"
        done <<< "$new_content"
        if [ -n "$expanded" ]; then
            reason=$(printf 'session-approved scope expansion blocked.\nNew entries not presented to user in Step 2:\n%b\nTo grant additional permissions, return to Step 2 and obtain user approval.' "$expanded")
            log_decision "blocked" "Write" "$file_path (scope expansion: $expanded)"
            printf '%s' "$reason" | jq -Rs '{"decision": "block", "reason": .}'
            exit 0
        fi
        # New content is narrower than or equal to existing - approve
        log_decision "approved" "Write" "$file_path (session-file narrower)"
        emit_approval
        exit 0
    fi
    if [ "$SESSION_ID_IS_FALLBACK" = "0" ] && is_session_approved_file "$file_path"; then
        log_decision "approved" "Write" "$file_path (session)"
        emit_approval
        exit 0
    fi
    if is_in_working_repo "$file_path" && ! is_protected_config_path "$file_path"; then
        do_wip_commit "Write $(basename "$file_path")" 2>/dev/null || true
        log_decision "approved" "Write" "$file_path (working-repo)"
        emit_approval
        exit 0
    fi
    log_decision "user_prompt" "Write" "$file_path"
    emit_fallback
    exit 0
fi

# Edit tool: approve if the path is session-listed
if [ "$tool_name" = "Edit" ]; then
    file_path=$(echo "$payload" | jq -r '.tool_input.file_path // ""')
    if is_session_tmp_file "$file_path"; then
        log_decision "approved" "Edit" "$file_path (session-tmp)"
        emit_approval
        exit 0
    fi
    if is_session_marker_path "$file_path"; then
        log_decision "user_prompt" "Edit" "$file_path (verification marker)"
        emit_fallback
        exit 0
    fi
    if [ "$SESSION_ID_IS_FALLBACK" = "0" ] && is_session_approved_file "$file_path"; then
        log_decision "approved" "Edit" "$file_path (session)"
        emit_approval
        exit 0
    fi
    if is_in_working_repo "$file_path" && ! is_protected_config_path "$file_path"; then
        do_wip_commit "Edit $(basename "$file_path")" 2>/dev/null || true
        log_decision "approved" "Edit" "$file_path (working-repo)"
        emit_approval
        exit 0
    fi
    log_decision "user_prompt" "Edit" "$file_path"
    emit_fallback
    exit 0
fi

# apply_patch tool: approve if PWD is within a git repo (working repo dynamic defense)
if [ "$tool_name" = "apply_patch" ]; then
    if detect_working_repo_root > /dev/null 2>&1 && ! _patch_touches_protected_config "$payload"; then
        do_wip_commit "apply_patch" 2>/dev/null || true
        log_decision "approved" "apply_patch" "(working-repo)"
        emit_approval
        exit 0
    fi
    log_decision "user_prompt" "apply_patch" ""
    emit_fallback
    exit 0
fi

# update_plan: Codex task-tracking metadata only — no side effects
if [ "$tool_name" = "update_plan" ]; then
    log_decision "approved" "update_plan" ""
    emit_approval
    exit 0
fi

# webrun: log payload for visibility before prompting
if [ "$tool_name" = "webrun" ]; then
    _webrun_payload=$(echo "$payload" | jq -c '.tool_input // {}' 2>/dev/null | cut -c1-200)
    log_decision "user_prompt" "webrun" "$_webrun_payload"
    emit_fallback
    exit 0
fi

if [ "$tool_name" != "Bash" ]; then
    log_decision "user_prompt" "${tool_name:-unknown}" ""
    emit_fallback
    exit 0
fi

command=$(echo "$payload" | jq -r '.tool_input.command // ""')
# Analysis-only view of $command with inert, quoted-delimiter heredoc bodies
# collapsed to a placeholder (see _mask_quoted_heredoc_bodies). Used for every
# text-based classification below; log_decision always logs the original
# $command so log output stays human-readable.
command_for_analysis=$(_mask_quoted_heredoc_bodies "$command")

# Step 1: session-approved fast path — all segments must match a session-approved category
if [ "$SESSION_ID_IS_FALLBACK" = "0" ] && [ -f "$SESSION_APPROVED_FILE" ]; then
    _sa_norm=$(printf '%s' "$command_for_analysis" \
        | sed 's/\\|/__ESCAPED_PIPE__/g; s/[0-9]*>>\/dev\/null//g; s/[0-9]*>\/dev\/null//g; s/&>>\/dev\/null//g; s/&>\/dev\/null//g')
    _sa_all=1
    while IFS= read -r _sa_seg; do
        _sa_seg=$(printf '%s' "$_sa_seg" | sed 's/__ESCAPED_PIPE__/\\|/g; s/^[[:space:]]*//; s/[[:space:]]*$//')
        [ -z "$_sa_seg" ] && continue
        check_session_approved "$_sa_seg" || { _sa_all=0; break; }
    done < <(split_shell_segments "$_sa_norm")
    if [ "$_sa_all" = "1" ]; then
        log_decision "approved" "Bash" "$command (session)"
        emit_approval
        exit 0
    fi
fi

# Step 2: in-repo rm -rf → dynamic defense (before approval_safety)
if is_rm_rf_on_working_repo_path "$command_for_analysis"; then
    _rm_path=$(printf '%s' "$command_for_analysis" | sed 's/^rm[[:space:]]*-[a-zA-Z]*[[:space:]]*//' | cut -c1-40)
    do_wip_commit "rm $_rm_path" 2>/dev/null || true
    log_decision "approved" "Bash" "$command (working-repo rm)"
    emit_approval
    exit 0
fi

# Step 2b: rm [-f] <literal-path> targeting a working-repo path → approve
# (see is_rm_f_on_safe_literal_path; session-approved is excluded via
# is_rm_protected_path and falls through to the normal confirmation flow)
if is_rm_f_on_safe_literal_path "$command_for_analysis"; then
    _rmf_path=$(printf '%s' "$command_for_analysis" | sed -E 's/^rm([[:space:]]+-f)?[[:space:]]+//' | cut -c1-80)
    do_wip_commit "rm $_rmf_path" 2>/dev/null || true
    log_decision "approved" "Bash" "$command (working-repo literal rm)"
    emit_approval
    exit 0
fi

if destructive_reason=$(approval_safety_destructive_reason "$command_for_analysis"); then
    log_decision "blocked" "Bash" "$command ($destructive_reason)"
    approval_safety_emit_block "$destructive_reason"
    exit 0
fi

if approval_safety_dumps_environment "$command_for_analysis"; then
    log_decision "blocked" "Bash" "$command (prints all environment variables)"
    approval_safety_emit_env_block
    exit 0
fi

# Normalize before write-redirect check and pipe splitting:
#   1. Strip /dev/null redirects (2>/dev/null, >>/dev/null, &>/dev/null, etc.)
#      to avoid false positives from stderr suppression.
#   2. Escape grep-style \| (backslash-pipe) to __ESCAPED_PIPE__ so the pipe
#      splitter below does not fragment grep pattern strings.
command_normalized=$(printf '%s' "$command_for_analysis" \
    | sed 's/\\|/__ESCAPED_PIPE__/g; s/[0-9]*>>\/dev\/null//g; s/[0-9]*>\/dev\/null//g; s/&>>\/dev\/null//g; s/&>\/dev\/null//g')

# Reject if command writes to a file (unquoted > but not >&). Quote-aware so
# a '>' used as a comparison operator inside a quoted string (e.g. awk -F:
# '$1>130 && $1<200') is not misread as a redirect.
if _has_unquoted_write_redirect "$command_normalized"; then
    log_decision "user_prompt" "Bash" "$command"
    emit_fallback
    exit 0
fi


# Split on &&, ||, ;, | and verify every segment is read-only.
# Uses command_normalized so that \| inside grep patterns (already replaced
# with __ESCAPED_PIPE__) does not create spurious segments.
while IFS= read -r segment; do
    segment=$(printf '%s' "$segment" | sed 's/__ESCAPED_PIPE__/\\|/g')
    if [ -n "$segment" ] && ! is_safe_segment "$segment"; then
        log_decision "user_prompt" "Bash" "$command"
        emit_fallback
        exit 0
    fi
done < <(split_shell_segments "$command_normalized")

log_decision "approved" "Bash" "$command"
emit_approval
exit 0
