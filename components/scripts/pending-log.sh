#!/usr/bin/env bash
# Keep every AI mistake / workflow stop entry until it has reached origin/main (issue #732).
# The rules for when to call it are in commands/work.md (shared log contract).
#
# Usage (from anywhere in the target repository):
#   pending-log.sh add <mistakes|stops> <pre-pr|post-pr> <entry-file>
#       Save one entry. The entry file has the keys of the log template in order, one line each, below
#       a "### <summary>" heading without a number. post-pr requires a PR number in issue_pr.
#   pending-log.sh link <issue_pr> [<entry-id>...]
#       Complete the issue_pr of entries saved before the issue or the PR existed. Without IDs,
#       "#N / PR #P" completes the "#N" entries that the current work saved, also when another branch
#       has taken them. "#N" entries of unknown or other work are only reported. Naming an ID states
#       that the entry belongs to the current work, for example when a parent hands it to its worker;
#       an entry that another living branch saved is refused.
#   pending-log.sh absorb <issue_pr>
#       Bring entries into logs/ of the current work branch. <issue_pr> names the current work: "#N"
#       before its PR exists, "#N / PR #P" afterwards. With a PR number no further entries of other
#       work are taken, because the PR body already lists the ones it contains.
#
# <issue_pr> is "#N", "PR #P" or "#N / PR #P"; an entry can also have "none".
#
# Output, tab-separated. <heading> is "<id> <summary>", as in the log:
#   saved <heading> <issue_pr>
#   linked <heading> <issue_pr>
#   unlinked <heading> <reason>
#   this-work|other-work <added|issue_pr-completed> <log file> <heading> <issue_pr>
#       absorb prints every pending entry that this branch contains, also when it is run again.
#       An entry without a PR number is this-work only if the current work is known to have saved it.
#   held <heading> <reason>
# Exit codes: 0 ok, 2 refused or failed (message on stderr).
#
# A held entry whose heading or issue_pr differs from the log stays pending until both agree: correct
# the log, complete the pending entry with link, or delete the pending file if the log is right.
#
# Store: <common git dir>/claude-code-kit/pending-logs. It is shared by all worktrees, outlives them,
# and a container worker can write to it only after the plan approval.
#   new/<kind>-<id>.md                entry that no branch has taken; its last line names its origin
#   claimed/<branch>/<kind>-<id>.md   entry taken by a branch
#   issue-pr/<kind>-<id>              completed issue_pr; it overrides the one in the entry
#   origin/<kind>-<id>                work that an entry was handed to; it overrides the last line
#   lock                              one command at a time works on the store
# Entries are never rewritten, only moved, so a repeated add still finds the text it was given.
set -euo pipefail

readonly ENTRIES_HEADING='## エントリ'
readonly PLACEHOLDER='（まだありません'
readonly ORIGIN_PREFIX='<!-- origin: '
readonly ISSUE_PR_PATTERN='^(#[1-9][0-9]*|PR #[1-9][0-9]*|#[1-9][0-9]* / PR #[1-9][0-9]*)$'
readonly USAGE='usage: pending-log.sh add <mistakes|stops> <pre-pr|post-pr> <entry-file> | link <issue_pr> [<entry-id>...] | absorb <issue_pr>'

die() {
    printf 'pending-log.sh: %s\n' "$*" >&2
    exit 2
}

SCRIPT_PATH="${BASH_SOURCE[0]}"
[ ! -L "$SCRIPT_PATH" ] || SCRIPT_PATH="$(readlink "$SCRIPT_PATH")"
COMPONENTS_DIR="$(cd "$(dirname "$SCRIPT_PATH")/.." && pwd -P)"

log_name() {
    case "$1" in
        mistakes) printf 'log_ai_mistakes.md' ;;
        stops) printf 'log_workflow_stops.md' ;;
        *) die "$USAGE" ;;
    esac
}

