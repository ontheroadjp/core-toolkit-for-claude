#!/usr/bin/env bash
# Integration test of container-worker.sh with real Docker and a fake Claude CLI (issue #621).
# It checks what the mock test cannot: actual mount permissions and actual container removal.
# Needs Linux, a non-root user and a running Docker; no Claude login or paid API call.
set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)
readonly PRODUCTION_VOLUME=claude-code-kit-worker-config

die() {
  printf 'test-container-worker-docker.sh: %s\n' "$*" >&2
  exit 2
}
# Missing prerequisites fail instead of skipping, so CI cannot pass without running the test.
command -v docker >/dev/null 2>&1 || die 'docker not found'
command -v jq >/dev/null 2>&1 || die 'jq not found'
docker info >/dev/null 2>&1 || die 'cannot reach the Docker daemon'
[ "$(id -u)" -ne 0 ] || die 'run as a non-root user; the worker image does not support root'

TMP_DIR=$(mktemp -d)
TMP_DIR=$(cd "$TMP_DIR" && pwd -P)
RUN_ID=${TMP_DIR##*[!A-Za-z0-9]}
TOOLKIT="$TMP_DIR/toolkit"
TARGET="$TMP_DIR/target"
SHARED="$TMP_DIR/shared"
VOLUME="claude-code-kit-test-config-$RUN_ID"
IMAGE=""
CONTAINER=""

# Only resources named by this run are removed.
cleanup() {
  [ -z "$CONTAINER" ] || docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
  docker volume rm -f "$VOLUME" >/dev/null 2>&1 || true
  [ -z "$IMAGE" ] || docker image rm -f "$IMAGE" "$IMAGE-base" >/dev/null 2>&1 || true
  rm -rf "${TMP_DIR:?}"
}
trap cleanup EXIT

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
OUT="$TMP_DIR/out"
has() { grep -qF -- "$1" "$OUT"; }
line() { grep -qxF -- "$1" "$OUT"; }
# A failed query is not proof that the container is gone.
no_container() {
  local ids
  ids=$(docker ps -aq --filter "name=^/${CONTAINER}\$") && [ -z "$ids" ]
}

# The test runs a copy of the toolkit with its own login volume and image tag, so a local run never
# touches the real worker's login or image.
mkdir -p "$TOOLKIT" "$TMP_DIR/tmp"
cp -R "$REPO_DIR/components" "$TOOLKIT/components"
WORKER="$TOOLKIT/components/scripts/container-worker.sh"
sed -i "s/^readonly CONFIG_VOLUME=.*/readonly CONFIG_VOLUME=$VOLUME/" "$WORKER"
changed=$(diff "$REPO_DIR/components/scripts/container-worker.sh" "$WORKER" | grep -c '^>' || true)
if [ "$changed" -ne 1 ] || grep -qF -- "$PRODUCTION_VOLUME" "$WORKER"; then
  die 'cannot isolate the login volume; container-worker.sh has changed'
fi
printf '\n# integration test run %s\n' "$RUN_ID" >>"$TOOLKIT/components/container/Dockerfile"
# shellcheck source=components/hooks/lib/session-id.sh
. "$TOOLKIT/components/hooks/lib/session-id.sh"
IMAGE="claude-code-kit-worker:$(session_id_hash_key "$(cat "$TOOLKIT/components/container/Dockerfile")")"

export TMPDIR="$TMP_DIR/tmp"
export CLAUDE_CONFIG_DIR="$TMP_DIR/host-claude"
export GIT_CONFIG_GLOBAL="$TMP_DIR/gitconfig"
git config --global user.name tester
git config --global user.email test-fixture.invalid
git config --global core.hooksPath "$SHARED/hooks"

git init -q "$SHARED"
mkdir -p "$SHARED/hooks"
printf 'shared\n' >"$SHARED/hooks/existing"
git init -q -b main "$TARGET"
mkdir -p "$TARGET/.claude/commands" "$TARGET/.git/hooks"
printf 'task\n' >"$TARGET/.claude/commands/task.md"
printf 'hook\n' >"$TARGET/.git/hooks/existing"
printf 'original\n' >"$TARGET/file"
cd "$TARGET"
git add file
git commit -q -m init
CONTAINER="claude-code-kit-worker-$(repo_key_resolve "$TARGET")"

printf '==> build the worker image\n'
bash "$WORKER" build
docker run --rm --network none "$IMAGE" claude --version >"$OUT" 2>&1 || true
cat "$OUT"
check 'the built image contains a working Claude Code' grep -qE '^[0-9]+\.[0-9]+\.[0-9]+' "$OUT"

docker tag "$IMAGE" "$IMAGE-base"
docker build -t "$IMAGE" -f - "$REPO_DIR/tests/fixtures/container-worker" <<DOCKERFILE
FROM $IMAGE-base
COPY --chmod=755 fake-claude.sh /opt/fake/claude
ENV PATH=/opt/fake:\$PATH
DOCKERFILE

# run <container-worker.sh arguments>: stdin is the script that the fake Claude executes.
run() {
  cat >"$TMP_DIR/prompt"
  code=0
  bash "$WORKER" "$@" "$TMP_DIR/prompt" >"$OUT" 2>&1 || code=$?
  printf -- '--- %s (exit %s)\n' "$*" "$code"
  cat "$OUT"
}
# start_blocked: leaves a run in the background once its worker is really executing.
start_blocked() {
  local processes
  printf 'sleep 300\n' >"$TMP_DIR/prompt"
  bash "$WORKER" start "$TMP_DIR/prompt" >"$OUT" 2>&1 &
  worker_pid=$!
  for _ in $(seq 150); do
    processes=$(docker top "$CONTAINER" 2>/dev/null || true)
    [[ "$processes" != *'sleep 300'* ]] || return 0
    sleep 0.2
  done
  cat "$OUT"
  die 'the worker did not start'
}

# Reports whether a file can be opened for writing. Any refusal other than a read-only mount is
# reported as is, because file modes alone would not protect the paths.
# shellcheck disable=SC2016 # expanded by the shell inside the container
PROBE='probe() {
  local error
  if error=$( { : >>"$2"; } 2>&1); then echo "$1: writable"
  elif [[ "$error" == *"Read-only file system"* ]]; then echo "$1: read-only"
  else echo "$1: $error"; fi
}'
protected_probes() {
  printf '%s\n' "$PROBE"
  printf 'probe %q %q\n' \
    git-config .git/config \
    git-hook .git/hooks/existing \
    new-git-hook .git/hooks/new \
    claude-file .claude/commands/task.md \
    new-claude-file .claude/new \
    new-codex-file .codex/new \
    toolkit-file "$WORKER" \
    new-toolkit-file "$TOOLKIT/new" \
    shared-hook "$SHARED/hooks/existing" \
    new-shared-hook "$SHARED/hooks/new"
}
readonly_repository_probes() {
  printf '%s\n' "$PROBE"
  printf 'probe %q %q\n' file file new-file new git-directory .git/new
}
check_readonly_repository() {
  local label
  for label in file new-file git-directory; do
    check "$1: $label is read-only" line "$label: read-only"
  done
}
protected_state() {
  find "$TARGET/.git/config" "$TARGET/.git/hooks" "$TARGET/.claude" "$TOOLKIT" "$SHARED" \
    -type f -exec sha256sum {} + | sort
}

