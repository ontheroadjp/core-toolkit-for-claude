#!/usr/bin/env bash
# Delivery-target snapshot: capture (emit) and mechanical comparison (check) of the
# GitHub repository / push destination facts that must not change between plan
# approval and the remote writes of Phase 2+ (issue #517).
#
# Usage:
#   check-delivery-snapshot.sh --emit    print the current snapshot lines (key=value)
#   check-delivery-snapshot.sh           compare the stored snapshot with the current values
#   check-delivery-snapshot.sh --scope   only check that a snapshot exists for the current approved scope
#
# Check result (one line on stdout):
#   OK                                  exit 0  every key matches
#   STOP: delivery target changed: <k>  exit 3  key names only, never values; report, no re-approval
#   STOP: no delivery snapshot ...      exit 3  missing, or bound to a different approved scope
#   exit 2                              usage / environment error (message on stderr)
#
# The snapshot is stored beside the verification marker by verify-session-approved.sh.
# Tags are not captured: fetching main can add one, and every push names its ref with
# --no-follow-tags, so tags are never sent (issue #609).
# Redacting URL credentials and config source paths
# enforces work.md G-2's non-transcription rule; sharing --emit between capture and check
# prevents key drift (issue #517).
set -euo pipefail

die() {
    printf 'check-delivery-snapshot.sh: %s\n' "$*" >&2
    exit 2
}

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum | cut -d' ' -f1
    else
        shasum -a 256 | cut -d' ' -f1
    fi
}

join_lines() { paste -sd, - ; }

# Strip userinfo from http(s) URLs so credentials are never stored or compared.
strip_url_credentials() { sed -E 's#^(https?://)[^/@]*@#\1#'; }

config_value() {
    local value
    value="$(git config --get-all "$1" 2>/dev/null | join_lines || true)"
    if [ -n "$value" ]; then printf '%s' "$value"; else printf 'unset'; fi
}

_SCRIPT="${BASH_SOURCE[0]}"
[ -L "$_SCRIPT" ] && _SCRIPT="$(readlink -f "$_SCRIPT")"
SESSION_PATHS="$(cd "$(dirname "$_SCRIPT")/../hooks/lib" && pwd)/session-paths.sh"
[ -f "$SESSION_PATHS" ] || die "session-paths.sh not found at $SESSION_PATHS"

# Resolve the target directory from ${SESSION_TMP_DIR}/work-dir.txt when present (issue #668).
TARGET_DIR=""
resolve_target_dir() {
    local session_tmp work_dir_file work_dir
    if session_tmp="$(bash "$SESSION_PATHS" session-tmp-dir 2>/dev/null)" && [ -n "$session_tmp" ]; then
        work_dir_file="${session_tmp}/work-dir.txt"
        if [ -e "$work_dir_file" ] || [ -L "$work_dir_file" ]; then
            if [ -L "$work_dir_file" ] || [ ! -f "$work_dir_file" ]; then
                die "work-dir.txt must be a regular file: $work_dir_file"
            fi
            work_dir="$(cat "$work_dir_file")"
            case "$work_dir" in
                ''|*$'\n'*) die "work-dir.txt must contain a single directory path: $work_dir_file" ;;
            esac
            [ -d "$work_dir" ] || die "target directory in work-dir.txt not found: $work_dir"
            TARGET_DIR="$(cd "$work_dir" && pwd -P)"
            return 0
        fi
    fi
    TARGET_DIR="$(pwd -P)"
}