# /work-multi keeps the caller in the main checkout and names the worktree in work-dir.txt. A
# worktree that is already removed is no reason to lose an entry: the store is the same.
target_dir() {
    local session_tmp work_dir=""
    if session_tmp="$(bash "$COMPONENTS_DIR/hooks/lib/session-paths.sh" session-tmp-dir 2>/dev/null)" \
        && [ -f "$session_tmp/work-dir.txt" ]; then
        work_dir="$(cat "$session_tmp/work-dir.txt")"
    fi
    if [ -n "$work_dir" ] && [ -d "$work_dir" ]; then printf '%s' "$work_dir"; else pwd -P; fi
}

# The kernel releases the lock when this process ends, however it ends, so no stale lock can remain.
# python3 is already required by the toolkit; macOS has no flock command.
lock_store() {
    exec 9>"$STORE/lock"
    python3 -I -c '
import fcntl, sys, time
end = time.monotonic() + 30
while True:
    try:
        fcntl.flock(9, fcntl.LOCK_EX | fcntl.LOCK_NB)
        break
    except BlockingIOError:
        if time.monotonic() > end:
            sys.exit(1)
        time.sleep(0.05)
' || die 'cannot lock the pending store'
}

resolve_repository() {
    local target common
    target="$(target_dir)"
    REPO_ROOT="$(git -C "$target" rev-parse --show-toplevel 2>/dev/null)" || die 'not inside a git repository'
    common="$(cd "$REPO_ROOT" && cd "$(git rev-parse --git-common-dir)" && pwd -P)"
    BRANCH="$(git -C "$REPO_ROOT" branch --show-current)"
    STORE="$common/claude-code-kit/pending-logs"
    # Before the plan approval, the git directory is read-only for a container worker.
    if ! mkdir -p "$STORE/new" "$STORE/claimed" "$STORE/issue-pr" "$STORE/origin" "$STORE/tmp" 2>/dev/null \
        || ! TMP="$(mktemp -d "$STORE/tmp/XXXXXX" 2>/dev/null)"; then
        die 'cannot write to the pending store in the git directory'
    fi
    trap 'rm -rf "${TMP:?}" ${LOG_TMP:+"$LOG_TMP"}' EXIT
    lock_store
}

require_work_branch() {
    case "$BRANCH" in
        ''|main) die "$1 needs a work branch, not main or a detached HEAD" ;;
    esac
}

# Branch names contain "/", but a claim is one directory.
encode_branch() { local name=${1//%/%25}; printf '%s' "${name//\//%2F}"; }
decode_branch() { local name=${1//%2F//}; printf '%s' "${name//%25/%}"; }
branch_exists() { git -C "$REPO_ROOT" show-ref --verify --quiet "refs/heads/$1"; }

# --- the work that saved an entry ---

# The session, which covers the time before the work branch exists. All container workers share one
# session ID, so it does not identify a work there.
session_origin() {
    local id
    [ "${CLAUDE_CODE_KIT_CONTAINER_WORKER:-}" != 1 ] || return 0
    # shellcheck source=components/hooks/lib/session-id.sh
    id="$(source "$COMPONENTS_DIR/hooks/lib/session-id.sh" && session_id_resolve '')"
    case "$id" in process-*) ;; *) printf 'session %s' "$id" ;; esac
}

current_origin() {
    case "$BRANCH" in
        ''|main|worktree-*) session_origin ;;
        *) printf 'branch %s' "$BRANCH" ;;
    esac
}

saved_by_current_work() { # <entry>
    local origin session
    origin="$(entry_origin "$1")"
    [ "$origin" != "branch $BRANCH" ] || return 0
    session="$(session_origin)"
    [ -n "$session" ] && [ "$origin" = "$session" ]
}

# --- entries ---

all_entries() { find "$STORE/new" "$STORE/claimed" -type f -name '*.md' | sort; }
entry_name() { basename "$1" .md; }                         # <kind>-<id>
entry_id() { local name; name="$(entry_name "$1")"; printf '%s' "${name#*-}"; }
entry_title() { sed -n '1s/^### //p' "$1"; }
entry_text() { grep -v "^$ORIGIN_PREFIX" "$1"; }            # as it goes into the log
log_of() { log_name "$(entry_name "$1" | cut -d- -f1)"; }

