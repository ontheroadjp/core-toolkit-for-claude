#!/usr/bin/env bash
# Functional test of container-worker.sh with a fake docker command (issue #601).
set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)
SCRIPT="$REPO_DIR/components/scripts/container-worker.sh"
export XDG_STATE_HOME
TMP_DIR=$(mktemp -d)
TMP_DIR=$(cd "$TMP_DIR" && pwd -P)
XDG_STATE_HOME="$TMP_DIR/state"
trap 'rm -rf "${TMP_DIR:?}"' EXIT

failures=0
check() {
  local description=$1
  shift
  if "$@"; then
    printf 'PASS: %s\n' "$description"
  else
    printf 'FAIL: %s\n' "$description"
    failures=$((failures + 1))
  fi
}
has() { grep -qF -- "$1" "$2"; }
lacks() { ! grep -qF -- "$1" "$2"; }
mounts() { grep -qxF "type=bind,src=$1,dst=$1${2:+,$2}" "$FAKE_STATE/args"; }
# Every bind mount must be read-only; only the login volume may be writable.
only_readonly_binds() { ! grep '^type=bind' "$FAKE_STATE/args" | grep -qv ',readonly$'; }
never_ran() { [ ! -e "$FAKE_STATE/args" ]; }
never_built() { [ ! -e "$FAKE_STATE/build-args" ]; }
built_target() { [ "$(grep -xA1 -- --target "$FAKE_STATE/build-args" | tail -n 1)" = "$1" ]; }
no_container() { [ -z "$(ls -A "$FAKE_STATE/containers")" ]; }

# The fake keeps the container after `run`, so the tests prove that the script removes it. Each file in
# containers/ is one container; its name is also its ID.
mkdir -p "$TMP_DIR/bin"
cat >"$TMP_DIR/bin/docker" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
# After `down` the daemon no longer answers.
if [ -e "$FAKE_STATE/down" ]; then echo 'cannot connect to the Docker daemon' >&2; exit 1; fi
case "$1 ${2:-}" in
  # FAKE_IMAGE=missing: the image exists only after a build. unbuildable: the build fails. slow: it hangs.
  'image inspect') [ -z "${FAKE_IMAGE:-}" ] || [ -e "$FAKE_STATE/built" ] ;;
  'ps '*)
    while [ "$1" != --filter ]; do shift; done
    pattern=${2#*=}
    ls "$FAKE_STATE/containers" | grep -E "${pattern/#^\//^}" || true
    ;;
  'rm -f') [ "${FAKE_MODE:-ok}" = stuck ] || rm -f "${FAKE_STATE:?}/containers/$3" ;;
  'build '*)
    printf '%s\n' "$@" | tee "$FAKE_STATE/build-args" >"$FAKE_STATE/args"
    echo 'build progress'
    if [ "${FAKE_IMAGE:-}" = slow ]; then touch "$FAKE_STATE/running"; exec sleep 3; fi
    if [ "${FAKE_IMAGE:-}" = unbuildable ]; then echo 'no space left on device' >&2; exit 1; fi
    touch "$FAKE_STATE/built"
    ;;
  'run '*)
    if [[ " $* " == *' --network none '* ]]; then
      if [ "${FAKE_METRICS:-}" = timeout ]; then exec sleep 10; fi
      [[ "$*" == *'dst=/logs,readonly'* ]] || exit 1
      printf '%s\n' "${FAKE_METRICS:-}"
      exit 0
    fi
    printf '%s\n' "$@" >"$FAKE_STATE/args"
    printf '%s' "${GH_TOKEN:-}" >"$FAKE_STATE/client-gh-token"
    # Only login runs without a cidfile.
    [[ " $* " == *' --cidfile '* ]] || exit 0
    while [ "$1" != --cidfile ]; do shift; done
    cidfile=$2
    while [ "$1" != --name ]; do shift; done
    if [ "${FAKE_MODE:-ok}" = conflict ]; then
      touch "$FAKE_STATE/containers/$2"
      echo 'name is already in use' >&2
      exit 125
    fi
    printf '%s' "$2" >"$cidfile"
    touch "$FAKE_STATE/containers/$2"
    cat >"$FAKE_STATE/prompt"
    if [[ -n "${CHANGE_LINK:-}" ]]; then
      unlink "$CHANGE_LINK"
      if [[ "$FAKE_MODE" == ok ]]; then ln -s elsewhere "$CHANGE_LINK"; fi
    fi
    # Prove what the container's shell does before the agent starts, with this run's environment.
    if [ -n "${FAKE_ENTRY:-}" ]; then
      settings=()
      while [ "$1" != bash ]; do [ "$1" != --env ] || settings+=("$2"); shift; done
      exec env "${settings[@]}" "TMPDIR=$FAKE_ENTRY" "${@:1:5}" sh -c 'mktemp >"$FAKE_STATE/made"'
    fi
    case "${FAKE_MODE:-ok}" in
      ok|stuck) printf '{"is_error":false,"result":"PLAN"}\n' ;;
      is_error) printf '{"is_error":true,"subtype":"success","result":"Not logged in"}\n' ;;
      crash) echo 'boom' >&2; exit 1 ;;
      # Workers that print their token; the second one across the column where the output is cut.
      leak) printf '{"is_error":false,"result":"PLAN %s"}\n' "$GH_TOKEN" ;;
      leak_crash) printf '%s\n%0495d%s\n' "$GH_TOKEN" 0 "$GH_TOKEN" >&2; exit 1 ;;
      timeout) exit 124 ;;
      # Prints a prepared Codex event stream, then ends with FAKE_EXIT or waits for a signal.
      events) cat "$FAKE_EVENTS"; exit "${FAKE_EXIT:-0}" ;;
      events_hang)
        trap 'exit 143' TERM
        cat "$FAKE_EVENTS"
        touch "$FAKE_STATE/running"
        while :; do sleep 0.1; done
        ;;
      killed) sleep 1.2; exit 137 ;;
      down) touch "$FAKE_STATE/down"; printf '{"is_error":false,"result":"PLAN"}\n' ;;
      hang)
        trap 'exit 143' TERM
        touch "$FAKE_STATE/running"
        while :; do sleep 0.1; done
        ;;
    esac
    ;;
esac
FAKE
# The installed CLIs, which decide the version that `build` puts into the image.
printf '#!/bin/sh\necho "2.3.4 (Claude Code)"\n' >"$TMP_DIR/bin/claude"
printf '#!/bin/sh\necho "codex-cli 5.6.7"\n' >"$TMP_DIR/bin/codex"
printf '#!/bin/sh\necho "8.9.10"\n' >"$TMP_DIR/bin/agy"
# The host's gh, logged in only if FAKE_GH_TOKEN is set, so that no real token is ever used. A read-only
# token can read the target repository unless its name says otherwise.
cat >"$TMP_DIR/bin/gh" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE_STATE/gh-calls"
if [ "$1" = api ]; then
  case "$GH_TOKEN" in
    expired-token) echo 'gh: Bad credentials (HTTP 401)' >&2; exit 1 ;;
    *) exit 0 ;;
  esac
fi
[ "$*" = 'auth token --hostname github.com' ] || exit 2
[ -n "${FAKE_GH_TOKEN+set}" ] || { echo 'no oauth token found' >&2; exit 1; }
printf '%s\n' "$FAKE_GH_TOKEN"
FAKE
unset CLAUDE_CODE_KIT_GH_READONLY_TOKEN GH_TOKEN GITHUB_TOKEN FAKE_GH_TOKEN
chmod +x "$TMP_DIR"/bin/{docker,claude,codex,agy,gh}
export PATH="$TMP_DIR/bin:$PATH"

SHARED="$TMP_DIR/shared"
mkdir -p "$SHARED/hooks"
git init -q "$SHARED"
export GIT_CONFIG_GLOBAL="$TMP_DIR/gitconfig"
git config --global core.hooksPath "$SHARED/hooks"
git config --global user.name tester
git config --global user.email test-fixture.invalid

TARGET="$TMP_DIR/target"
git init -q -b main "$TARGET"
mkdir -p "$TARGET/.claude" "$TARGET/.git/hooks"
ln -s "$REPO_DIR/components" "$TARGET/.toolkit"
cd "$TARGET"
printf 'do it\n' >"$TMP_DIR/prompt"

# The approval record that verify-session-approved.sh leaves for this session.
export CLAUDE_CODE_KIT_SESSION_ID=worker-test
export CLAUDE_CODE_KIT_STATE_HOME="$TMP_DIR/kit-state"
export CLAUDE_CODE_KIT_TMP_ROOT="$TMP_DIR/kit-tmp"
unset CLAUDE_CODE_KIT_SESSION_DIR CLAUDE_CODE_KIT_SESSION_APPROVED_FILE
SCOPE_FILE=$(bash "$REPO_DIR/components/hooks/lib/session-paths.sh" approved-scope)
SNAPSHOT_FILE=$(bash "$REPO_DIR/components/hooks/lib/session-paths.sh" delivery-snapshot)
mkdir -p "$(dirname "$SCOPE_FILE")" "$(dirname "$SNAPSHOT_FILE")"
approve() {
  printf 'tool:git_write\n' >"$SCOPE_FILE"
  printf 'scope_sha256=%s\n' "$(sha256sum <"$SCOPE_FILE" | cut -d' ' -f1)" >"$SNAPSHOT_FILE"
}

OUT="$TMP_DIR/out"
# Each run gets its own empty state directory.
new_state() { FAKE_STATE=$(mktemp -d "$TMP_DIR/state.XXXXXX"); export FAKE_STATE; mkdir "$FAKE_STATE/containers"; }
run() {
  local mode=$1
  shift
  new_state
  code=0
  FAKE_MODE=$mode bash "$SCRIPT" "$@" >"$OUT" 2>&1 || code=$?
}

run ok start "$TMP_DIR/prompt"
check 'start succeeds' [ "$code" -eq 0 ]
check 'start reports ok' has 'worker_status: ok' "$OUT"
check 'the default agent is Claude Code' has 'worker_agent: claude' "$OUT"
check 'Claude Code keeps the original login volume' has 'type=volume,src=claude-code-kit-worker-config,dst=/opt/worker/.claude' "$FAKE_STATE/args"
check 'start prints the worker answer' has 'PLAN' "$OUT"
check 'the prompt reaches the worker' has 'do it' "$FAKE_STATE/prompt"
check 'the container is removed after success' no_container
session_id=$(sed -n 's/^session_id: //p' "$OUT")
check 'the reported session id is the one passed to Claude Code' has "$session_id" "$FAKE_STATE/args"
check 'start mounts the repository read-only' mounts "$TARGET" readonly
check 'start has no writable bind mount' only_readonly_binds
# Repository, toolkit, shared hooks and the login volume.
check 'start mounts nothing else' [ "$(grep -c '^type=' "$FAKE_STATE/args")" -eq 4 ]
check 'a read-only run creates no placeholder directory' [ ! -e "$TARGET/.codex" ]

# Default temp tools and session-paths.sh use one directory in every worker (issue #675).
worker_tmp=/tmp/claude-code-kit/container-worker/$(env -u CLAUDE_CODE_KIT_TMP_ROOT CLAUDE_CODE_KIT_SESSION_ID=container-worker \
  bash "$REPO_DIR/components/hooks/lib/session-paths.sh" session-tmp-dir | sed 's|.*/||')
temp_settings() {
  grep -qxF "TMPDIR=$worker_tmp" "$FAKE_STATE/args" \
    && grep -qxF 'CLAUDE_CODE_KIT_SESSION_ID=container-worker' "$FAKE_STATE/args" \
    && grep -qxF 'CLAUDE_CODE_KIT_CONTAINER_WORKER=1' "$FAKE_STATE/args"
}
check 'start sets the session temp directory' temp_settings
# An email address in a commit message blocks the review (issue #729).
no_commit_attribution() { grep -xFA1 -- --settings "$FAKE_STATE/args" | grep -qxF '{"attribution":{"commit":""}}'; }
check 'start turns off commit attribution' no_commit_attribution
FAKE_ENTRY="$TMP_DIR/entry/tmp" run ok start "$TMP_DIR/prompt"
check 'the temp directory exists before the agent starts' [ "$(dirname "$(cat "$FAKE_STATE/made")")" = "$TMP_DIR/entry/tmp" ]
touch "$TMP_DIR/not-a-directory"
FAKE_ENTRY="$TMP_DIR/not-a-directory/tmp" run ok start "$TMP_DIR/prompt"
check 'a temp directory that cannot be created fails the run' has 'worker_status: failed' "$OUT"
check 'the agent does not start without its temp directory' [ ! -e "$FAKE_STATE/made" ]