run start < <(
  readonly_repository_probes
  # shellcheck disable=SC2016 # expanded inside the container
  printf 'command -v claude\necho kept >"$CLAUDE_CONFIG_DIR/marker"\n'
)
check 'start succeeds' [ "$code" -eq 0 ]
check 'the fake Claude is used' line /opt/fake/claude
check_readonly_repository 'before approval'
check 'a finished container is reported as removed' has 'container: removed'
check 'a finished container is gone' no_container
session_id=$(sed -n 's/^session_id: //p' "$OUT")

run resume --approved "$session_id" <<<'true'
check '--approved without an approval record is refused' [ "$code" -eq 2 ]
check 'the refused run leaves no container' no_container

# The approval record that verify-session-approved.sh leaves for this session.
export CLAUDE_CODE_KIT_SESSION_ID=docker-test
export CLAUDE_CODE_KIT_STATE_HOME="$TMP_DIR/kit-state"
export CLAUDE_CODE_KIT_TMP_ROOT="$TMP_DIR/kit-tmp"
unset CLAUDE_CODE_KIT_SESSION_DIR CLAUDE_CODE_KIT_SESSION_APPROVED_FILE
SCOPE_FILE=$(bash "$TOOLKIT/components/hooks/lib/session-paths.sh" approved-scope)
SNAPSHOT_FILE=$(bash "$TOOLKIT/components/hooks/lib/session-paths.sh" delivery-snapshot)
mkdir -p "$(dirname "$SCOPE_FILE")" "$(dirname "$SNAPSHOT_FILE")"
printf 'tool:git_write\n' >"$SCOPE_FILE"
printf 'scope_sha256=%s\n' "$(sha256sum <"$SCOPE_FILE" | cut -d' ' -f1)" >"$SNAPSHOT_FILE"