entry_issue_pr() {
    local completed
    completed="$STORE/issue-pr/$(entry_name "$1")"
    if [ -f "$completed" ]; then cat "$completed"; else sed -n 's/^issue_pr: *//p' "$1"; fi
}

entry_origin() {
    local handed_over
    handed_over="$STORE/origin/$(entry_name "$1")"
    if [ -f "$handed_over" ]; then cat "$handed_over"; else sed -n "s/^$ORIGIN_PREFIX\(.*\) -->\$/\1/p" "$1"; fi
}

override() { # <issue-pr|origin> <entry> <value>
    printf '%s\n' "$3" >"$TMP/override"
    mv -f "$TMP/override" "$STORE/$1/$(entry_name "$2")"
}

has_pr() { [[ "$1" == *'PR #'* ]]; }

# Whether the issue_pr $2 only adds to $1. Any other change could replace the true origin.
completes() {
    case "$1" in
        none) [ "$2" != none ] ;;
        '#'*' / '*) return 1 ;;
        '#'*) [ "$1" != "$2" ] && [ "$1" = "${2%% / PR #*}" ] ;;
        *) return 1 ;;
    esac
}

# Prints the heading and, on the next line, the issue_pr of the entry with the ID $2 in the log $1;
# fails if the entry is not there.
log_record() {
    [ -f "$1" ] || return 1
    awk -v id="$2" -v start="$ENTRIES_HEADING" '
        $0 == start { body = 1 }
        body && $1 == "###" {
            if (found) exit
            if ($2 == id) { found = 1; heading = $0; sub(/^### /, "", heading) }
        }
        found && /^issue_pr:/ { issue_pr = $0; sub(/^issue_pr: */, "", issue_pr) }
        END { if (!found) exit 1; print heading; print issue_pr }' "$1"
}

# --- add ---

add() {
    local kind=$1 stage=$2 file=$3 template keys text body issue_pr date existing id
    template="$COMPONENTS_DIR/templates/$(log_name "$kind")"
    case "$stage" in pre-pr|post-pr) ;; *) die "$USAGE" ;; esac
    [ -f "$file" ] || die "entry file not found: $file"
    text="$(cat "$file")"
    body="$(sed 1d <<<"$text")"

    keys="$(awk '/^### YYYY/ { on = 1; next } /^```/ { on = 0 } on { sub(/:.*/, ""); print }' "$template")"
    [ -n "$keys" ] || die "cannot read the entry format from $template"
    grep -qE '^### [^[:space:]]' <<<"$(sed -n 1p <<<"$text")" || die 'the entry must start with "### <summary>"'
    ! grep -qE '^### [0-9]{4}-[0-9]{2}-[0-9]{2}' <<<"$(sed -n 1p <<<"$text")" \
        || die 'leave the number out of the heading; it is assigned here'
    # Every line is checked first: a line without ":" must not pass as a key.
    if grep -qvE '^[a-z_]+: *[^[:space:]]' <<<"$body" || [ "$(cut -d: -f1 <<<"$body")" != "$keys" ]; then
        die "below the heading, the entry needs exactly these keys in this order, each with a value on one line: $(tr '\n' ' ' <<<"$keys")"
    fi

    date="$(sed -n 's/^date: *//p' <<<"$body")"
    [[ "$date" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || die 'date must be YYYY-MM-DD'
    issue_pr="$(sed -n 's/^issue_pr: *//p' <<<"$body")"
    [ "$issue_pr" = none ] || [[ "$issue_pr" =~ $ISSUE_PR_PATTERN ]] \
        || die 'issue_pr must be "#N", "PR #P", "#N / PR #P", or "none" if neither exists yet'
    [ "$stage" = pre-pr ] || has_pr "$issue_pr" \
        || die 'an event after the PR was created needs its number in issue_pr: "#N / PR #P" or "PR #P"'

    # A repeated call, for example after a lost answer, must not record the event twice. The lock makes
    # this check and the save one step.
    while IFS= read -r existing; do
        [ "$(log_of "$existing")" = "$(log_name "$kind")" ] || continue
        if [ "$(entry_text "$existing" | sed -E '1s/^### [^ ]+ /### /')" = "$text" ]; then
            printf 'saved\t%s\t%s\n' "$(entry_title "$existing")" "$(entry_issue_pr "$existing")"
            return 0
        fi
    done < <(all_entries)

    # The ID stays the same up to the log in main, where it proves that the entry has arrived.
    while :; do
        id="$date-$(date +%H%M%S)$(printf '%03d' $((RANDOM % 1000)))"
        [ -n "$(find "$STORE/new" "$STORE/claimed" -name "$kind-$id.md")" ] || break
    done
    {
        printf '### %s %s\n%s\n' "$id" "$(sed -n '1s/^### //p' <<<"$text")" "$body"
        printf '%s%s -->\n' "$ORIGIN_PREFIX" "$(current_origin)"
    } >"$TMP/entry"
    mv "$TMP/entry" "$STORE/new/$kind-$id.md"
    printf 'saved\t%s\t%s\n' "$(entry_title "$STORE/new/$kind-$id.md")" "$issue_pr"
}

# --- link ---

link_entry() { # <entry> <issue_pr>
    local current
    current="$(entry_issue_pr "$1")"
    if [ "$current" != "$2" ]; then
        completes "$current" "$2" || die "$(entry_id "$1") has the issue_pr $current, which $2 would replace"
        override issue-pr "$1" "$2"
    fi
    printf 'linked\t%s\t%s\n' "$(entry_title "$1")" "$2"
}

# Links an entry that the caller named, and hands it to the current work: from here on the branch
# identifies the work, also for a caller in another session.
link_named_entry() { # <entry> <issue_pr>
    local origin current
    origin="$(entry_origin "$1")"
    current="$(current_origin)"
    if [ "$origin" != "$current" ] && [[ "$origin" == 'branch '* ]] && branch_exists "${origin#branch }"; then
        die "$(entry_id "$1") was saved by the work on ${origin#branch }"
    fi
    link_entry "$1" "$2"
    if [ "$origin" != "$current" ] && [[ "$current" == 'branch '* ]]; then override origin "$1" "$current"; fi
}

link_entries() {
    local issue_pr=$1 id file found
    shift
    if [ $# -gt 0 ]; then
        for id in "$@"; do
            found=no
            while IFS= read -r file; do
                [ "$(entry_id "$file")" = "$id" ] || continue
                found=yes
                link_named_entry "$file" "$issue_pr"
            done < <(all_entries)
            [ "$found" = yes ] || die "no pending entry with the ID $id"
        done
        return 0
    fi
    [[ "$issue_pr" == '#'*' / PR #'* ]] || die 'without entry IDs, link needs "#N / PR #P"'
    require_work_branch link
    # One issue can have several PRs, so the issue number alone does not make an entry part of this one.
    while IFS= read -r file; do
        [ "$(entry_issue_pr "$file")" = "${issue_pr%% / PR #*}" ] || continue
        if saved_by_current_work "$file"; then
            link_entry "$file" "$issue_pr"
        else
            printf 'unlinked\t%s\t%s\n' "$(entry_title "$file")" \
                'not known to be saved by this work; name its ID if it belongs to this PR'
        fi
    done < <(all_entries)
}

# --- absorb ---

# A PR number identifies a work, an issue number does not: several works can share an issue. Without a
# PR number, the work that saved the entry decides, as in link.
relation() { # <entry> <its issue_pr> <issue_pr of the current work>
    if has_pr "$2"; then
        if [ "$2" = "$3" ] || [ "$2" = "${3#* / }" ]; then echo this-work; else echo other-work; fi
    elif [ "$2" = "${3%% / PR #*}" ] && saved_by_current_work "$1"; then
        echo this-work
    else
        echo other-work
    fi
}

held() { printf 'held\t%s\t%s\n' "$(entry_title "$1")" "$2"; }

main_record() { log_record "$TMP/main-$(log_of "$1")" "$(entry_id "$1")"; }

# Only the same heading with the same issue_pr proves it. Otherwise the pending entry may be the last
# correct copy, for example after a wrong number was put into the log.
has_arrived() {
    local arrived
    arrived="$(main_record "$1")" || return 1
    [ "$arrived" = "$(entry_title "$1")"$'\n'"$(entry_issue_pr "$1")" ]
}

# Another branch can bring an entry into main before the work that saved it has a PR. The entry is kept
# so that link can still add the number. An abandoned work never calls link, so the wait is limited.
awaits_number() {
    local origin
    ! has_pr "$(entry_issue_pr "$1")" || return 1
    origin="$(entry_origin "$1")"
    case "$origin" in
        'branch '*) branch_exists "${origin#branch }" ;;
        *) [ -z "$(find "$1" -mtime +30)" ] ;;
    esac
}

drop() { rm -f "$1" "$STORE/issue-pr/$(entry_name "$1")" "$STORE/origin/$(entry_name "$1")"; }

# Prints why the log cannot take entries, or nothing.
log_problem() {
    local log="$REPO_ROOT/logs/$1"
    if [ -L "$REPO_ROOT/logs" ] || [ -L "$log" ]; then
        printf 'logs/%s is reached through a symbolic link' "$1"
    elif git -C "$REPO_ROOT" check-ignore -q "logs/$1"; then
        printf 'logs/%s is ignored by Git' "$1"
    elif [ -f "$log" ] && ! grep -qxF "$ENTRIES_HEADING" "$log"; then
        printf 'logs/%s has no "%s" heading' "$1" "$ENTRIES_HEADING"
    fi
}

LOG_TMP=""
# replace_log <log>: replaces the log with stdin in one step. The temporary file is beside it, because
# a rename is only atomic within one file system. mktemp creates it, so a planted link is not followed.
replace_log() {
    mkdir -p "$(dirname "$1")"
    LOG_TMP="$(mktemp "$1.XXXXXX")"
    if [ -f "$1" ]; then cp -p "$1" "$LOG_TMP"; else chmod "$(printf '%o' $((0666 & ~$(umask))))" "$LOG_TMP"; fi
    cat >"$LOG_TMP"
    mv -f "$LOG_TMP" "$1"
    LOG_TMP=""
}

write_entry() { # <entry> <log>
    local source=$2 entry
    [ -f "$2" ] || source="$COMPONENTS_DIR/templates/$(basename "$2")"
    entry="$(entry_text "$1" | ISSUE_PR="$(entry_issue_pr "$1")" \
        awk '/^issue_pr:/ { $0 = "issue_pr: " ENVIRON["ISSUE_PR"] } { print }')"
    # The command substitution drops the blank lines at the end of the log.
    printf '%s\n\n%s\n' "$(grep -v "^$PLACEHOLDER" "$source")" "$entry" >"$TMP/log"
    replace_log "$2" <"$TMP/log"
}

update_issue_pr() { # <log> <id> <issue_pr>
    ISSUE_PR=$3 awk -v id="$2" '
        $1 == "###" { inside = ($2 == id) }
        inside && /^issue_pr:/ { $0 = "issue_pr: " ENVIRON["ISSUE_PR"] }
        { print }' "$1" >"$TMP/log"
    replace_log "$1" <"$TMP/log"
}

# Takes the entry for this branch, or says why not. A claim ends with its branch: merge-pr.sh deletes
# a branch only after it has fetched origin/main, so a merged entry is dropped before it is seen here.
claim() { # <entry> <issue_pr of the current work>
    local file=$1 owner="" problem
    case "$file" in
        "$STORE/claimed/"*)
            owner="$(decode_branch "$(basename "$(dirname "$file")")")"
            [ "$owner" != "$BRANCH" ] || return 0
            if branch_exists "$owner"; then
                held "$file" "claimed by the branch $owner"
                return 0
            fi
            ;;
    esac
    if has_pr "$2" && [ "$(relation "$file" "$(entry_issue_pr "$file")" "$2")" = other-work ]; then
        held "$file" 'other work, left for the next PR'
        return 0
    fi
    problem="$(log_problem "$(log_of "$file")")"
    if [ -n "$problem" ]; then
        held "$file" "$problem"
        return 0
    fi
    mkdir -p "$OWN"
    mv "$file" "$OWN/"
}