# An earlier approval in the session must not open the default modes.
approve
run ok start "$TMP_DIR/prompt"
check 'start stays read-only even with an approval record' only_readonly_binds
check 'start keeps the original prompt' cmp "$TMP_DIR/prompt" "$FAKE_STATE/prompt"
run ok resume "$session_id" "$TMP_DIR/prompt"
check 'resume without --approved mounts the repository read-only' mounts "$TARGET" readonly
check 'resume without --approved has no writable bind mount' only_readonly_binds
notice='# Fresh shell: previous variables and functions (including tool helpers) are gone. Recover values and redefine helpers before use.'
check 'planning resume starts with a reset notice' test "$(head -1 "$FAKE_STATE/prompt")" = "$notice"

# Isolate the host scripts so a test cannot change real implementation history.
test_approval() {
  local scripts="$TMP_DIR/kit/components/scripts"
  mkdir -p "$scripts"
  cp "$SCRIPT" "$scripts/"
  local SCRIPT="$scripts/container-worker.sh"
  ln -s "$REPO_DIR/components/hooks" "$scripts/../hooks"
  for dep in check-delivery-snapshot.sh gh-readonly-token.sh worker-metrics.py; do
    ln -s "$REPO_DIR/components/scripts/$dep" "$scripts/$dep"
  done
  cat >"$scripts/verify-session-approved.sh" <<'VERIFY'
echo "${1:-verify}" >>"$FAKE_STATE/steps"
if [[ ${1:-} == release ]]; then
  echo 'OK: released'
  exit "${RELEASE_CODE:-0}"
fi
echo "${VERDICT:-OK: verified}"
exit "${VERIFY_CODE:-0}"
VERIFY
  cat >"$scripts/implementation-history.py" <<'HISTORY'
import os, sys
if sys.argv[1] == "begin":
    with open(os.environ["FAKE_STATE"] + "/steps", "a") as output:
        print(*sys.argv[1:], file=output)
    sys.exit(int(os.getenv("BEGIN_CODE", "0")))
HISTORY
  args=(resume-approved --agent claude "$session_id" "$TMP_DIR/prompt")
  first=(work-multi 834 0123456789012345678901234567890123456789)
  run ok "${args[@]}" parent --changed
  check 'invalid mode arguments have no side effects' test ! -e "$FAKE_STATE/steps"
  VERDICT=NG run ok "${args[@]}" "${first[@]}"
  check 'bad verdict stops before release' test "$(cat "$FAKE_STATE/steps")" = verify
  check 'bad verdict never resumes' never_ran
  VERIFY_CODE=3 run ok "${args[@]}" "${first[@]}"
  check 'failed verification stops despite OK' test "$code" = 3
  check 'failed verification never resumes' never_ran
  RELEASE_CODE=1 run ok "${args[@]}" "${first[@]}"
  check 'failed release never resumes' never_ran
  check 'failed release skips history' lacks begin "$FAKE_STATE/steps"
  run ok "${args[@]}" "${first[@]}" --changed
  check 'first approval resumes' test "$code" = 0
  check 'verify, release and record once' test "$(cat "$FAKE_STATE/steps")" = "verify
release
begin --entry work-multi --session $session_id --agent claude --issue 834 --base ${first[2]} --changed"
  check 'first approval delivers notice' test "$(head -1 "$FAKE_STATE/prompt")" = "$notice"
  for route in parent reapproved; do
    run ok "${args[@]}" "$route"
    check "$route resumes" test "$code" = 0
    check "$route skips begin" test "$(cat "$FAKE_STATE/steps")" = $'verify\nrelease'
  done
  run ok resume --approved "$session_id" "$TMP_DIR/prompt"
  check 'retry skips all approval steps' test ! -e "$FAKE_STATE/steps"
  BEGIN_CODE=1 run ok "${args[@]}" work 835 "${first[2]}"
  check 'history warning reaches parent' has 'Implementation history unavailable' "$OUT"
  check 'history failure allows resume' test "$code" = 0
}
test_approval

run ok resume --approved "$session_id" "$TMP_DIR/prompt"
check 'an approved resume succeeds' [ "$code" -eq 0 ]
check 'approved resume preserves the prompt after notice' test "$(cat "$FAKE_STATE/prompt")" = "$notice
do it"
check 'an approved resume continues the same session' grep -qxF -- "$session_id" "$FAKE_STATE/args"
check 'an approved resume makes the repository writable' mounts "$TARGET"
check 'resume sets the same session temp directory' temp_settings
check 'resume turns off commit attribution' no_commit_attribution
for path in "$TARGET"/{.git/config,.git/hooks,.claude,.codex,.agents,.agent,_agents,_agent,.gemini} "$REPO_DIR" "$SHARED"; do
  check "read-only mount: ${path##*/}" grep -qxF "type=bind,src=$path,dst=$path,readonly" "$FAKE_STATE/args"
done
check 'installed .toolkit is protected' mounts "$TARGET/.toolkit" readonly
check 'nothing else is mounted' [ "$(grep -c '^type=' "$FAKE_STATE/args")" -eq 14 ]
check 'approval does not create L0' [ ! -e "$TARGET/docs/L0_concept" ]
mkdir -p "$TARGET/docs/L0_concept"
run ok resume --approved "$session_id" "$TMP_DIR/prompt"
check 'existing L0 stays read-only' mounts "$TARGET/docs/L0_concept" readonly
rmdir "$TARGET/docs/L0_concept"
for path in .codex .agents .agent _agents _agent .gemini; do
  check "a protected directory that was absent is removed again: $path" [ ! -e "$TARGET/$path" ]
done
check 'a protected directory that existed is kept' [ -d "$TARGET/.git/hooks" ]
for mode in ok crash timeout; do
  CHANGE_LINK="$TARGET/.toolkit" run "$mode" resume --approved "$session_id" "$TMP_DIR/prompt"
  check "$mode: link tampering fails" [ "$code" -eq 1 ]
  check "$mode: failed header" grep -qx 'worker_status: failed' "$OUT"
  check "$mode: restoration reported" grep -Fxq '.toolkit changed; original link restored' "$OUT"
  check "$mode: original link restored" [ "$(readlink "$TARGET/.toolkit")" = "$REPO_DIR/components" ]
done
mv "$TARGET/.git/hooks" "$TMP_DIR/hooks-aside"
run ok resume --approved "$session_id" "$TMP_DIR/prompt"
check 'absent Git hooks are protected too' grep -qxF "type=bind,src=$TARGET/.git/hooks,dst=$TARGET/.git/hooks,readonly" "$FAKE_STATE/args"
mv "$TMP_DIR/hooks-aside" "$TARGET/.git/hooks"
mkdir "$TARGET/.agents"
printf 'rule\n' >"$TARGET/.agents/rule.md"
run ok resume --approved "$session_id" "$TMP_DIR/prompt"
check 'an existing agy directory is protected' mounts "$TARGET/.agents" readonly
check 'an existing agy directory is kept' [ "$(cat "$TARGET/.agents/rule.md")" = rule ]
rm -r "${TARGET:?}/.agents"

printf 'tool:gh_label_write\n' >>"$SCOPE_FILE"
run ok resume --approved "$session_id" "$TMP_DIR/prompt"
check 'an approval for another scope is refused' [ "$code" -eq 2 ]
check 'an approval for another scope starts no container' never_ran
rm -f "$SNAPSHOT_FILE"
run ok resume --approved "$session_id" "$TMP_DIR/prompt"
check 'a missing approval record is refused' [ "$code" -eq 2 ]
check 'a missing approval record is explained' has 'approval state is unknown' "$OUT"
check 'a missing approval record starts no container' never_ran
approve
CLAUDE_CODE_KIT_SESSION_ID=other-session run ok resume --approved "$session_id" "$TMP_DIR/prompt"
check 'an approval from another session is refused' [ "$code" -eq 2 ]
run ok resume --unknown "$session_id" "$TMP_DIR/prompt"
check 'an unknown resume option is refused' [ "$code" -eq 2 ]

# A new conversation can be writable too, under the same approval (issue #768).
run ok start --approved "$TMP_DIR/prompt"
check 'an approved start succeeds' [ "$code" -eq 0 ]
check 'an approved start makes the repository writable' mounts "$TARGET"
for path in "$TARGET"/{.git/config,.git/hooks,.claude,.codex,.agents,.agent,_agents,_agent,.gemini} "$REPO_DIR" "$SHARED"; do
  check "approved start: read-only mount: ${path##*/}" mounts "$path" readonly
done
check 'an approved start protects .toolkit' mounts "$TARGET/.toolkit" readonly
check 'an approved start mounts nothing else' [ "$(grep -c '^type=' "$FAKE_STATE/args")" -eq 14 ]
fresh_id=$(sed -n 's/^session_id: //p' "$OUT")
check 'an approved start reports its session id' grep -qxF -- "$fresh_id" "$FAKE_STATE/args"
check 'an approved start is a new conversation' [ "$fresh_id" != "$session_id" ]
check 'an approved start resumes nothing' lacks '--resume' "$FAKE_STATE/args"
printf 'tool:gh_label_write\n' >>"$SCOPE_FILE"
run ok start --approved "$TMP_DIR/prompt"
check 'start: an approval for another scope is refused' [ "$code" -eq 2 ]
check 'start: an approval for another scope starts no container' never_ran
rm -f "$SNAPSHOT_FILE"
run ok start --approved "$TMP_DIR/prompt"
check 'start: a missing approval record is refused' [ "$code" -eq 2 ]
check 'start: a missing approval record is explained' has 'approval state is unknown' "$OUT"
check 'start: a missing approval record starts no container' never_ran
approve
CLAUDE_CODE_KIT_SESSION_ID=other-session run ok start --approved "$TMP_DIR/prompt"
check 'start: an approval from another session is refused' [ "$code" -eq 2 ]
check 'start: an approval from another session starts no container' never_ran

# Shared hooks inside a home directory that is itself a Git repository.
FAKE_HOME="$TMP_DIR/home"
git init -q "$FAKE_HOME"
mkdir -p "$FAKE_HOME/dotfiles/hooks"
git config --global core.hooksPath "$FAKE_HOME/dotfiles/hooks"
HOME="$FAKE_HOME" run ok start "$TMP_DIR/prompt"
check 'a home directory repository is not mounted' lacks "src=$FAKE_HOME,dst" "$FAKE_STATE/args"
check 'only its hooks directory is mounted' grep -qxF "type=bind,src=$FAKE_HOME/dotfiles/hooks,dst=$FAKE_HOME/dotfiles/hooks,readonly" "$FAKE_STATE/args"
git config --global core.hooksPath "$FAKE_HOME"
HOME="$FAKE_HOME" run ok start "$TMP_DIR/prompt"
check 'the home directory as hooks directory is refused' [ "$code" -eq 2 ]
git init -q "$TMP_DIR"
mkdir -p "$TMP_DIR/parent-hooks"
git config --global core.hooksPath "$TMP_DIR/parent-hooks"
run ok start "$TMP_DIR/prompt"
check 'a repository above the target is not mounted' lacks "src=$TMP_DIR,dst" "$FAKE_STATE/args"
git config --global core.hooksPath "$SHARED/hooks"

run ok resume "$session_id" "$TMP_DIR/prompt"
check 'resume succeeds' [ "$code" -eq 0 ]
check 'resume continues the same session' grep -qxF -- '--resume' "$FAKE_STATE/args"
check 'resume reports the same session id' has "session_id: $session_id" "$OUT"
run ok resume 'not-an-id' "$TMP_DIR/prompt"
check 'resume refuses an invalid session id' [ "$code" -eq 2 ]

