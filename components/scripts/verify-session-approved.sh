#!/usr/bin/env bash
# Verify the AI-written session-approved against the user-approved Phase 1 scope block,
# append the fixed later-phase entries, and write the verification marker (issue #516).
#
# Usage: verify-session-approved.sh <issue-number>
#
# Inputs (resolved through hooks/lib/session-paths.sh for the current repository):
#   approved-scope   Phase 1 entries the user approved with the plan
#   session-approved the file the AI wrote with the Write tool
# Output: one result line on stdout.
#   OK ...          exit 0  session-approved verified, fixed entries appended, marker written
#   NG: <reason>    exit 1  retryable; regenerate session-approved and run again
#   STOP: <reason>  exit 3  stop and report (plan change, outside-repo path, or 3 consecutive NG)
#   exit 2          usage / environment error (message on stderr)
set -euo pipefail

MAX_ATTEMPTS=3

die() {
    printf 'verify-session-approved.sh: %s\n' "$*" >&2
    exit 2
}

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum | cut -d' ' -f1
    else
        shasum -a 256 | cut -d' ' -f1
    fi
}

[ $# -eq 1 ] || die 'usage: verify-session-approved.sh <issue-number>'
ISSUE_NUMBER="$1"
case "$ISSUE_NUMBER" in
    ''|*[!0-9]*) die 'issue number must be a positive integer' ;;
esac

_SCRIPT="${BASH_SOURCE[0]}"
[ -L "$_SCRIPT" ] && _SCRIPT="$(readlink -f "$_SCRIPT")"
SESSION_PATHS="$(cd "$(dirname "$_SCRIPT")/../hooks/lib" && pwd)/session-paths.sh"
[ -f "$SESSION_PATHS" ] || die "session-paths.sh not found at $SESSION_PATHS"

APPROVED_FILE="$(bash "$SESSION_PATHS" session-approved)" || die 'cannot resolve session-approved (not inside a git repository?)'
MARKER_FILE="$(bash "$SESSION_PATHS" session-verified)"
SCOPE_FILE="$(bash "$SESSION_PATHS" approved-scope)"
TMP_DIR="$(bash "$SESSION_PATHS" session-tmp-dir)"
REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || die 'not inside a git repository'
ATTEMPTS_FILE="${APPROVED_FILE}.attempts"

[ -f "$SCOPE_FILE" ] || die "approved-scope block not found: $SCOPE_FILE"
[ -f "$APPROVED_FILE" ] || die "session-approved not found: $APPROVED_FILE"
{ [ ! -L "$SCOPE_FILE" ] && [ ! -L "$APPROVED_FILE" ]; } || die 'symlinked scope/session-approved files are refused'

SCOPE_SHA="$(sha256_of < "$SCOPE_FILE")"

# Already verified for the current content: idempotent success.
if [ -f "$MARKER_FILE" ] && [ ! -L "$MARKER_FILE" ]; then
    current_sha="$(sha256_of < "$APPROVED_FILE")"
    if grep -qxF "approved_sha256=${current_sha}" "$MARKER_FILE" \
        && grep -qxF "scope_sha256=${SCOPE_SHA}" "$MARKER_FILE"; then
        printf 'OK: already verified (marker %s)\n' "$MARKER_FILE"
        exit 0
    fi
fi

# --- fixed later-phase entries (single template) -------------------------------
LOG_MISTAKES="${REPO_ROOT}/docs/L2_development/log_ai_mistakes.md"
LOG_STOPS="${REPO_ROOT}/docs/L2_development/log_workflow_stops.md"

resolve_parent_chain() {
    local current="$ISSUE_NUMBER" parent depth=0
    while [ "$depth" -lt 10 ]; do
        parent="$(gh api "repos/:owner/:repo/issues/${current}/parent" --jq '.number' 2>/dev/null || true)"
        case "$parent" in
            ''|*[!0-9]*) break ;;
        esac
        printf '%s\n' "$parent"
        current="$parent"
        depth=$((depth + 1))
    done
}

