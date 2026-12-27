#!/usr/bin/env bash
# Verify the AI-written session-approved against the user-approved Phase 1 scope block
# and write the verification marker (issue #516). session-approved and the marker guard
# Phase 1 Step 3 only (issue #550): later phases add nothing to them.
#
# Usage: verify-session-approved.sh [verify|<issue-number>]   verify (the number is ignored)
#        verify-session-approved.sh release                   end the Phase 1 guard
#        verify-session-approved.sh amend                     re-verify a user-re-approved scope
#
# Inputs (resolved through hooks/lib/session-paths.sh for the current repository):
#   approved-scope   Phase 1 entries the user approved with the plan
#   session-approved generated from approved-scope on initial verify when absent,
#                    or verified against approved-scope when already present (amend regenerates it)
# Output: one result line on stdout.
#   OK ...          exit 0  verified and marker written (release: marker removed)
#   NG: <reason>    exit 1  retryable; regenerate session-approved and run again
#   STOP: <reason>  exit 3  stop and report (plan change, outside-repo path, 3 consecutive NG,
#                           or verify after release)
#   exit 2          usage / environment error (message on stderr)
#
# release  removes only the marker and leaves a `.released` record; the delivery snapshot stays
#          because check-delivery-snapshot.sh does not depend on the marker. After release a plain
#          verify is refused, so session-approved cannot be rewritten wider and re-verified.
# amend    is the only way to change the scope of a verified (or released) session. The AI runs it
#          only after the user re-approved the revised plan; it is not in the hook allowlist, so it
#          reaches the normal permission prompt. It rebuilds session-approved from the approved-scope
#          block, re-verifies, recaptures the snapshot and appends one audit line to `.amend-log`.
# Trust model: the marker uses plain sha256 (not HMAC) because any secret key would live in
# the same state dir with identical reachability; anti-tampering relies on auto-approve-readonly.sh
# blocking Write/rm to the marker path (issue #516). This script also cannot prove approved-scope
# matches the plan shown to the user (or that the user re-approved before amend); omitting amend
# from the hook allowlist is the prompt-level checkpoint (issue #516/#550).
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

MODE=verify
if [ $# -gt 1 ]; then
    die 'usage: verify-session-approved.sh [verify|<issue-number>|release|amend]'
fi
case "${1:-verify}" in
    verify) MODE=verify ;;
    release) MODE=release ;;
    amend) MODE=amend ;;
    ''|*[!0-9]*) die 'usage: verify-session-approved.sh [verify|<issue-number>|release|amend]' ;;
    *) MODE=verify ;; # a numeric argument is accepted for compatibility and ignored
esac

_SCRIPT="${BASH_SOURCE[0]}"
[ -L "$_SCRIPT" ] && _SCRIPT="$(readlink -f "$_SCRIPT")"
SESSION_PATHS="$(cd "$(dirname "$_SCRIPT")/../hooks/lib" && pwd)/session-paths.sh"
[ -f "$SESSION_PATHS" ] || die "session-paths.sh not found at $SESSION_PATHS"

APPROVED_FILE="$(bash "$SESSION_PATHS" session-approved)" || die 'cannot resolve session-approved (not inside a git repository?)'
MARKER_FILE="$(bash "$SESSION_PATHS" session-verified)"
SCOPE_FILE="$(bash "$SESSION_PATHS" approved-scope)"
TMP_DIR="$(bash "$SESSION_PATHS" session-tmp-dir)"
ATTEMPTS_FILE="${APPROVED_FILE}.attempts"
RELEASED_FILE="${APPROVED_FILE}.released"
AMEND_LOG="${APPROVED_FILE}.amend-log"

if [ "$MODE" = release ]; then
    if [ -f "$RELEASED_FILE" ] && [ ! -L "$RELEASED_FILE" ]; then
        printf 'OK: already released\n'
        exit 0
    fi
    if [ ! -f "$MARKER_FILE" ] || [ -L "$MARKER_FILE" ]; then
        printf 'OK: nothing to release (no verification marker)\n'
        exit 0
    fi
    umask 077
    released_tmp="${RELEASED_FILE}.tmp.$$"
    grep -E '^scope_sha256=' "$MARKER_FILE" > "$released_tmp" || printf 'scope_sha256=unknown\n' > "$released_tmp"
    mv -f -- "$released_tmp" "$RELEASED_FILE"
    rm -f -- "$MARKER_FILE" "$ATTEMPTS_FILE"
    printf 'OK: released; marker removed, delivery snapshot kept\n'
    exit 0
fi

# Resolve the target directory from ${TMP_DIR}/work-dir.txt when present (issue #668).
TARGET_DIR="$(pwd -P)"
WORK_DIR_FILE="${TMP_DIR}/work-dir.txt"
if [ -e "$WORK_DIR_FILE" ] || [ -L "$WORK_DIR_FILE" ]; then
    if [ -L "$WORK_DIR_FILE" ] || [ ! -f "$WORK_DIR_FILE" ]; then
        die "work-dir.txt must be a regular file: $WORK_DIR_FILE"
    fi
    _work_dir="$(cat "$WORK_DIR_FILE")"
    case "$_work_dir" in
        ''|*$'\n'*) die "work-dir.txt must contain a single directory path: $WORK_DIR_FILE" ;;
    esac
    [ -d "$_work_dir" ] || die "target directory in work-dir.txt not found: $_work_dir"
    TARGET_DIR="$(cd "$_work_dir" && pwd -P)"
fi