run is_error start "$TMP_DIR/prompt"
check 'is_error exits 1' [ "$code" -eq 1 ]
check 'is_error is a failure with its message' has 'Not logged in' "$OUT"
check 'is_error leaves no container' no_container
run crash start "$TMP_DIR/prompt"
check 'a crash exits 1' [ "$code" -eq 1 ]
check 'a crash reports failed' has 'worker_status: failed' "$OUT"
check 'a crash shows stderr' has 'boom' "$OUT"
check 'a crash leaves no container' no_container
run timeout start "$TMP_DIR/prompt"
check 'a timeout exits 1' [ "$code" -eq 1 ]
check 'a timeout is reported' has 'worker_status: timeout' "$OUT"
check 'a timeout leaves no container' no_container
CLAUDE_CODE_KIT_WORKER_TIMEOUT=1 run killed start "$TMP_DIR/prompt"
check 'a timeout that needed SIGKILL is a timeout' has 'worker_status: timeout' "$OUT"
run killed start "$TMP_DIR/prompt"
check 'a kill before the limit is a failure' has 'worker_status: failed' "$OUT"
run down start "$TMP_DIR/prompt"
check 'an unverified removal is reported as unknown' has 'container: UNKNOWN' "$OUT"
check 'an unverified removal is never reported as removed' lacks 'container: removed' "$OUT"
code=0
bash "$SCRIPT" stop >"$OUT" 2>&1 || code=$?
check 'stop fails when Docker cannot be queried' [ "$code" -eq 2 ]
run stuck start "$TMP_DIR/prompt"
check 'a container that cannot be removed is reported' has 'container: LEFT BEHIND' "$OUT"

for signal in INT TERM HUP; do
  new_state
  # Background jobs inherit an ignored SIGINT, which bash cannot trap, so restore the default.
  FAKE_MODE=hang env --default-signal=INT bash "$SCRIPT" start "$TMP_DIR/prompt" >"$OUT" 2>&1 &
  pid=$!
  for _ in $(seq 100); do [ ! -e "$FAKE_STATE/running" ] || break; sleep 0.1; done
  kill "-$signal" "$pid"
  code=0
  wait "$pid" || code=$?
  check "SIG$signal exits 130" [ "$code" -eq 130 ]
  check "SIG$signal is reported" has 'worker_status: interrupted' "$OUT"
  check "SIG$signal still reports the session id" grep -qE '^session_id: [0-9a-f-]{36}$' "$OUT"
  check "SIG$signal leaves no container" no_container
done

run conflict start "$TMP_DIR/prompt"
check 'a name conflict fails' [ "$code" -eq 1 ]
check 'a name conflict never removes the other container' [ -n "$(ls "$FAKE_STATE/containers")" ]
# The conflicting container is still there, so keep the same state for the leftover cases.
code=0
bash "$SCRIPT" start "$TMP_DIR/prompt" >"$OUT" 2>&1 || code=$?
check 'start refuses while a container exists' [ "$code" -eq 2 ]
bash "$SCRIPT" stop >"$OUT" 2>&1
check 'stop removes the leftover container' no_container

# One writer or several readers of different agents (issue #684).
# shellcheck disable=SC2016 # expanded by the inner shell
WRITER="claude-code-kit-worker-$(bash -c '. "$1"; repo_key_resolve "$2"' _ "$REPO_DIR/components/hooks/lib/session-id.sh" "$TARGET")"
mkdir -p "$TARGET/.codex"
# beside <running container> <arguments>: runs the script while another container exists.
beside() {
  local other=$1
  shift
  new_state
  touch "$FAKE_STATE/containers/$other"
  code=0
  FAKE_MODE=ok bash "$SCRIPT" "$@" >"$OUT" 2>&1 || code=$?
}
beside "$WRITER-codex" start "$TMP_DIR/prompt"
check 'a reader starts beside a reader of another agent' [ "$code" -eq 0 ]
check 'a reader is named after its agent' grep -qxF -- "$WRITER-claude" "$FAKE_STATE/args"
check 'a finished reader leaves the other reader running' [ "$(ls "$FAKE_STATE/containers")" = "$WRITER-codex" ]
beside "$WRITER-codex" resume "$session_id" "$TMP_DIR/prompt"
check 'a read-only resume starts beside a reader of another agent' [ "$code" -eq 0 ]
beside "$WRITER-claude" start "$TMP_DIR/prompt"
check 'a second reader of the same agent is refused' [ "$code" -eq 2 ]
check 'a second reader of the same agent starts no container' never_ran
beside "$WRITER" start "$TMP_DIR/prompt"
check 'a reader is refused beside a writer' [ "$code" -eq 2 ]
for other in "$WRITER" "$WRITER-claude" "$WRITER-codex" "$WRITER-agy"; do
  beside "$other" resume --approved "$session_id" "$TMP_DIR/prompt"
  check "a writer is refused beside ${other#claude-code-kit-worker-}" [ "$code" -eq 2 ]
  check "the refused writer starts no container beside ${other#claude-code-kit-worker-}" never_ran
  beside "$other" start --approved "$TMP_DIR/prompt"
  check "a new writer is refused beside ${other#claude-code-kit-worker-}" [ "$code" -eq 2 ]
  check "the refused new writer starts no container beside ${other#claude-code-kit-worker-}" never_ran
done
beside unrelated-worker resume --approved "$session_id" "$TMP_DIR/prompt"
check 'a writer starts when no worker runs' [ "$code" -eq 0 ]
check 'a writer has the name without an agent' grep -qxF -- "$WRITER" "$FAKE_STATE/args"
new_state
touch "$FAKE_STATE/containers"/{"$WRITER","$WRITER-codex","$WRITER-agy",unrelated-worker}
bash "$SCRIPT" stop >"$OUT" 2>&1
check 'stop removes every worker of the repository and nothing else' [ "$(ls "$FAKE_STATE/containers")" = unrelated-worker ]
rm -r "${TARGET:?}/.codex"

# A missing image is built on the way; a Docker that does not answer is a different error (issue #676).
run ok start "$TMP_DIR/prompt"
check 'an existing image is not built again' never_built
FAKE_IMAGE=missing run ok start "$TMP_DIR/prompt"
check 'start without an image succeeds' [ "$code" -eq 0 ]
check 'start without an image builds the image of the agent' built_target claude
check 'start without an image prints the worker answer' has 'PLAN' "$OUT"
check 'start runs the image that it built' grep -qxF -- "$(grep -xA1 -- -t "$FAKE_STATE/build-args" | tail -n 1)" "$FAKE_STATE/args"
new_state
FAKE_IMAGE=missing bash "$SCRIPT" start "$TMP_DIR/prompt" >"$OUT" 2>/dev/null || true
check 'an automatic build keeps the header first on stdout' [ "$(head -n 1 "$OUT")" = 'worker_status: ok' ]
check 'the output of an automatic build stays out of stdout' lacks 'build progress' "$OUT"
for option in '' --approved; do
  # shellcheck disable=SC2086 # no argument if empty
  FAKE_IMAGE=missing run ok resume $option "$session_id" "$TMP_DIR/prompt"
  check "resume $option without an image succeeds" [ "$code" -eq 0 ]
  check "resume $option without an image builds it" built_target claude
done
mv "$SNAPSHOT_FILE" "$TMP_DIR/snapshot-aside"
FAKE_IMAGE=missing run ok resume --approved "$session_id" "$TMP_DIR/prompt"
check 'a resume without an approval record is refused before a build' [ "$code" -eq 2 ]
check 'the refused resume builds nothing' never_built
mv "$TMP_DIR/snapshot-aside" "$SNAPSHOT_FILE"
FAKE_IMAGE=unbuildable run ok start "$TMP_DIR/prompt"
check 'a failed build is an environment error' [ "$code" -eq 2 ]
check 'a failed build shows its reason' has 'no space left on device' "$OUT"
check 'a failed build starts no container' lacks '--cidfile' "$FAKE_STATE/args"
for subcommand in start "resume $session_id"; do
  new_state
  touch "$FAKE_STATE/down"
  code=0
  # shellcheck disable=SC2086 # split into arguments on purpose
  FAKE_IMAGE=missing bash "$SCRIPT" $subcommand "$TMP_DIR/prompt" >"$OUT" 2>&1 || code=$?
  check "${subcommand%% *} without a Docker daemon is an environment error" [ "$code" -eq 2 ]
  check "${subcommand%% *} without a Docker daemon says so" has 'Docker is unavailable' "$OUT"
  check "${subcommand%% *} without a Docker daemon shows the reason" has 'cannot connect to the Docker daemon' "$OUT"
  check "${subcommand%% *} without a Docker daemon does not suggest a build" lacks 'container-worker.sh build' "$OUT"
  check "${subcommand%% *} without a Docker daemon starts nothing" never_ran
done
run ok start "$TMP_DIR/absent"
check 'a missing prompt file is refused' [ "$code" -eq 2 ]
run ok unknown
check 'an unknown subcommand is refused' [ "$code" -eq 2 ]

# --- Codex CLI (issue #657) ---
thread=0199a213-81c0-7800-8aa1-bbab2a035a53
other=0199a213-81c0-7800-8aa1-bbab2a035a54
export FAKE_EVENTS="$TMP_DIR/events"
events() { printf '%s\n' "$@" >"$FAKE_EVENTS"; }
started="{\"type\":\"thread.started\",\"thread_id\":\"$thread\"}"
turn='{"type":"turn.started"}'
answer='{"type":"item.completed","item":{"id":"i1","type":"agent_message","text":"CODEX PLAN"}}'
completed='{"type":"turn.completed","usage":{"input_tokens":1,"output_tokens":1}}'
retry='{"type":"error","message":"Reconnecting... 1/5"}'
turn_failed='{"type":"turn.failed","error":{"message":"usage limit reached"}}'

mv "$TARGET/.toolkit" "$TMP_DIR/shared-aside"
run ok start --agent codex "$TMP_DIR/prompt"
check 'codex needs the shared toolkit' [ "$code" -eq 2 ]
check 'nothing runs without the toolkit' never_ran
mv "$TMP_DIR/shared-aside" "$TARGET/.toolkit"
mkdir -p "$TARGET/.codex"

events "$started" "$turn" \
  '{"type":"item.completed","item":{"id":"i0","type":"agent_message","text":"PROGRESS"}}' "$answer" "$completed"
OPENAI_API_KEY=host-secret CODEX_API_KEY=host-secret ANTHROPIC_API_KEY=host-secret \
  run events start --agent codex "$TMP_DIR/prompt"
check 'codex start succeeds' [ "$code" -eq 0 ]
check 'codex start reports ok' has 'worker_status: ok' "$OUT"
check 'codex start reports the agent' has 'worker_agent: codex' "$OUT"
check 'codex start reports the thread id' has "session_id: $thread" "$OUT"
check 'codex start prints the final message' [ "$(sed '1,/^---$/d' "$OUT")" = 'CODEX PLAN' ]
check 'the prompt reaches codex' has 'do it' "$FAKE_STATE/prompt"
check 'codex start runs codex exec' [ "$(tail -n 7 "$FAKE_STATE/args" | xargs)" = 'codex exec --json --dangerously-bypass-approvals-and-sandbox -c shell_environment_policy.ignore_default_excludes=true -' ]
check 'codex start has no writable bind mount' only_readonly_binds
check 'codex start sets the session temp directory' temp_settings
check 'codex mounts only its own login volume' [ "$(grep '^type=volume' "$FAKE_STATE/args")" = 'type=volume,src=claude-code-kit-worker-config-codex,dst=/opt/worker/.codex' ]
check 'host API keys are not passed on' lacks 'API_KEY' "$FAKE_STATE/args"
check 'host API key values are not passed on' lacks 'host-secret' "$FAKE_STATE/args"