emit_snapshot() {
    (
        cd "$TARGET_DIR"
        git rev-parse --show-toplevel >/dev/null 2>&1 || die 'not inside a git repository'

        local remote remotes_count gh_out host name base
        remotes_count="$(git remote | wc -l | tr -d ' ')"
        if [ "$remotes_count" = "1" ]; then
            remote="$(git remote)"
        elif git remote | grep -qxF origin; then
            remote=origin
        else
            remote=unresolved
        fi

        gh_out="$(gh repo view --json url,nameWithOwner,defaultBranchRef \
            --jq '.url + " " + .nameWithOwner + " " + .defaultBranchRef.name' 2>/dev/null || true)"
        host=unresolved name=unresolved base=unresolved
        if [ -n "$gh_out" ]; then
            read -r url name base <<<"$gh_out" || true
            host="$(printf '%s' "$url" | sed -E 's#^[a-z]+://([^/]+)/.*#\1#')"
            [ -n "$host" ] || host=unresolved
            [ -n "$name" ] || name=unresolved
            [ -n "$base" ] || base=unresolved
        fi

        printf 'host=%s\n' "$host"
        printf 'repo=%s\n' "$name"
        printf 'base_branch=%s\n' "$base"
        printf 'remote=%s\n' "$remote"
        if [ "$remote" = "unresolved" ]; then
            printf 'fetch_urls=unresolved\npush_urls=unresolved\n'
        else
            printf 'fetch_urls=%s\n' "$(git remote get-url --all "$remote" 2>/dev/null | strip_url_credentials | join_lines || true)"
            printf 'push_urls=%s\n' "$(git remote get-url --push --all "$remote" 2>/dev/null | strip_url_credentials | join_lines || true)"
            printf 'remote_pushurl_set=%s\n' "$([ -n "$(git config --get-all "remote.${remote}.pushurl" 2>/dev/null || true)" ] && echo yes || echo no)"
            printf 'remote_mirror=%s\n' "$(config_value "remote.${remote}.mirror")"
        fi
        printf 'remote_pushdefault=%s\n' "$(config_value remote.pushDefault)"
        printf 'push_default=%s\n' "$(config_value push.default)"
        printf 'push_followtags=%s\n' "$(config_value push.followTags)"
        printf 'push_recursesubmodules=%s\n' "$(config_value push.recurseSubmodules)"
        printf 'url_rewrite_count=%s\n' "$(git config --get-regexp '^url\..*\.(insteadof|pushinsteadof)$' 2>/dev/null | wc -l | tr -d ' ')"
        printf 'submodules=%s\n' "$([ -f "$(git rev-parse --show-toplevel)/.gitmodules" ] && echo yes || echo no)"
    )
}

readonly USAGE='usage: check-delivery-snapshot.sh [--emit|--scope]'
[ $# -le 1 ] || die "$USAGE"
SCOPE_ONLY=no
case "${1:-}" in
    --emit)
        resolve_target_dir
        emit_snapshot
        exit 0
        ;;
    --scope) SCOPE_ONLY=yes ;;
    '') ;;
    *) die "$USAGE" ;;
esac

SNAPSHOT_FILE="$(bash "$SESSION_PATHS" delivery-snapshot)" || die 'cannot resolve delivery snapshot (not inside a git repository?)'
SCOPE_FILE="$(bash "$SESSION_PATHS" approved-scope)"

stop() {
    printf 'STOP: %s\n' "$1"
    exit 3
}

if [ ! -f "$SNAPSHOT_FILE" ] || [ -L "$SNAPSHOT_FILE" ]; then
    stop 'no delivery snapshot (verify-session-approved.sh has not captured one); stop and report'
fi
if [ ! -f "$SCOPE_FILE" ] || [ -L "$SCOPE_FILE" ]; then
    stop 'no delivery snapshot bound to the approved scope (approved-scope block missing); stop and report'
fi

expected_scope="$(sha256_of < "$SCOPE_FILE")"
stored_scope="$(sed -n 's/^scope_sha256=//p' "$SNAPSHOT_FILE" | head -n 1)"
[ "$stored_scope" = "$expected_scope" ] || stop 'no delivery snapshot for the current approved scope; stop and report'

# container-worker.sh asks this right after the approval, when the work branch does not exist
# yet, so the full comparison below would always stop on working_branch (issue #619).
if [ "$SCOPE_ONLY" = yes ]; then
    printf 'OK\n'
    exit 0
fi

# The snapshot must have been captured with every target resolved.
if grep -q '=unresolved$' "$SNAPSHOT_FILE"; then
    stop "delivery target unresolved at snapshot time: $(grep '=unresolved$' "$SNAPSHOT_FILE" | cut -d= -f1 | join_lines)"
fi

# Compare raw snapshot lines without URL normalization (e.g. ssh:// vs scp-style differences
# intentionally trigger a mismatch).
resolve_target_dir
current="$(emit_snapshot)"
changed=""
while IFS= read -r line; do
    key="${line%%=*}"
    # Snapshots taken before issue #609 still carry the tag keys.
    case "$key" in scope_sha256|tags_count|tags_sha256) continue ;; esac
    if ! printf '%s\n' "$current" | grep -qxF -- "$line"; then
        changed="${changed}${changed:+,}${key}"
    fi
done < "$SNAPSHOT_FILE"
current_keys="$(printf '%s\n' "$current" | cut -d= -f1)"
while IFS= read -r key; do
    grep -q "^${key}=" "$SNAPSHOT_FILE" || changed="${changed}${changed:+,}${key}"
done <<<"$current_keys"

# The working branch must be a real branch other than the base.
branch="$(git -C "$TARGET_DIR" branch --show-current 2>/dev/null || true)"
base_snapshot="$(sed -n 's/^base_branch=//p' "$SNAPSHOT_FILE" | head -n 1)"
if [ -z "$branch" ] || [ "$branch" = "$base_snapshot" ]; then
    changed="${changed}${changed:+,}working_branch"
fi

[ -z "$changed" ] || stop "delivery target changed: ${changed}"
printf 'OK\n'