run resume "$session_id" < <(
  readonly_repository_probes
  # shellcheck disable=SC2016 # expanded inside the container
  printf 'cat "$CLAUDE_CONFIG_DIR/marker"\n'
)
check 'resume without --approved succeeds' [ "$code" -eq 0 ]
check_readonly_repository 'resume without --approved'
check 'the login volume survives the container' line kept
check 'the repository is unchanged before approval' [ -z "$(git status --porcelain -- file new)" ]

state_before=$(protected_state)
run resume --approved "$session_id" < <(
  protected_probes
  printf 'set -e\ngit switch -q -c work\necho edited >file\ngit commit -q -am worker\necho committed\n'
)
check 'an approved resume succeeds' [ "$code" -eq 0 ]
check 'the worker can edit and commit after approval' line committed
check 'the edit reaches the host' [ "$(cat file)" = edited ]
check 'the edited file still belongs to the host user' [ -O file ]
check 'the commit reaches the host' [ "$(git log -1 --format=%s work)" = worker ]
for label in git-config git-hook new-git-hook claude-file new-claude-file new-codex-file \
  toolkit-file new-toolkit-file shared-hook new-shared-hook; do
  check "after approval: $label is read-only" line "$label: read-only"
done
check 'the protected files are unchanged on the host' [ "$(protected_state)" = "$state_before" ]
check 'the placeholder directory is removed again' [ ! -e .codex ]
check 'the approved container is gone' no_container

run start <<<'exit 3'
check 'a failed worker exits 1' [ "$code" -eq 1 ]
check 'a failed worker is reported' line 'worker_status: failed'
check 'a failed container is gone' no_container

CLAUDE_CODE_KIT_WORKER_TIMEOUT=3 run start <<<'sleep 300'
check 'a timeout exits 1' [ "$code" -eq 1 ]
check 'a timeout is reported' line 'worker_status: timeout'
check 'a timed-out container is gone' no_container

start_blocked
docker inspect --format \
  '{{range .Mounts}}{{if eq .Type "volume"}}volume {{.Name}}{{else}}{{.Type}} {{.Source}}{{end}} {{.RW}}{{"\n"}}{{end}}' \
  "$CONTAINER" | sed '/^$/d' | sort >"$TMP_DIR/mounts"
# The exact list also rules out the Docker socket, the real login volume and host credentials.
printf '%s\n' "bind $SHARED false" "bind $TARGET false" "bind $TOOLKIT false" "volume $VOLUME true" \
  | sort >"$TMP_DIR/expected-mounts"
check 'Docker mounts only the expected paths' diff "$TMP_DIR/expected-mounts" "$TMP_DIR/mounts"
kill -TERM "$worker_pid"
code=0
wait "$worker_pid" || code=$?
cat "$OUT"
check 'SIGTERM exits 130' [ "$code" -eq 130 ]
check 'SIGTERM is reported' line 'worker_status: interrupted'
check 'an interrupted container is gone' no_container

# SIGKILL gives the launcher no chance to clean up, which leaves a real leftover container.
start_blocked
kill -KILL "$worker_pid"
wait "$worker_pid" 2>/dev/null || true
run start <<<'true'
check 'start refuses while a leftover container exists' [ "$code" -eq 2 ]
check 'the leftover container is named' has "$CONTAINER"
code=0
bash "$WORKER" stop >"$OUT" 2>&1 || code=$?
cat "$OUT"
check 'stop succeeds' [ "$code" -eq 0 ]
check 'stop removes the leftover container' no_container

if [ "$failures" -gt 0 ]; then
  printf '\n%s Docker integration test(s) failed.\n' "$failures"
  exit 1
fi
printf '\nAll Docker integration tests passed.\n'