run events resume --agent codex "$thread" "$TMP_DIR/prompt"
check 'codex resume succeeds' [ "$code" -eq 0 ]
check 'codex receives notice' test "$(head -1 "$FAKE_STATE/prompt")" = "$notice"
check 'codex resume continues the thread' [ "$(tail -n 9 "$FAKE_STATE/args" | xargs)" = "codex exec resume --json --dangerously-bypass-approvals-and-sandbox -c shell_environment_policy.ignore_default_excludes=true $thread -" ]
check 'codex resume without --approved has no writable bind mount' only_readonly_binds
run events resume --agent codex "$other" "$TMP_DIR/prompt"
check 'an answer from another thread is a failure' has 'worker_status: failed' "$OUT"
check 'a failed resume keeps the requested id' has "session_id: $other" "$OUT"

approve
mv "$TARGET/.claude" "$TMP_DIR/claude-aside"
run events resume --approved --agent codex "$thread" "$TMP_DIR/prompt"
check 'an approved codex resume succeeds' [ "$code" -eq 0 ]
check 'approved codex receives notice' test "$(head -1 "$FAKE_STATE/prompt")" = "$notice"
check 'an approved codex resume makes the repository writable' mounts "$TARGET"
for path in .git/config .git/hooks .claude .codex; do
  check "codex: read-only mount: $path" mounts "$TARGET/$path" readonly
done
check 'an absent .claude is removed again' [ ! -e "$TARGET/.claude" ]
run events start --approved --agent codex "$TMP_DIR/prompt"
check 'an approved codex start succeeds' [ "$code" -eq 0 ]
check 'an approved codex start makes the repository writable' mounts "$TARGET"
check 'an approved codex start keeps its directory read-only' mounts "$TARGET/.codex" readonly
check 'an approved codex start is a new conversation' lacks resume "$FAKE_STATE/args"
mv "$TMP_DIR/claude-aside" "$TARGET/.claude"
rm -f "$SNAPSHOT_FILE"
run events resume --agent codex --approved "$thread" "$TMP_DIR/prompt"
check 'codex: a missing approval record is refused' [ "$code" -eq 2 ]
check 'codex: a missing approval record starts no container' never_ran

# codex_case <description> <expected status> <exit code of codex> <event>...
codex_case() {
  local description=$1 expected=$2 exit_code=$3
  shift 3
  events "$@"
  FAKE_EXIT=$exit_code run events start --agent codex "$TMP_DIR/prompt"
  check "codex: $description" has "worker_status: $expected" "$OUT"
}
codex_case 'a recovered retry is a success' ok 0 "$started" "$turn" "$retry" "$answer" "$completed"
codex_case 'a later turn decides the result' ok 0 "$started" "$turn" "$completed" "$turn" "$answer" "$completed"
codex_case 'a completed run with a non-zero exit is a failure' failed 1 "$started" "$turn" "$answer" "$completed"
codex_case 'a failed turn is a failure' failed 0 "$started" "$turn" "$answer" "$turn_failed"
check 'codex: a failed turn shows its error' has 'usage limit reached' "$OUT"
codex_case 'a failed turn is not hidden by a later one' failed 0 "$started" "$turn" "$turn_failed" "$turn" "$answer" "$completed"
codex_case 'an error after the completion is a failure' failed 0 "$started" "$turn" "$answer" "$completed" "$retry"
check 'codex: a final error is shown' has 'Reconnecting' "$OUT"
codex_case 'an unfinished turn is a failure' failed 0 "$started" "$turn" "$answer"
codex_case 'an unfinished later turn is a failure' failed 0 "$started" "$turn" "$answer" "$completed" "$turn"
codex_case 'a last turn without a message is a failure' failed 0 "$started" "$turn" "$answer" "$completed" "$turn" "$completed"
codex_case 'an empty message is a failure' failed 0 "$started" "$turn" "${answer/CODEX PLAN/}" "$completed"
codex_case 'a line that is not JSON is a failure' failed 0 "$started" 'warning: text' "$turn" "$answer" "$completed"
codex_case 'a line that is not an object is a failure' failed 0 "$started" '1' "$turn" "$answer" "$completed"
codex_case 'a second thread is a failure' failed 0 "$started" "${started/$thread/$other}" "$turn" "$answer" "$completed"
codex_case 'a missing thread id is a failure' failed 0 "$turn" "$answer" "$completed"
check 'codex: a missing thread id is reported as unknown' has 'session_id: unknown' "$OUT"
codex_case 'an empty thread id is a failure' failed 0 "${started/$thread/}" "$turn" "$answer" "$completed"
check 'codex: an empty thread id exits 1' [ "$code" -eq 1 ]
check 'codex: an empty thread id is reported as unknown' has 'session_id: unknown' "$OUT"
codex_case 'an invalid thread id is a failure' failed 0 "${started/$thread/--last}" "$turn" "$answer" "$completed"
check 'codex: an invalid thread id is not reported' has 'session_id: unknown' "$OUT"
run crash start --agent codex "$TMP_DIR/prompt"
check 'codex: a crash without events is a failure' has 'worker_status: failed' "$OUT"
check 'codex: a crash shows stderr' has 'boom' "$OUT"

codex_case 'a timeout is reported' timeout 124 "$started" "$turn"
check 'codex: a timeout keeps the thread id' has "session_id: $thread" "$OUT"
# The interrupted stream ends in the middle of an event.
printf '%s\n%s\n{"type":"item.comp' "$started" "$turn" >"$FAKE_EVENTS"
new_state
FAKE_MODE=events_hang bash "$SCRIPT" start --agent codex "$TMP_DIR/prompt" >"$OUT" 2>&1 &
pid=$!
for _ in $(seq 100); do [ ! -e "$FAKE_STATE/running" ] || break; sleep 0.1; done
kill -TERM "$pid"
code=0
wait "$pid" || code=$?
check 'codex: an interruption exits 130' [ "$code" -eq 130 ]
check 'codex: an interruption is reported' has 'worker_status: interrupted' "$OUT"
check 'codex: an interruption keeps the thread id' has "session_id: $thread" "$OUT"
check 'codex: an interruption leaves no container' no_container

# --- Antigravity CLI (issue #659) ---
agy_init="{\"event\":\"init\",\"conversation_id\":\"$thread\",\"init\":{}}"
agy_step="{\"event\":\"step_update\",\"step_update\":{\"conversation_id\":\"$thread\",\"state\":\"DONE\",\"text_delta\":\"PROGRESS\"}}"
agy_result="{\"event\":\"result\",\"result\":{\"conversation_id\":\"$thread\",\"status\":\"SUCCESS\",\"response\":\"AGY PLAN\"}}"
agy_error='{"event":"result","result":{"conversation_id":"","status":"ERROR","response":"","error":"authentication failed or timed out"}}'
agy_command='agy --no-server --input-format stream-json --output-format stream-json --dangerously-skip-permissions'

mv "$TARGET/.toolkit" "$TMP_DIR/shared-aside"
run events start --agent agy "$TMP_DIR/prompt"
check 'agy needs the toolkit in .toolkit' [ "$code" -eq 2 ]
check 'agy: nothing runs without the toolkit' never_ran
mv "$TMP_DIR/shared-aside" "$TARGET/.toolkit"

events "$agy_init" "$agy_step" "$agy_result"
printf 'say "hi"\n\\n and\n/quit\n' >"$TMP_DIR/agy-prompt"
GEMINI_API_KEY=host-secret run events start --agent agy "$TMP_DIR/agy-prompt"
check 'agy start succeeds' [ "$code" -eq 0 ]
check 'agy start reports ok' has 'worker_status: ok' "$OUT"
check 'agy start reports the agent' has 'worker_agent: agy' "$OUT"
check 'agy start reports the conversation id' has "session_id: $thread" "$OUT"
check 'agy start prints only the final response' [ "$(sed '1,/^---$/d' "$OUT")" = 'AGY PLAN' ]
check 'agy start runs without a shared server' [ "$(tail -n 7 "$FAKE_STATE/args" | xargs)" = "$agy_command" ]
check 'the prompt reaches agy as one line' [ "$(wc -l <"$FAKE_STATE/prompt")" -eq 1 ]
check 'the prompt reaches agy as a user event' [ "$(jq -r .event "$FAKE_STATE/prompt")" = user ]
check 'the prompt reaches agy unchanged' cmp -s "$TMP_DIR/agy-prompt" <(jq -j .message.content "$FAKE_STATE/prompt")
check 'agy start has no writable bind mount' only_readonly_binds
check 'agy start sets the session temp directory' temp_settings
check 'agy mounts only its own login volume' [ "$(grep '^type=volume' "$FAKE_STATE/args")" = 'type=volume,src=claude-code-kit-worker-config-agy,dst=/opt/worker/.gemini/antigravity-cli' ]
check 'agy: host API keys are not passed on' lacks 'API_KEY' "$FAKE_STATE/args"
check 'agy: host API key values are not passed on' lacks 'host-secret' "$FAKE_STATE/args"

run events resume --agent agy "$thread" "$TMP_DIR/prompt"
check 'agy resume succeeds' [ "$code" -eq 0 ]
check 'agy receives notice' test "$(jq -r '.message.content' "$FAKE_STATE/prompt")" = "$notice
do it"
check 'agy resume continues the conversation' [ "$(tail -n 9 "$FAKE_STATE/args" | xargs)" = "$agy_command --resume $thread" ]
check 'agy resume without --approved has no writable bind mount' only_readonly_binds
run events resume --agent agy "$other" "$TMP_DIR/prompt"
check 'agy: an answer from another conversation is a failure' has 'worker_status: failed' "$OUT"
check 'agy: a failed resume keeps the requested id' has "session_id: $other" "$OUT"
approve
run events resume --approved --agent agy "$thread" "$TMP_DIR/prompt"
check 'an approved agy resume succeeds' [ "$code" -eq 0 ]
check 'approved agy receives notice' test "$(jq -r '.message.content' "$FAKE_STATE/prompt")" = "$notice
do it"
check 'an approved agy resume makes the repository writable' mounts "$TARGET"
check 'agy: its directory is read-only' mounts "$TARGET/.agents" readonly
run events start --agent agy --approved "$TMP_DIR/prompt"
check 'an approved agy start succeeds' [ "$code" -eq 0 ]
check 'an approved agy start makes the repository writable' mounts "$TARGET"
check 'an approved agy start keeps its directory read-only' mounts "$TARGET/.agents" readonly
check 'an approved agy start is a new conversation' lacks '--resume' "$FAKE_STATE/args"

# agy_case <description> <expected status> <exit code of agy> <event>...
agy_case() {
  local description=$1 expected=$2 exit_code=$3
  shift 3
  events "$@"
  FAKE_EXIT=$exit_code run events start --agent agy "$TMP_DIR/prompt"
  check "agy: $description" has "worker_status: $expected" "$OUT"
}
agy_case 'a success with a non-zero exit is a failure' failed 1 "$agy_init" "$agy_result"
agy_case 'a missing login is a failure' failed 1 "$agy_error"
check 'agy: a failure shows its error' has 'authentication failed' "$OUT"
check 'agy: a missing login has no conversation id' has 'session_id: unknown' "$OUT"
agy_case 'an error status with exit 0 is a failure' failed 0 "$agy_init" "${agy_result/SUCCESS/ERROR}"
agy_case 'a run that waits for input is a failure' failed 0 "$agy_init" "${agy_result/SUCCESS/WAITING}"
check 'agy: a status without an error is shown' has 'status WAITING' "$OUT"
agy_case 'a missing result is a failure' failed 0 "$agy_init" "$agy_step"
agy_case 'a second result is a failure' failed 0 "$agy_init" "$agy_result" "$agy_result"
agy_case 'an event after the result is a failure' failed 0 "$agy_init" "$agy_result" "$agy_step"
agy_case 'an empty response is a failure' failed 0 "$agy_init" "${agy_result/AGY PLAN/}"
agy_case 'a line that is not JSON is a failure' failed 0 "$agy_init" 'warning: text' "$agy_result"
agy_case 'a line that is not an object is a failure' failed 0 "$agy_init" '1' "$agy_result"
agy_case 'a second conversation is a failure' failed 0 "$agy_init" "${agy_init/$thread/$other}" "$agy_result"
agy_case 'a result of another conversation is a failure' failed 0 "$agy_init" "${agy_result/$thread/$other}"
agy_case 'a missing init event is a failure' failed 0 "$agy_result"
agy_case 'an invalid conversation id is a failure' failed 0 "${agy_init/$thread/--last}" "${agy_result/$thread/--last}"
check 'agy: an invalid conversation id is not reported' has 'session_id: unknown' "$OUT"

