#!/usr/bin/env bash
# Functional test of container-worker.sh with a fake docker command (issue #601).
set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)
SCRIPT="$REPO_DIR/components/scripts/container-worker.sh"
TMP_DIR=$(mktemp -d)
TMP_DIR=$(cd "$TMP_DIR" && pwd -P)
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
no_container() { [ ! -e "$FAKE_STATE/container" ]; }

# The fake keeps the container after `run`, so the tests prove that the script removes it.
mkdir -p "$TMP_DIR/bin"
cat >"$TMP_DIR/bin/docker" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
# After `down` the daemon no longer answers.
if [ -e "$FAKE_STATE/down" ]; then echo 'cannot connect to the Docker daemon' >&2; exit 1; fi
case "$1 ${2:-}" in
  'image inspect') [ "${FAKE_MODE:-ok}" != noimage ] ;;
  'container inspect') [ -e "$FAKE_STATE/container" ] ;;
  'ps '*) [ ! -e "$FAKE_STATE/container" ] || echo cid ;;
  'rm -f') [ "${FAKE_MODE:-ok}" = stuck ] || rm -f "${FAKE_STATE:?}/container" ;;
  'run '*)
    printf '%s\n' "$@" >"$FAKE_STATE/args"
    while [ "$1" != --cidfile ]; do shift; done
    if [ "${FAKE_MODE:-ok}" = conflict ]; then
      touch "$FAKE_STATE/container"
      echo 'name is already in use' >&2
      exit 125
    fi
    printf 'cid' >"$2"
    touch "$FAKE_STATE/container"
    cat >"$FAKE_STATE/prompt"
    case "${FAKE_MODE:-ok}" in
      ok|stuck) printf '{"is_error":false,"result":"PLAN"}\n' ;;
      is_error) printf '{"is_error":true,"subtype":"success","result":"Not logged in"}\n' ;;
      crash) echo 'boom' >&2; exit 1 ;;
      timeout) exit 124 ;;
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
chmod +x "$TMP_DIR/bin/docker"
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
mkdir -p "$TARGET/.claude/commands" "$TARGET/.git/hooks"
touch "$TARGET/.claude/commands/task.md"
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
new_state() { FAKE_STATE=$(mktemp -d "$TMP_DIR/state.XXXXXX"); export FAKE_STATE; }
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

# An earlier approval in the session must not open the default modes.
approve
run ok start "$TMP_DIR/prompt"
check 'start stays read-only even with an approval record' only_readonly_binds
run ok resume "$session_id" "$TMP_DIR/prompt"
check 'resume without --approved mounts the repository read-only' mounts "$TARGET" readonly
check 'resume without --approved has no writable bind mount' only_readonly_binds

run ok resume --approved "$session_id" "$TMP_DIR/prompt"
check 'an approved resume succeeds' [ "$code" -eq 0 ]
check 'an approved resume continues the same session' grep -qxF -- "$session_id" "$FAKE_STATE/args"
check 'an approved resume makes the repository writable' mounts "$TARGET"
for path in "$TARGET/.git/config" "$TARGET/.git/hooks" "$TARGET/.claude" "$TARGET/.codex" "$REPO_DIR" "$SHARED"; do
  check "read-only mount: ${path##*/}" grep -qxF "type=bind,src=$path,dst=$path,readonly" "$FAKE_STATE/args"
done
# Seven bind mounts above plus the login volume.
check 'nothing else is mounted' [ "$(grep -c '^type=' "$FAKE_STATE/args")" -eq 8 ]
check 'a protected directory that was absent is removed again' [ ! -e "$TARGET/.codex" ]
check 'a protected directory that existed is kept' [ -d "$TARGET/.git/hooks" ]
mv "$TARGET/.git/hooks" "$TMP_DIR/hooks-aside"
run ok resume --approved "$session_id" "$TMP_DIR/prompt"
check 'absent Git hooks are protected too' grep -qxF "type=bind,src=$TARGET/.git/hooks,dst=$TARGET/.git/hooks,readonly" "$FAKE_STATE/args"
mv "$TMP_DIR/hooks-aside" "$TARGET/.git/hooks"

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
check 'a name conflict never removes the other container' [ -e "$FAKE_STATE/container" ]
# The conflicting container is still there, so keep the same state for the leftover cases.
code=0
bash "$SCRIPT" start "$TMP_DIR/prompt" >"$OUT" 2>&1 || code=$?
check 'start refuses while a container exists' [ "$code" -eq 2 ]
bash "$SCRIPT" stop >"$OUT" 2>&1
check 'stop removes the leftover container' no_container

run noimage start "$TMP_DIR/prompt"
check 'a missing image is an environment error' [ "$code" -eq 2 ]
check 'a missing image names the build command' has 'container-worker.sh build' "$OUT"
run ok start "$TMP_DIR/absent"
check 'a missing prompt file is refused' [ "$code" -eq 2 ]
run ok unknown
check 'an unknown subcommand is refused' [ "$code" -eq 2 ]

git commit -q --allow-empty -m init
git worktree add -q "$TMP_DIR/linked"
cd "$TMP_DIR/linked"
run ok start "$TMP_DIR/prompt"
check 'a linked worktree is refused' [ "$code" -eq 2 ]

if [ "$failures" -gt 0 ]; then
  printf '\n%s container worker test(s) failed.\n' "$failures"
  exit 1
fi
printf '\nAll container worker tests passed.\n'