REPO_ROOT="$(git -C "$TARGET_DIR" rev-parse --show-toplevel 2>/dev/null)" || die 'not inside a git repository'
REPO_ROOT="$(cd "$REPO_ROOT" && pwd -P)"

[ -f "$SCOPE_FILE" ] || die "approved-scope block not found: $SCOPE_FILE"
{ [ ! -L "$SCOPE_FILE" ] && [ ! -L "$APPROVED_FILE" ]; } || die 'symlinked scope/session-approved files are refused'

SCOPE_SHA="$(sha256_of < "$SCOPE_FILE")"

if [ "$MODE" = verify ] && [ -f "$RELEASED_FILE" ]; then
    printf 'STOP: the Phase 1 guard was released in this session; a changed scope needs the user re-approval and verify-session-approved.sh amend\n'
    exit 3
fi

# Already verified for the current content: idempotent success.
if [ "$MODE" = verify ] && [ -f "$MARKER_FILE" ] && [ ! -L "$MARKER_FILE" ] && [ -f "$APPROVED_FILE" ]; then
    current_sha="$(sha256_of < "$APPROVED_FILE")"
    if grep -qxF "approved_sha256=${current_sha}" "$MARKER_FILE" \
        && grep -qxF "scope_sha256=${SCOPE_SHA}" "$MARKER_FILE"; then
        printf 'OK: already verified (marker %s)\n' "$MARKER_FILE"
        exit 0
    fi
fi

# --- fixed entry (single template) --------------------------------------------
# Phase 1 only: the scope block already requires tool:git_write; it is appended when absent.
emit_fixed_entries() {
    printf '%s\n' 'tool:git_write'
}

# --- validation ----------------------------------------------------------------
# validate_line <line> -> prints a reason and returns 1 when the entry is not allowed.
# Inputs may only carry `file:<absolute path>` and the plain Phase 1 tool categories;
# numbered gh_* categories are never accepted (later phases are outside this guard).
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
    # Brackets can be literal path components (for example, Next.js routes).
    case "$path" in
        *'*'*|*'?'*|*'{'*|*'$'*|*'~'*) printf 'glob or expansion characters in path: %s' "$line"; return 1 ;;
    esac
    case "${path}/" in
        */../*|*/./*|*//*) printf 'non-canonical path component: %s' "$line"; return 1 ;;
    esac
    # Resolve symlinks before containment checks to prevent symlink escape outside repo/tmp.
    norm="$(realpath -m -- "$path" 2>/dev/null || true)"
    [ -n "$norm" ] || { printf 'unresolvable path: %s' "$line"; return 1; }
    case "$norm" in
        "$REPO_ROOT/.git"|"$REPO_ROOT/.git/"*) printf 'path inside .git: %s' "$line"; return 1 ;;
    esac
    if [ "$norm" = "$APPROVED_FILE" ] || [ "$norm" = "$MARKER_FILE" ] || [ "$norm" = "$ATTEMPTS_FILE" ] \
        || [ "$norm" = "$RELEASED_FILE" ] || [ "$norm" = "$AMEND_LOG" ]; then
        printf 'session control file is not a valid entry: %s' "$line"; return 1
    fi
    case "$norm" in
        "$REPO_ROOT"/?*|"$TMP_DIR"/?*) return 0 ;;
    esac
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

# amend: the user re-approved a revised plan. Drop the old guard state, rebuild session-approved
# from the (valid) scope block, and fall through to the normal verification and marker writing.
# verify (initial): when session-approved does not exist yet, generate it atomically from the
# validated approved-scope block to avoid double-writing identical content (#583).
if [ "$MODE" = amend ]; then
    umask 077
    mkdir -p "$(dirname "$APPROVED_FILE")"
    old_sha="none"
    for state_file in "$MARKER_FILE" "$RELEASED_FILE"; do
        if [ -f "$state_file" ] && [ ! -L "$state_file" ]; then
            old_sha="$(sed -n 's/^scope_sha256=//p' "$state_file" | head -n 1)"
            break
        fi
    done
    printf '%s old_scope=%s new_scope=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${old_sha:-unknown}" "$SCOPE_SHA" >> "$AMEND_LOG"
    rm -f -- "$MARKER_FILE" "$RELEASED_FILE" "$ATTEMPTS_FILE"
    normalized_set "$SCOPE_FILE" > "${APPROVED_FILE}.tmp.$$"
    mv -f -- "${APPROVED_FILE}.tmp.$$" "$APPROVED_FILE"
elif [ ! -f "$APPROVED_FILE" ]; then
    umask 077
    mkdir -p "$(dirname "$APPROVED_FILE")"
    normalized_set "$SCOPE_FILE" > "${APPROVED_FILE}.tmp.$$"
    mv -f -- "${APPROVED_FILE}.tmp.$$" "$APPROVED_FILE"
fi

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

extra="$(LC_ALL=C comm -13 <(normalized_set "$SCOPE_FILE") <(normalized_set "$APPROVED_FILE") | paste -sd, - || true)"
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

# 3. append the fixed entry (skipping it when already present) and write the marker.
additions=""
while IFS= read -r entry; do
    grep -qxF -- "$entry" "$APPROVED_FILE" || additions="${additions}${entry}"$'\n'
done < <(emit_fixed_entries)
[ -z "$additions" ] || printf '# appended by verify-session-approved.sh (fixed entry)\n%s' "$additions" >> "$APPROVED_FILE"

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
printf 'OK: verified; marker %s\n' "$MARKER_FILE"