agy_case 'a timeout is reported' timeout 124 "$agy_init"
check 'agy: a timeout keeps the conversation id' has "session_id: $thread" "$OUT"
printf '%s\n{"event":"step_up' "$agy_init" >"$FAKE_EVENTS"
new_state
FAKE_MODE=events_hang bash "$SCRIPT" start --agent agy "$TMP_DIR/prompt" >"$OUT" 2>&1 &
pid=$!
for _ in $(seq 100); do [ ! -e "$FAKE_STATE/running" ] || break; sleep 0.1; done
kill -TERM "$pid"
code=0
wait "$pid" || code=$?
check 'agy: an interruption exits 130' [ "$code" -eq 130 ]
check 'agy: an interruption keeps the conversation id' has "session_id: $thread" "$OUT"
check 'agy: an interruption leaves no container' no_container

# --- Read-only review, by default with agy (issues #664, #712) ---
REVIEW="$TMP_DIR/kit-tmp/session/review"
mkdir -p "$REVIEW"
printf 'diff\n' >"$REVIEW/pr-diff.patch"
review_settings='{"agentMode":"","permissions":{"deny":["write_file(*)","command(*)","mcp(*)","execute_url(*)"]}}'
events "$agy_init" "$agy_step" "$agy_result"
# A review needs no shared toolkit, and an approval record must not make anything writable.
mv "$TARGET/.toolkit" "$TMP_DIR/shared-aside"
approve
GEMINI_API_KEY=host-secret run events review "$REVIEW" "$TMP_DIR/agy-prompt"
check 'review succeeds' [ "$code" -eq 0 ]
check 'review runs agy by default' has 'worker_agent: agy' "$OUT"
check 'review prints only the final response' [ "$(sed '1,/^---$/d' "$OUT")" = 'AGY PLAN' ]
check 'the prompt reaches the reviewer unchanged' cmp -s "$TMP_DIR/agy-prompt" <(jq -j .message.content "$FAKE_STATE/prompt")
printf '%s\n' agy --no-server --input-format stream-json --output-format stream-json \
  --model gemini-4-neon-medium --disable-slash-commands --settings "$review_settings" --add-dir "$REVIEW" >"$TMP_DIR/review-command"
check 'review pins the model, denies tools and keeps permission checks' \
  diff "$TMP_DIR/review-command" <(tail -n "$(wc -l <"$TMP_DIR/review-command")" "$FAKE_STATE/args")
check 'review has no writable bind mount' only_readonly_binds
printf '%s\n' "type=bind,src=$TARGET,dst=$TARGET,readonly" "type=bind,src=$REPO_DIR,dst=$REPO_DIR,readonly" \
  "type=bind,src=$REVIEW,dst=$REVIEW,readonly" \
  'type=volume,src=claude-code-kit-worker-config-agy,dst=/opt/worker/.gemini/antigravity-cli' | sort >"$TMP_DIR/review-mounts"
check 'review mounts exactly the repository, the toolkit, the review data and its login' \
  diff "$TMP_DIR/review-mounts" <(grep '^type=' "$FAKE_STATE/args" | sort)
check 'review: host API keys are not passed on' lacks 'API_KEY' "$FAKE_STATE/args"
check 'review: host API key values are not passed on' lacks 'host-secret' "$FAKE_STATE/args"
check 'review uses a temp directory outside the mounted path' grep -qxF 'TMPDIR=/tmp' "$FAKE_STATE/args"
check 'review has a shorter default limit' [ "$(grep -xA1 worker "$FAKE_STATE/args" | tail -n 1)" = 1800 ]
CLAUDE_CODE_KIT_WORKER_TIMEOUT=77 run events review "$REVIEW" "$TMP_DIR/prompt"
check 'the review limit can be changed' [ "$(grep -xA1 worker "$FAKE_STATE/args" | tail -n 1)" = 77 ]

# review_with <agent> <fake mode> <login volume and its mount point> <expected answer>: the expected
# command is on stdin, one argument per line; SESSION stands for the reported session id.
review_with() {
  local agent=$1 mode=$2 volume=$3 answer=$4 reported
  GEMINI_API_KEY=host-secret OPENAI_API_KEY=host-secret ANTHROPIC_API_KEY=host-secret \
    run "$mode" review --agent "$agent" "$REVIEW" "$TMP_DIR/prompt"
  reported=$(sed -n 's/^session_id: //p' "$OUT")
  sed "s/^SESSION\$/$reported/" >"$TMP_DIR/review-command"
  check "$agent review succeeds" [ "$code" -eq 0 ]
  check "$agent review reports the agent" has "worker_agent: $agent" "$OUT"
  check "$agent review prints the answer" [ "$(sed '1,/^---$/d' "$OUT")" = "$answer" ]
  check "$agent review gets the prompt" has 'do it' "$FAKE_STATE/prompt"
  check "$agent review runs exactly the restricted command" \
    diff "$TMP_DIR/review-command" <(tail -n "$(wc -l <"$TMP_DIR/review-command")" "$FAKE_STATE/args")
  printf '%s\n' "type=bind,src=$TARGET,dst=$TARGET,readonly" "type=bind,src=$REPO_DIR,dst=$REPO_DIR,readonly" \
    "type=bind,src=$REVIEW,dst=$REVIEW,readonly" "type=volume,$volume" | sort >"$TMP_DIR/review-mounts"
  check "$agent review mounts only read-only paths and its own login" \
    diff "$TMP_DIR/review-mounts" <(grep '^type=' "$FAKE_STATE/args" | sort)
  check "$agent review: host API keys are not passed on" lacks 'API_KEY' "$FAKE_STATE/args"
  check "$agent review leaves no container" no_container
}
review_with claude ok 'src=claude-code-kit-worker-config,dst=/opt/worker/.claude' PLAN < <(printf '%s\n' \
  claude -p --output-format json --restricted --tools Read,Grep,Glob --strict-mcp-config \
  --disable-slash-commands --permission-mode dontAsk --session-id SESSION --add-dir "$REVIEW")
events "$started" "$turn" "$answer" "$completed"
review_with codex events 'src=claude-code-kit-worker-config-codex,dst=/opt/worker/.codex' 'CODEX PLAN' < <(printf '%s\n' \
  codex exec --json --dangerously-bypass-approvals-and-sandbox --ephemeral --ignore-user-config --ignore-rules \
  --web-search disabled --disable apps --disable plugins --disable hooks --no-read-memories -)
events "$agy_init" "$agy_step" "$agy_result"
run events review --agent agy "$REVIEW" "$TMP_DIR/prompt"
check 'agy can be named explicitly' has 'worker_agent: agy' "$OUT"
mv "$TMP_DIR/shared-aside" "$TARGET/.toolkit"

# --- GitHub token for read-only investigation (issue #748) ---
# `--env GH_TOKEN` without a value makes Docker copy it from the environment of its client.
got_token() { grep -xFA1 -- --env "$FAKE_STATE/args" | grep -qxF GH_TOKEN && [ "$(cat "$FAKE_STATE/client-gh-token")" = "$1" ]; }
got_no_token() { [ -e "$FAKE_STATE/args" ] && lacks GH_TOKEN "$FAKE_STATE/args"; }
# Docker would log the output of the worker before the token is replaced in it.
docker_log_off() { grep -xFA1 -- --log-driver "$FAKE_STATE/args" | grep -qxF none; }
gh_not_called() { [ ! -e "$FAKE_STATE/gh-calls" ] || lacks 'auth token' "$FAKE_STATE/gh-calls"; }
approve
for agent in claude codex agy; do
  for arguments in start 'start --approved' "resume $thread" "resume --approved $thread"; do
    read -r subcommand options <<<"$arguments"
    # shellcheck disable=SC2086 # split into arguments on purpose
    CLAUDE_CODE_KIT_GH_READONLY_TOKEN=readonly-token FAKE_GH_TOKEN=host-token \
      run ok "$subcommand" --agent "$agent" $options "$TMP_DIR/prompt"
    check "$agent $arguments: the read-only token is preferred" got_token readonly-token
    check "$agent $arguments: the host login is not even read" gh_not_called
    check "$agent $arguments: no token value in the arguments" lacks -token "$FAKE_STATE/args"
    check "$agent $arguments: Docker logs nothing with the read-only token" docker_log_off
    # shellcheck disable=SC2086 # split into arguments on purpose
    FAKE_GH_TOKEN=host-token run ok "$subcommand" --agent "$agent" $options "$TMP_DIR/prompt"
    check "$agent $arguments: the host login is the fallback" got_token host-token
    check "$agent $arguments: no host token value in the arguments" lacks -token "$FAKE_STATE/args"
    check "$agent $arguments: Docker logs nothing with the host token" docker_log_off
  done
  CLAUDE_CODE_KIT_GH_READONLY_TOKEN=readonly-token GH_TOKEN=exported-token FAKE_GH_TOKEN=host-token \
    run ok review --agent "$agent" "$REVIEW" "$TMP_DIR/prompt"
  check "$agent review gets no token" got_no_token
  check "$agent review does not read the host login" gh_not_called
done
CLAUDE_CODE_KIT_GH_READONLY_TOKEN='' FAKE_GH_TOKEN=host-token run ok start "$TMP_DIR/prompt"
check 'an empty read-only token counts as unset' got_token host-token
run ok start "$TMP_DIR/prompt"
check 'start succeeds without a gh login' [ "$code" -eq 0 ]
check 'without a gh login the worker gets no token' got_no_token
check 'a missing gh login is not reported as an error' lacks 'no oauth token found' "$OUT"
FAKE_GH_TOKEN='' run ok start "$TMP_DIR/prompt"
check 'start succeeds with an empty host token' [ "$code" -eq 0 ]
check 'an empty host token is not passed on' got_no_token

# The token that install.sh saved once for the host (issue #751). Nothing but HOME and PATH is set, so the
# result cannot depend on which agent is the parent.
SAVED_HOME="$TMP_DIR/saved-home"
saved_token="$SAVED_HOME/.local/state/claude-code-kit/gh-readonly-token"
mkdir -p "$(dirname "$saved_token")"
# start_saved <agent> [<variable>=<value>...]
start_saved() {
  local agent=$1
  shift
  new_state
  code=0
  env -i HOME="$SAVED_HOME" PATH="$PATH" FAKE_STATE="$FAKE_STATE" "$@" \
    bash "$SCRIPT" start --agent "$agent" "$TMP_DIR/prompt" >"$OUT" 2>&1 || code=$?
}
for agent in claude codex agy; do
  printf 'saved-token' >"$saved_token"
  start_saved "$agent" FAKE_GH_TOKEN=host-token CLAUDE_CODE_KIT_GH_READONLY_TOKEN=readonly-token
  check "$agent: the saved token comes before the variable and the host login" got_token saved-token
  check "$agent: a token that works causes no warning" lacks warning: "$OUT"
  printf 'expired-token' >"$saved_token"
  start_saved "$agent" FAKE_GH_TOKEN=host-token
  check "$agent: an expired saved token is replaced by the host login" got_token host-token
  check "$agent: the warning gives the reason" has 'Bad credentials (HTTP 401)' "$OUT"
  check "$agent: the warning gives the update command" has 'gh-readonly-token.sh set' "$OUT"
  check "$agent: the warning does not show the token" lacks expired-token "$OUT"
done
rm "$saved_token"
start_saved claude FAKE_GH_TOKEN=host-token CLAUDE_CODE_KIT_GH_READONLY_TOKEN=expired-token
check 'an expired token from the variable is replaced in the same way' got_token host-token
: >"$saved_token"
start_saved claude FAKE_GH_TOKEN=host-token
check 'after a skipped question the host login is used' got_token host-token
check 'a skipped question causes no warning' lacks warning: "$OUT"