emit_fixed_entries() {
    local parent
    printf '%s\n' 'tool:git_write'
    printf 'tool:gh_issue_write:%s\n' "$ISSUE_NUMBER"
    printf 'tool:gh_pr_write:%s\n' "$ISSUE_NUMBER"
    while IFS= read -r parent; do
        [ -n "$parent" ] && printf 'tool:gh_issue_write:%s\n' "$parent"
    done < <(resolve_parent_chain)
    printf 'file:%s\n' "$LOG_MISTAKES" "$LOG_STOPS"
}

# --- validation ----------------------------------------------------------------
# validate_line <line> -> prints a reason and returns 1 when the entry is not allowed.
# Inputs may only carry `file:<absolute path>` and the plain tool categories; numbered
# gh_* categories are added by the fixed template, never accepted from the AI.
validate_line() {
    local line="$1" path norm
    case "$line" in
        tool:git_write|tool:gh_label_write) return 0 ;;
        tool:*) printf 'unknown or non-Phase-1 category: %s' "$line"; return 1 ;;
        file:*) ;;
        *) printf 'malformed entry: %s' "$line"; return 1 ;;
    esac
    path="${line#file:}"
    case "$path" in
        /*) ;;
        *) printf 'relative path: %s' "$line"; return 1 ;;
    esac
    case "$path" in
        *'*'*|*'?'*|*'['*|*']'*|*'{'*|*'$'*|*'~'*) printf 'glob or expansion characters in path: %s' "$line"; return 1 ;;
    esac
    case "${path}/" in
        */../*|*/./*|*//*) printf 'non-canonical path component: %s' "$line"; return 1 ;;
    esac
    norm="$(realpath -m -- "$path" 2>/dev/null || true)"
    [ -n "$norm" ] || { printf 'unresolvable path: %s' "$line"; return 1; }
    case "$norm" in
        "$REPO_ROOT/.git"|"$REPO_ROOT/.git/"*) printf 'path inside .git: %s' "$line"; return 1 ;;
    esac
    if [ "$norm" = "$APPROVED_FILE" ] || [ "$norm" = "$MARKER_FILE" ] || [ "$norm" = "$ATTEMPTS_FILE" ]; then
        printf 'session control file is not a valid entry: %s' "$line"; return 1
    fi
    case "$norm" in
        "$REPO_ROOT"/?*|"$TMP_DIR"/?*) return 0 ;;
    esac
    if [ "$norm" = "$LOG_MISTAKES" ] || [ "$norm" = "$LOG_STOPS" ]; then
        return 0
    fi
    printf 'path outside the current repository: %s' "$line"
    return 1
}

# normalized_set <file> -> sorted unique non-comment lines (trailing spaces trimmed)
normalized_set() {
    sed -e 's/[[:space:]]*$//' "$1" | grep -vE '^(#|$)' | LC_ALL=C sort -u || true
}

stop() {
    printf 'STOP: %s\n' "$1"
    exit 3
}

# 1. approved-scope block must itself be valid; otherwise the plan must change.
scope_errors=""
while IFS= read -r line; do
    if ! reason="$(validate_line "$line")"; then
        scope_errors="${scope_errors}${scope_errors:+; }${reason}"
    fi
done < <(normalized_set "$SCOPE_FILE")
[ -z "$scope_errors" ] || stop "approved-scope block is invalid (plan change needed, re-approval from Step 2): ${scope_errors}"

# attempt counter, bound to the scope hash so a re-approved plan starts over
attempts=0
if [ -f "$ATTEMPTS_FILE" ] && [ ! -L "$ATTEMPTS_FILE" ]; then
    read -r saved_sha saved_count < "$ATTEMPTS_FILE" || true
    if [ "${saved_sha:-}" = "$SCOPE_SHA" ]; then
        case "${saved_count:-}" in ''|*[!0-9]*) ;; *) attempts="$saved_count" ;; esac
    fi
fi
[ "$attempts" -lt "$MAX_ATTEMPTS" ] || stop "${MAX_ATTEMPTS} consecutive NG results; stop and report to the user"

# 2. session-approved must equal the approved-scope block.
errors=""
add_error() { errors="${errors}${errors:+; }$1"; }

while IFS= read -r line; do
    if ! reason="$(validate_line "$line")"; then
        add_error "$reason"
    fi
done < <(normalized_set "$APPROVED_FILE")

extra="$(: LC_ALL=C comm -13 <(normalized_set "$SCOPE_FILE") <(normalized_set "$APPROVED_FILE") | paste -sd, - || true)"
missing="$(LC_ALL=C comm -23 <(normalized_set "$SCOPE_FILE") <(normalized_set "$APPROVED_FILE") | paste -sd, - || true)"
[ -z "$extra" ] || add_error "extra entries not in approved scope: ${extra}"
[ -z "$missing" ] || add_error "missing entries from approved scope: ${missing}"

if [ -n "$errors" ]; then
    attempts=$((attempts + 1))
    printf '%s %s\n' "$SCOPE_SHA" "$attempts" > "$ATTEMPTS_FILE"
    if [ "$attempts" -ge "$MAX_ATTEMPTS" ]; then
        stop "${MAX_ATTEMPTS} consecutive NG results; stop and report (last: ${errors})"
    fi
    printf 'NG: attempt %s/%s: %s\n' "$attempts" "$MAX_ATTEMPTS" "$errors"
    exit 1
fi

# 3. append the fixed later-phase entries (skipping ones already present) and write the marker.
additions=""
while IFS= read -r entry; do
    grep -qxF -- "$entry" "$APPROVED_FILE" || additions="${additions}${entry}"$'\n'
done < <(emit_fixed_entries)
printf '# appended by verify-session-approved.sh (fixed later-phase entries)\n%s' "$additions" >> "$APPROVED_FILE"

# Delivery-target snapshot (issue #517): captured read-only once, bound to the approved
# scope hash, and stored beside the marker. The marker is written after it, so a valid
# marker implies the snapshot exists. Values are redacted (no URL credentials, tag names
# or config source paths); an unresolved fact is stored as `unresolved` and makes the
# later check stop instead of failing the verifier.
SNAPSHOT_FILE="$(bash "$SESSION_PATHS" delivery-snapshot)"
CHECK_SCRIPT="$(dirname "$_SCRIPT")/check-delivery-snapshot.sh"
[ -f "$CHECK_SCRIPT" ] || die "check-delivery-snapshot.sh not found at $CHECK_SCRIPT"
umask 077
snapshot_tmp="${SNAPSHOT_FILE}.tmp.$$"
{ printf 'scope_sha256=%s\n' "$SCOPE_SHA"; bash "$CHECK_SCRIPT" --emit; } > "$snapshot_tmp"
mv -f -- "$snapshot_tmp" "$SNAPSHOT_FILE"
chmod 600 "$SNAPSHOT_FILE" 2>/dev/null || true
printf 'delivery snapshot captured (keys: %s)\n' "$(sed -n 's/^\([a-z_0-9]*\)=.*/\1/p' "$SNAPSHOT_FILE" | grep -vx scope_sha256 | paste -sd, -)" >&2

APPROVED_SHA="$(sha256_of < "$APPROVED_FILE")"
marker_tmp="${MARKER_FILE}.tmp.$$"
printf 'scope_sha256=%s\napproved_sha256=%s\n' "$SCOPE_SHA" "$APPROVED_SHA" > "$marker_tmp"
mv -f -- "$marker_tmp" "$MARKER_FILE"
rm -f -- "$ATTEMPTS_FILE"
printf 'OK: verified; fixed entries appended; marker %s\n' "$MARKER_FILE"