# Brings one claimed entry into the log. Whatever an interrupted run left is completed here.
bring_in() { # <entry> <issue_pr of the current work>
    local file=$1 log id title pending record heading current action=added problem difference=""
    ! has_arrived "$file" || return 0
    log="$REPO_ROOT/logs/$(log_of "$file")"
    id="$(entry_id "$file")"
    title="$(entry_title "$file")"
    pending="$(entry_issue_pr "$file")"
    problem="$(log_problem "$(log_of "$file")")"
    if [ -n "$problem" ]; then held "$file" "$problem"; return 0; fi
    if main_record "$file" >/dev/null; then action='issue_pr-completed'; fi

    heading=$title current=$pending
    if record="$(log_record "$log" "$id")"; then
        heading="${record%%$'\n'*}"
        current="${record#*$'\n'}"
        if [ "$heading" != "$title" ]; then
            difference="logs/$(basename "$log") has the heading \"$heading\""
        elif completes "$current" "$pending"; then
            update_issue_pr "$log" "$id" "$pending"
            current=$pending
        elif [ "$current" != "$pending" ]; then
            difference="logs/$(basename "$log") has the issue_pr $current, the pending entry has $pending"
        fi
    elif [ "$action" = issue_pr-completed ]; then
        difference='the branch is behind origin/main, which already has the entry'
    else
        write_entry "$file" "$log"
    fi

    # An entry that this branch adds is always listed, as the log has it: the PR body depends on it.
    if [ -z "$difference" ] || [ "$action" = added ]; then
        printf '%s\t%s\tlogs/%s\t%s\t%s\n' "$(relation "$file" "$current" "$2")" "$action" "$(basename "$log")" \
            "$heading" "$current"
    fi
    [ -z "$difference" ] || held "$file" "$difference"
}