# Every command of the PATH except gh; ln keeps the first of two commands with the same name.
mkdir "$TMP_DIR/bin-without-gh"
IFS=: read -ra path_dirs <<<"$PATH"
for dir in "${path_dirs[@]}"; do ln -s "$dir"/* "$TMP_DIR/bin-without-gh/" 2>/dev/null || true; done
rm "$TMP_DIR/bin-without-gh/gh"
PATH="$TMP_DIR/bin-without-gh" run ok start "$TMP_DIR/prompt"
check 'start succeeds without gh on the host' [ "$code" -eq 0 ]
check 'without gh the worker gets no token' got_no_token
check 'a missing gh is not reported as an error' lacks 'gh:' "$OUT"

for mode in leak leak_crash; do
  CLAUDE_CODE_KIT_GH_READONLY_TOKEN=readonly-token run "$mode" start "$TMP_DIR/prompt"
  expected='[redacted]'
  [ "$mode" != leak ] || expected='PLAN [redacted]'
  check "$mode: only the token that the worker prints is replaced" grep -qxF -- "$expected" "$OUT"
  check "$mode: no part of the token is printed" lacks reado "$OUT"
done
worker_log="$CLAUDE_CODE_KIT_STATE_HOME/container-worker/runs.jsonl"
check 'the run log has the runs with a token' [ -s "$worker_log" ]
check 'the run log has no token' lacks -token "$worker_log"

FAKE_IMAGE=missing run events review "$REVIEW" "$TMP_DIR/prompt"
check 'review without an image succeeds' [ "$code" -eq 0 ]
check 'review without an image builds the agy image' built_target agy
FAKE_IMAGE=unbuildable run events review "$REVIEW" "$TMP_DIR/prompt"
check 'review with a failed build is an environment error' [ "$code" -eq 2 ]
check 'review with a failed build names the command to retry' has 'container-worker.sh build --agent agy' "$OUT"
FAKE_IMAGE=unbuildable run ok review --agent claude "$REVIEW" "$TMP_DIR/prompt"
check 'review builds the image of the chosen agent' built_target claude
check 'the retry command names the chosen agent' has 'container-worker.sh build --agent claude' "$OUT"
new_state
touch "$FAKE_STATE/down"
code=0
bash "$SCRIPT" review "$REVIEW" "$TMP_DIR/prompt" >"$OUT" 2>&1 || code=$?
check 'review without a Docker daemon is an environment error' [ "$code" -eq 2 ]
check 'review without a Docker daemon says so' has 'Docker is unavailable' "$OUT"
check 'review without a Docker daemon starts no container' never_ran
events "$agy_error"
FAKE_EXIT=1 run events review "$REVIEW" "$TMP_DIR/prompt"
check 'review without a login fails' [ "$code" -eq 1 ]
check 'review without a login shows the reason' has 'authentication failed' "$OUT"
run timeout review "$REVIEW" "$TMP_DIR/prompt"
check 'a review timeout is reported' has 'worker_status: timeout' "$OUT"
run ok review "$TMP_DIR/absent" "$TMP_DIR/prompt"
check 'a missing review directory is refused' [ "$code" -eq 2 ]
for broad in / "$TMP_DIR" "$TARGET"; do
  run ok review "$broad" "$TMP_DIR/prompt"
  check "a review directory that exposes a repository is refused: ${broad#"$TMP_DIR"}" [ "$code" -eq 2 ]
  check 'the refused review starts no container' never_ran
done
mkdir -p "$FAKE_HOME"
HOME="$FAKE_HOME" run ok review "$FAKE_HOME" "$TMP_DIR/prompt"
check 'the home directory as review directory is refused' [ "$code" -eq 2 ]
for option in '--agent other' --approved '--agent claude --approved'; do
  # shellcheck disable=SC2086 # split into arguments on purpose
  run ok review $option "$REVIEW" "$TMP_DIR/prompt"
  check "review refuses $option" [ "$code" -eq 2 ]
  check "review $option starts no container" never_ran
done
run ok review "$REVIEW"
check 'review needs a prompt file' [ "$code" -eq 2 ]
check 'review without a prompt file starts no container' never_ran

run ok build --agent agy
check 'agy: build uses its target' [ "$(grep -xA1 -- --target "$FAKE_STATE/args" | tail -n 1)" = agy ]
check 'agy: build passes the version of the host CLI' has 'AGENT_VERSION=8.9.10' "$FAKE_STATE/args"
run ok build --agent codex
check 'build uses the target of the agent' [ "$(grep -xA1 -- --target "$FAKE_STATE/args" | tail -n 1)" = codex ]
check 'build installs the version of the host CLI' has 'AGENT_VERSION=5.6.7' "$FAKE_STATE/args"
check 'the image name contains the agent' grep -qE '^claude-code-kit-worker-codex:[0-9a-f]+$' "$FAKE_STATE/args"
run ok build
check 'build defaults to Claude Code' [ "$(grep -xA1 -- --target "$FAKE_STATE/args" | tail -n 1)" = claude ]
check 'build installs the version of Claude Code' has 'AGENT_VERSION=2.3.4' "$FAKE_STATE/args"

# login insists on a terminal, which script(1) provides.
login_with() {
  new_state
  script -qec "bash '$SCRIPT' login $*" /dev/null >"$OUT" 2>&1 </dev/null
}
login_with --agent codex
check 'codex login uses the device flow' [ "$(tail -n 3 "$FAKE_STATE/args" | xargs)" = 'codex login --device-auth' ]
check 'codex login writes to its own volume' [ "$(grep '^type=' "$FAKE_STATE/args")" = 'type=volume,src=claude-code-kit-worker-config-codex,dst=/opt/worker/.codex' ]
login_with --agent agy
check 'agy login works without a browser' [ "$(tail -n 3 "$FAKE_STATE/args" | xargs)" = 'agy login --no-browser' ]
check 'agy login writes to its own volume' [ "$(grep '^type=' "$FAKE_STATE/args")" = 'type=volume,src=claude-code-kit-worker-config-agy,dst=/opt/worker/.gemini/antigravity-cli' ]
login_with
check 'login defaults to Claude Code' [ "$(tail -n 3 "$FAKE_STATE/args" | xargs)" = 'claude auth login' ]
FAKE_IMAGE=missing login_with --agent codex
check 'login without an image builds it' built_target codex
check 'login without an image continues with the login' [ "$(tail -n 3 "$FAKE_STATE/args" | xargs)" = 'codex login --device-auth' ]

for arguments in "start --agent other $TMP_DIR/prompt" 'build --agent' 'stop --agent codex' 'build --approved' 'login --approved' 'start --approved'; do
  # shellcheck disable=SC2086 # split into arguments on purpose
  run ok $arguments
  check "refused: ${arguments%% /*}" [ "$code" -eq 2 ]
done

git commit -q --allow-empty -m init

# --- Run log (issue #709) ---
RUN_LOG="$CLAUDE_CODE_KIT_STATE_HOME/container-worker/runs.jsonl"
check 'the runs above are in the default log' [ -s "$RUN_LOG" ]
check 'only the user can read the log' [ "$(stat -c '%a' "$(dirname "$RUN_LOG")" "$RUN_LOG" | xargs)" = '700 600' ]
export CLAUDE_CODE_KIT_WORKER_LOG="$TMP_DIR/custom/log.jsonl"
RUN_LOG=$CLAUDE_CODE_KIT_WORKER_LOG
# logged <description> <expected values>: the last run left exactly one line with these values.
logged() {
  local actual
  actual=$(jq -rs 'if length == 1 then .[0] | [.subcommand, .worker_agent, .approved, .status, .error_reason,
    .exit_code, .worker_exit_code, .container_state, .image_built] | map(tostring) | join(" ")
    else "\(length) lines" end' "$RUN_LOG" 2>&1) || true
  [ "$actual" = "$2" ] || printf 'expected: %s\nactual:   %s\n' "$2" "$actual"
  check "log: $1" [ "$actual" = "$2" ]
}
run_logged() { rm -f "$RUN_LOG"; run "$@"; }

run_logged ok start "$TMP_DIR/prompt"
logged 'a success' 'start claude false ok null 0 0 removed false'
check 'log: the keys are fixed' [ "$(jq -r 'keys_unsorted | join(" ")' "$RUN_LOG")" = \
  'schema ts duration_sec repo branch subcommand worker_agent approved status error_reason exit_code worker_exit_code container_state image_built parent_session worker_session_id turns input_tokens cache_read_tokens cache_write_tokens output_tokens peak_context_tokens compacted' ]
check 'log: UUID without usage' jq -e '.worker_session_id and .turns == null and .compacted == null' "$RUN_LOG"
check 'log: the context of the run' [ "$(jq -r '[.schema, .repo, .branch, .parent_session] | join(" ")' "$RUN_LOG")" = '1 target main worker-test' ]
check 'log: the time is recent and in UTC' \
  [ "$(jq '(now - (.ts | fromdateiso8601) | . >= 0 and . < 60) and .duration_sec < 60' "$RUN_LOG")" = true ]
approve
FAKE_METRICS='{"turns":2,"compacted":false,"output_tokens":"secret"}' run_logged ok resume --approved "$session_id" "$TMP_DIR/prompt"
# shellcheck disable=SC2016 # $id belongs to jq.
check 'log: metrics are filtered' jq -e --arg id "$session_id" '.worker_session_id == $id and .turns == 2 and .compacted == false and .output_tokens == null' "$RUN_LOG"
logged 'an approved resume' 'resume claude true ok null 0 0 removed false'
run_logged ok start --approved "$TMP_DIR/prompt"
logged 'an approved start' 'start claude true ok null 0 0 removed false'
check 'log: an approved start keeps the schema' [ "$(jq .schema "$RUN_LOG")" = 1 ]
run_logged is_error start "$TMP_DIR/prompt"
logged 'an error reported by the agent' 'start claude false failed agent_error 1 0 removed false'
run_logged crash start --agent codex "$TMP_DIR/prompt"
logged 'a crash' 'start codex false failed no_result 1 1 removed false'
run_logged conflict start "$TMP_DIR/prompt"
logged 'a container that Docker could not start' 'start claude false failed container_start 1 125 removed false'
run_logged timeout start "$TMP_DIR/prompt"
logged 'a timeout' 'start claude false timeout null 1 124 removed false'
run_logged stuck start "$TMP_DIR/prompt"
logged 'a container left behind' 'start claude false ok null 0 0 left_behind false'
run_logged down start "$TMP_DIR/prompt"
logged 'an unverified removal' 'start claude false ok null 0 0 unknown false'
events "$agy_init" "$agy_result"
run_logged events review "$REVIEW" "$TMP_DIR/prompt"
logged 'a review' 'review agy false ok null 0 0 removed false'
check 'log: agy review id' [ "$(jq -r .worker_session_id "$RUN_LOG")" = "$thread" ]
events "$started" "$turn" "$answer" '{"type":"turn.completed","usage":{"input_tokens":10,"cached_input_tokens":7,"cache_write_input_tokens":0,"output_tokens":8}}'
run_logged events review --agent codex "$REVIEW" "$TMP_DIR/prompt"
check 'log: ephemeral review totals only' jq -e '.input_tokens == 3 and .turns == null and .peak_context_tokens == null and .compacted == null' "$RUN_LOG"
FAKE_METRICS=timeout run_logged ok start "$TMP_DIR/prompt"
logged 'metrics timeout keeps success' 'start claude false ok null 0 0 removed false'
check 'metrics timeout keeps answer and cleanup' has PLAN "$OUT"
check 'metrics timeout leaves no container' no_container
run_logged ok review --agent claude "$REVIEW" "$TMP_DIR/prompt"
logged 'the agent of a review' 'review claude false ok null 0 0 removed false'
FAKE_IMAGE=missing run_logged ok start "$TMP_DIR/prompt"
logged 'an automatic build' 'start claude false ok null 0 0 removed true'

FAKE_IMAGE=unbuildable run_logged ok start "$TMP_DIR/prompt"
logged 'a failed build' 'start claude false environment_error image 2 null null false'
rm -f "$SNAPSHOT_FILE"
run_logged ok resume --approved "$session_id" "$TMP_DIR/prompt"
logged 'a refused approval' 'resume claude true environment_error approval 2 null null false'
run_logged ok start --approved "$TMP_DIR/prompt"
logged 'a refused approval of a start' 'start claude true environment_error approval 2 null null false'
approve
run_logged ok start --agent secret-text "$TMP_DIR/prompt"
logged 'an unknown agent' 'start null false environment_error other 2 null null false'
run_logged ok start
logged 'a missing argument' 'start claude false environment_error other 2 null null false'
rm -f "$RUN_LOG"
beside "$WRITER" start "$TMP_DIR/prompt"
logged 'a conflicting container' 'start claude false environment_error conflict 2 null null false'
rm -f "$RUN_LOG"
new_state
touch "$FAKE_STATE/down"
FAKE_IMAGE=missing bash "$SCRIPT" start "$TMP_DIR/prompt" >"$OUT" 2>&1 || true
logged 'a Docker daemon that does not answer' 'start claude false environment_error docker_unavailable 2 null null false'
mkdir "$TMP_DIR/no-docker"
ln -s /usr/bin/* "$TMP_DIR/no-docker/"
rm -f "$TMP_DIR/no-docker/docker"
rm -f "$RUN_LOG"
PATH="$TMP_DIR/no-docker" bash "$SCRIPT" start --agent codex "$TMP_DIR/prompt" >"$OUT" 2>&1 || true
logged 'a missing docker command' 'start codex false environment_error docker_unavailable 2 null null false'
check 'log: the repository is known even if the run ended early' [ "$(jq -r .repo "$RUN_LOG")" = target ]
mkdir "$TMP_DIR/no-repository"
rm -f "$RUN_LOG"
new_state
(cd "$TMP_DIR/no-repository" && GIT_CEILING_DIRECTORIES="$TMP_DIR/no-repository" GIT_DIR=/nonexistent \
  bash "$SCRIPT" start "$TMP_DIR/prompt" >"$OUT" 2>&1) || true
logged 'a run outside a repository' 'start claude false environment_error other 2 null null false'
check 'log: an unknown repository is null' [ "$(jq -c '[.repo, .branch]' "$RUN_LOG")" = '[null,null]' ]

# interrupted <expected values>: ends a run that has reached the point named by FAKE_MODE or FAKE_IMAGE.
interrupted() {
  rm -f "$RUN_LOG"
  new_state
  bash "$SCRIPT" start "$TMP_DIR/prompt" >"$OUT" 2>&1 &
  pid=$!
  for _ in $(seq 100); do [ ! -e "$FAKE_STATE/running" ] || break; sleep 0.1; done
  kill -TERM "$pid"
  wait "$pid" 2>/dev/null || true
  logged "$1" "$2"
}
FAKE_MODE=hang interrupted 'an interrupted worker' 'start claude false interrupted null 130 143 removed false'
FAKE_IMAGE=slow interrupted 'an interrupted build' 'start claude false interrupted null null null null false'

# Prompts, answers and error texts can hold secrets; the prompt path can too.
rm -f "$RUN_LOG"
printf 'prompt-secret\n' >"$TMP_DIR/path-secret"
events "$started" "$turn" "${answer/CODEX PLAN/answer-secret}" "$completed"
run events start --agent codex "$TMP_DIR/path-secret"
events "$started" "$turn" "${turn_failed/usage limit reached/error-secret}"
run events start --agent codex "$TMP_DIR/path-secret"
check 'the error text is still shown' has error-secret "$OUT"
run ok start --agent agent-secret "$TMP_DIR/path-secret"
check 'log: all three runs are there' [ "$(wc -l <"$RUN_LOG")" -eq 3 ]
check 'log: no prompt, path, answer, error text or argument' lacks secret "$RUN_LOG"

rm -f "$RUN_LOG"
run ok build
run ok stop
run ok unknown
check 'log: build, stop and unknown subcommands are not runs' [ ! -e "$RUN_LOG" ]

# Runs of different agents end at the same time.
pids=()
for _ in $(seq 8); do
  new_state
  FAKE_MODE=ok bash "$SCRIPT" start "$TMP_DIR/prompt" >/dev/null 2>&1 &
  pids+=("$!")
done
wait "${pids[@]}"
check 'log: parallel runs leave one valid line each' [ "$(jq -s 'map(select(.status == "ok")) | length' "$RUN_LOG")" -eq 8 ]

# A log that cannot be written must not change the result.
new_state
code=0
CLAUDE_CODE_KIT_WORKER_LOG="$TMP_DIR/not-a-directory/log" FAKE_MODE=ok bash "$SCRIPT" start "$TMP_DIR/prompt" \
  >"$OUT" 2>"$TMP_DIR/err" || code=$?
check 'an unwritable log keeps the exit code of a success' [ "$code" -eq 0 ]
check 'an unwritable log keeps the output' [ "$(sed 's/^session_id: .*/session_id: X/' "$OUT" | xargs)" = \
  'worker_status: ok worker_agent: claude session_id: X container: removed --- PLAN' ]
check 'an unwritable log is reported on stderr' has 'could not be added to the run log' "$TMP_DIR/err"
CLAUDE_CODE_KIT_WORKER_LOG="$TMP_DIR/not-a-directory/log" run crash start "$TMP_DIR/prompt"
check 'an unwritable log keeps the exit code of a failure' [ "$code" -eq 1 ]
CLAUDE_CODE_KIT_WORKER_LOG="$TMP_DIR/not-a-directory/log" run ok start "$TMP_DIR/absent"
check 'an unwritable log keeps the exit code of an environment error' [ "$code" -eq 2 ]

# The analysis script must understand what this script writes.
rm -f "$RUN_LOG"
run ok start "$TMP_DIR/prompt"
run crash start "$TMP_DIR/prompt"
run ok start "$TMP_DIR/absent"
python3 "$REPO_DIR/scripts/analyze_worker_friction.py" --claude-dir "$TMP_DIR/none" --codex-dir "$TMP_DIR/none" \
  --agy-dir "$TMP_DIR/none" >"$OUT"
check 'the analysis reads the log of the script' [ "$(jq -c '[.worker_log.status, .worker_log.invalid_records,
  .worker_runs.by_repo.target.status.ok, .worker_runs.by_worker_agent.claude.failures]' "$OUT")" = '["ok",0,1,2]' ]

# --- Linked git worktrees, work-dir.txt, and self-hosting guard (issue #667) ---
LINKED="$TMP_DIR/linked"
git worktree add -q "$LINKED"
ln -s "$TARGET/.claude" "$LINKED/.claude"
ln -s "$TARGET/.toolkit" "$LINKED/.toolkit"

cd "$LINKED"
LINKED_SCOPE=$(bash "$REPO_DIR/components/hooks/lib/session-paths.sh" approved-scope)
LINKED_SNAPSHOT=$(bash "$REPO_DIR/components/hooks/lib/session-paths.sh" delivery-snapshot)
mkdir -p "$(dirname "$LINKED_SCOPE")" "$(dirname "$LINKED_SNAPSHOT")"
printf 'tool:git_write\n' >"$LINKED_SCOPE"
printf 'scope_sha256=%s\n' "$(sha256sum <"$LINKED_SCOPE" | cut -d' ' -f1)" >"$LINKED_SNAPSHOT"

run_logged ok start "$TMP_DIR/prompt"
check 'log: a linked worktree counts as its main repository' [ "$(jq -r '"\(.repo) \(.branch)"' "$RUN_LOG")" = 'target linked' ]
check 'linked worktree start succeeds' [ "$code" -eq 0 ]
check 'linked worktree start uses the worktree as workdir' [ "$(grep -xA1 -- --workdir "$FAKE_STATE/args" | tail -n 1)" = "$LINKED" ]
check 'linked worktree start mounts worktree read-only' mounts "$LINKED" readonly
check 'linked worktree start mounts common git dir read-only' mounts "$TARGET/.git" readonly
check 'linked worktree start mounts main repository read-only' mounts "$TARGET" readonly
check 'linked worktree start mounts toolkit read-only' mounts "$REPO_DIR" readonly
check 'linked worktree start has no writable bind mount' only_readonly_binds
check 'linked worktree start creates no placeholder directory' [ ! -e "$LINKED/.codex" ]
linked_sid=$(sed -n 's/^session_id: //p' "$OUT")

events "$agy_init" "$agy_result"
run events review "$REVIEW" "$TMP_DIR/prompt"
check 'linked worktree review succeeds' [ "$code" -eq 0 ]
check 'linked worktree review has no writable bind mount' only_readonly_binds
check 'linked worktree review mounts the common git dir read-only' mounts "$TARGET/.git" readonly

run ok resume "$linked_sid" "$TMP_DIR/prompt"
check 'linked worktree resume without --approved succeeds' [ "$code" -eq 0 ]
check 'linked worktree resume without --approved has no writable bind mount' only_readonly_binds

run ok resume --approved "$linked_sid" "$TMP_DIR/prompt"
check 'linked worktree approved resume succeeds' [ "$code" -eq 0 ]
check 'linked worktree approved resume makes worktree writable' mounts "$LINKED"
mkdir -p "$LINKED/docs/L0_concept"
run ok resume --approved "$linked_sid" "$TMP_DIR/prompt"
check 'linked L0 stays read-only' mounts "$LINKED/docs/L0_concept" readonly
rmdir "$LINKED/docs/L0_concept"
run ok resume --approved "$linked_sid" "$TMP_DIR/prompt"
check 'linked worktree approved resume makes common git dir writable' mounts "$TARGET/.git"
for path in "$TARGET" "$TARGET/.git/config" "$TARGET/.git/hooks" \
  "$LINKED"/{.git,.claude,.codex,.agents,.agent,_agents,_agent,.gemini} "$REPO_DIR" "$SHARED"; do
  check "linked worktree read-only mount: ${path#"$TMP_DIR"/}" mounts "$path" readonly
done
# 2 writable (worktree, common git dir) + 13 read-only above + 1 login volume.
check 'linked worktree protects .toolkit' mounts "$LINKED/.toolkit" readonly
check 'linked worktree approved resume mounts nothing else' [ "$(grep -c '^type=' "$FAKE_STATE/args")" -eq 17 ]
for path in .codex .agents .agent _agents _agent .gemini; do
  check "linked worktree placeholder removed: $path" [ ! -e "$LINKED/$path" ]
done
check 'linked worktree .claude symlink is kept' [ -L "$LINKED/.claude" ]
run ok start --approved "$TMP_DIR/prompt"
check 'linked worktree approved start makes worktree writable' mounts "$LINKED"
check 'linked worktree approved start keeps the main repository read-only' mounts "$TARGET" readonly

mv "$TARGET/.git/hooks" "$TMP_DIR/hooks-aside"
run ok resume --approved "$linked_sid" "$TMP_DIR/prompt"
check 'linked worktree protects absent common git hooks' mounts "$TARGET/.git/hooks" readonly
check 'linked worktree removes placeholder common git hooks' [ ! -e "$TARGET/.git/hooks" ]
mv "$TMP_DIR/hooks-aside" "$TARGET/.git/hooks"

# work-dir.txt resolution from main repository into linked worktree.
cd "$TARGET"
approve
TARGET_TMP_DIR=$(bash "$REPO_DIR/components/hooks/lib/session-paths.sh" session-tmp-dir)
mkdir -p "$TARGET_TMP_DIR"
printf '%s\n' "$LINKED" >"$TARGET_TMP_DIR/work-dir.txt"
printf '.claude\n' >"$TARGET_TMP_DIR/worktree-untracked-symlinks.txt"
has_worker_snapshot() {
  grep -qxF 'CLAUDE_CODE_KIT_WORKER_MANIFEST=/run/claude-code-kit-links' "$FAKE_STATE/args" &&
    grep -q ',dst=/run/claude-code-kit-links,readonly$' "$FAKE_STATE/args"
}

run ok start "$TMP_DIR/prompt"
check 'work-dir.txt start succeeds' [ "$code" -eq 0 ]
check 'work-dir.txt start targets the linked worktree' [ "$(grep -xA1 -- --workdir "$FAKE_STATE/args" | tail -n 1)" = "$LINKED" ]
check 'work-dir.txt start mounts worktree read-only' mounts "$LINKED" readonly