absorb() {
    local kind file
    require_work_branch absorb
    OWN="$STORE/claimed/$(encode_branch "$BRANCH")"
    for kind in mistakes stops; do
        # Without a readable origin/main nothing counts as arrived, so nothing is dropped.
        git -C "$REPO_ROOT" show "refs/remotes/origin/main:logs/$(log_name "$kind")" \
            >"$TMP/main-$(log_name "$kind")" 2>/dev/null || rm -f "$TMP/main-$(log_name "$kind")"
    done
    all_entries >"$TMP/entries"
    while IFS= read -r file; do
        if ! has_arrived "$file"; then
            claim "$file" "$1"
        elif ! awaits_number "$file"; then
            drop "$file"
        fi
    done <"$TMP/entries"
    for file in "$OWN"/*.md; do
        [ ! -f "$file" ] || bring_in "$file" "$1"
    done
    find "$STORE/claimed" -mindepth 1 -type d -empty -exec rmdir {} + 2>/dev/null || true # tidiness only
}

REPO_ROOT="" BRANCH="" STORE="" TMP="" OWN=""
subcommand="${1:-}"
[ $# -eq 0 ] || shift
case "$subcommand:$#" in
    add:3)
        resolve_repository
        add "$@"
        ;;
    link:0|absorb:0) die "$USAGE" ;;
    link:*|absorb:1)
        [[ "$1" =~ $ISSUE_PR_PATTERN ]] || die 'the current work must be "#N", "PR #P" or "#N / PR #P"'
        resolve_repository
        if [ "$subcommand" = link ]; then link_entries "$@"; else absorb "$1"; fi
        ;;
    *) die "$USAGE" ;;
esac