run ok resume --approved "$linked_sid" "$TMP_DIR/prompt"
check 'work-dir.txt approved resume uses caller approval record' [ "$code" -eq 0 ]
check 'task worker gets read-only link snapshot' has_worker_snapshot
run ok start --approved "$TMP_DIR/prompt"
check 'fix worker gets read-only link snapshot' has_worker_snapshot
check 'parent session directory stays private' test "$(grep -cF "$TARGET_TMP_DIR" "$FAKE_STATE/args")" -eq 0
check 'work-dir.txt approved resume mounts worktree writable' mounts "$LINKED"

run conflict start "$TMP_DIR/prompt"
check 'work-dir.txt conflict leaves container' [ -n "$(ls "$FAKE_STATE/containers")" ]
bash "$SCRIPT" stop >"$OUT" 2>&1
check 'work-dir.txt stop removes the worktree container' no_container

# From inside that worktree the same approval counts, while the container stays keyed by the worktree
# (issue #759). Without its own record from above, the worktree has only the main checkout's.
repo_key() { bash -c '. "$1"; repo_key_resolve "$2"' _ "$REPO_DIR/components/hooks/lib/session-id.sh" "$1"; }
container_of() { grep -xA1 -- --name "$FAKE_STATE/args" | tail -n 1; }
rm -f "$LINKED_SNAPSHOT"
cd "$LINKED"
run ok start "$TMP_DIR/prompt"
check 'start from inside the recorded worktree succeeds' [ "$code" -eq 0 ]
run ok resume --approved "$linked_sid" "$TMP_DIR/prompt"
check 'approved resume from inside the recorded worktree uses the approval of the main checkout' [ "$code" -eq 0 ]
check 'approved resume from inside the recorded worktree mounts it writable' mounts "$LINKED"
check 'the container TMPDIR stays keyed by the worktree' \
  grep -qxF "TMPDIR=/tmp/claude-code-kit/container-worker/$(repo_key "$LINKED")" "$FAKE_STATE/args"
first_container=$(container_of)
check 'the container name stays keyed by the worktree' [ "$first_container" = "claude-code-kit-worker-$(repo_key "$LINKED")" ]

# A second session works in a second worktree of the same repository.
LINKED_2="$TMP_DIR/linked-2"
git -C "$TARGET" worktree add -q "$LINKED_2"
ln -s "$TARGET/.claude" "$LINKED_2/.claude"
ln -s "$TARGET/.toolkit" "$LINKED_2/.toolkit"
cd "$LINKED_2"
run ok resume --approved "$linked_sid" "$TMP_DIR/prompt"
check 'an approval does not reach a worktree that work-dir.txt does not name' [ "$code" -eq 2 ]
check 'the refused resume starts no container' never_ran
export CLAUDE_CODE_KIT_SESSION_ID=worker-test-2
cd "$TARGET"
SECOND_TMP_DIR=$(bash "$REPO_DIR/components/hooks/lib/session-paths.sh" session-tmp-dir)
SECOND_SNAPSHOT=$(bash "$REPO_DIR/components/hooks/lib/session-paths.sh" delivery-snapshot)
mkdir -p "$SECOND_TMP_DIR" "$(dirname "$SECOND_SNAPSHOT")"
cp "$SCOPE_FILE" "$SECOND_TMP_DIR/approved-scope.txt"
cp "$SNAPSHOT_FILE" "$SECOND_SNAPSHOT"
printf '%s\n' "$LINKED_2" >"$SECOND_TMP_DIR/work-dir.txt"
cd "$LINKED_2"
run ok resume --approved "$linked_sid" "$TMP_DIR/prompt"
check 'a second session uses its own worktree' mounts "$LINKED_2"
check 'concurrent sessions get distinct container names' [ "$(container_of)" != "$first_container" ]
export CLAUDE_CODE_KIT_SESSION_ID=worker-test
cd "$TARGET"

: >"$TARGET_TMP_DIR/work-dir.txt"
run ok start "$TMP_DIR/prompt"
check 'empty work-dir.txt is refused' [ "$code" -eq 2 ]
check 'empty work-dir.txt starts no container' never_ran

printf '%s\n%s\n' "$LINKED" "$TARGET" >"$TARGET_TMP_DIR/work-dir.txt"
run ok start "$TMP_DIR/prompt"
check 'multi-line work-dir.txt is refused' [ "$code" -eq 2 ]
check 'multi-line work-dir.txt starts no container' never_ran

printf '%s\n' "$TMP_DIR/no-such-dir" >"$TARGET_TMP_DIR/work-dir.txt"
run ok start "$TMP_DIR/prompt"
check 'missing directory in work-dir.txt is refused' [ "$code" -eq 2 ]
check 'missing directory in work-dir.txt starts no container' never_ran

rm -f "$TARGET_TMP_DIR/work-dir.txt"
ln -s "$LINKED" "$TARGET_TMP_DIR/work-dir.txt"
run ok start "$TMP_DIR/prompt"
check 'symlink work-dir.txt is refused' [ "$code" -eq 2 ]
check 'symlink work-dir.txt starts no container' never_ran
rm -f "$TARGET_TMP_DIR/work-dir.txt"

# Self-hosting isolation guard ($REPO_ROOT == $TOOLKIT_ROOT) and deduplicated main==toolkit mount.
SELFHOST="$TMP_DIR/selfhost-toolkit"
git init -q -b main "$SELFHOST"
mkdir -p "$SELFHOST/.claude" "$SELFHOST/components/scripts" "$SELFHOST/components/hooks/lib" "$SELFHOST/components/container" "$SELFHOST/.toolkit/commands"
cp "$REPO_DIR/components/scripts/container-worker.sh" "$SELFHOST/components/scripts/"
cp "$REPO_DIR/components/scripts/check-delivery-snapshot.sh" "$SELFHOST/components/scripts/"
cp "$REPO_DIR/components/hooks/lib/session-id.sh" "$SELFHOST/components/hooks/lib/"
cp "$REPO_DIR/components/hooks/lib/session-paths.sh" "$SELFHOST/components/hooks/lib/"
cp "$REPO_DIR/components/container/Dockerfile" "$SELFHOST/components/container/"
touch "$SELFHOST/.toolkit/commands/task.md"
git -C "$SELFHOST" commit -q --allow-empty -m init
SELFHOST_SCRIPT="$SELFHOST/components/scripts/container-worker.sh"
run_selfhost() {
  local mode=$1
  shift
  new_state
  code=0
  FAKE_MODE=$mode bash "$SELFHOST_SCRIPT" "$@" >"$OUT" 2>&1 || code=$?
}

cd "$SELFHOST"
SELFHOST_SCOPE=$(bash "$SELFHOST/components/hooks/lib/session-paths.sh" approved-scope)
SELFHOST_SNAPSHOT=$(bash "$SELFHOST/components/hooks/lib/session-paths.sh" delivery-snapshot)
SELFHOST_TMP_DIR=$(bash "$SELFHOST/components/hooks/lib/session-paths.sh" session-tmp-dir)
mkdir -p "$(dirname "$SELFHOST_SCOPE")" "$(dirname "$SELFHOST_SNAPSHOT")" "$SELFHOST_TMP_DIR"
printf 'tool:git_write\n' >"$SELFHOST_SCOPE"
printf 'scope_sha256=%s\n' "$(sha256sum <"$SELFHOST_SCOPE" | cut -d' ' -f1)" >"$SELFHOST_SNAPSHOT"

run_selfhost ok start "$TMP_DIR/prompt"
check 'self-hosting start in TOOLKIT_ROOT is refused' [ "$code" -eq 2 ]
check 'self-hosting start starts no container' never_ran
run_selfhost ok resume "$session_id" "$TMP_DIR/prompt"
check 'self-hosting resume in TOOLKIT_ROOT is refused' [ "$code" -eq 2 ]
check 'self-hosting resume starts no container' never_ran
run_selfhost ok resume --approved "$session_id" "$TMP_DIR/prompt"
check 'self-hosting approved resume in TOOLKIT_ROOT is refused' [ "$code" -eq 2 ]
check 'self-hosting approved resume starts no container' never_ran
run_selfhost ok start --approved "$TMP_DIR/prompt"
check 'self-hosting approved start in TOOLKIT_ROOT is refused' [ "$code" -eq 2 ]
check 'self-hosting approved start starts no container' never_ran

events "$agy_init" "$agy_result"
run_selfhost events review "$REVIEW" "$TMP_DIR/prompt"
check 'a review in TOOLKIT_ROOT is allowed' [ "$code" -eq 0 ]
check 'a review in TOOLKIT_ROOT has no writable bind mount' only_readonly_binds

SELFHOST_LINK="$TMP_DIR/selfhost-link"
ln -s "$SELFHOST" "$SELFHOST_LINK"
cd "$SELFHOST_LINK"
run_selfhost ok start "$TMP_DIR/prompt"
check 'self-hosting via symlink to TOOLKIT_ROOT is refused' [ "$code" -eq 2 ]
check 'self-hosting via symlink starts no container' never_ran

cd "$TARGET"
printf '%s\n' "$SELFHOST" >"$TARGET_TMP_DIR/work-dir.txt"
run_selfhost ok start "$TMP_DIR/prompt"
check 'self-hosting via work-dir.txt pointing to TOOLKIT_ROOT is refused' [ "$code" -eq 2 ]
check 'self-hosting via work-dir.txt starts no container' never_ran
rm -f "$TARGET_TMP_DIR/work-dir.txt"

SELFHOST_WT="$TMP_DIR/selfhost-wt"
git -C "$SELFHOST" worktree add -q "$SELFHOST_WT"
ln -s "$SELFHOST/.claude" "$SELFHOST_WT/.claude"
ln -s "$SELFHOST/.toolkit" "$SELFHOST_WT/.toolkit"
cd "$SELFHOST"
printf '%s\n' "$SELFHOST_WT" >"$SELFHOST_TMP_DIR/work-dir.txt"
run_selfhost ok start "$TMP_DIR/prompt"
check 'self-hosting linked worktree via work-dir.txt start succeeds' [ "$code" -eq 0 ]
check 'self-hosting deduplicates main==toolkit mount on start' \
  [ "$(grep -cxF "type=bind,src=$SELFHOST,dst=$SELFHOST,readonly" "$FAKE_STATE/args")" -eq 1 ]
run_selfhost ok resume --approved "$session_id" "$TMP_DIR/prompt"
check 'self-hosting linked worktree approved resume succeeds' [ "$code" -eq 0 ]
check 'self-hosting deduplicates main==toolkit mount on approved resume' \
  [ "$(grep -cxF "type=bind,src=$SELFHOST,dst=$SELFHOST,readonly" "$FAKE_STATE/args")" -eq 1 ]
check 'self-hosting linked worktree mounts worktree writable' mounts "$SELFHOST_WT"
check 'self-hosting linked worktree mounts common git dir writable' mounts "$SELFHOST/.git"
check 'self-hosting linked worktree protects common git config' mounts "$SELFHOST/.git/config" readonly
check 'self-hosting linked worktree protects common git hooks' mounts "$SELFHOST/.git/hooks" readonly
rm -f "$SELFHOST_TMP_DIR/work-dir.txt"

# Non-worktree .git file (submodule / separate git dir) is still refused.
SUBMOD_GIT="$TMP_DIR/submod.git"
SUBMOD_WT="$TMP_DIR/submod-wt"
mkdir -p "$SUBMOD_WT/.toolkit/commands"
touch "$SUBMOD_WT/.toolkit/commands/task.md"
git init -q --separate-git-dir="$SUBMOD_GIT" "$SUBMOD_WT"
cd "$SUBMOD_WT"
run ok start "$TMP_DIR/prompt"
check 'a separate git dir / submodule is still refused' [ "$code" -eq 2 ]
check 'a separate git dir starts no container' never_ran

if [ "$failures" -gt 0 ]; then
  printf '\n%s container worker test(s) failed.\n' "$failures"
  exit 1
fi
printf '\nAll container worker tests passed.\n'
