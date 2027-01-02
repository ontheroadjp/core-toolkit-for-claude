#!/usr/bin/env bash
# Integration test of container-worker.sh with real Docker and fake agent CLIs (issues #621, #657, #659, #664, #671).
# It checks what the mock test cannot: actual mount permissions and actual container removal.
# Needs Linux, a non-root user and a running Docker; no login or paid API call.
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
IMAGES=()
CONTAINER=""
# Below the real temp root, where the parents of the mount become a problem (issue #664).
REVIEW_ROOT="/tmp/claude-code-kit/docker-test-$RUN_ID"

# Only resources named by this run are removed.
cleanup() {
  [ -z "$CONTAINER" ] || docker rm -f "$CONTAINER" "$CONTAINER"-{claude,codex,agy} >/dev/null 2>&1 || true
  docker volume rm -f "$VOLUME" "$VOLUME-codex" "$VOLUME-agy" >/dev/null 2>&1 || true
  [ "${#IMAGES[@]}" -eq 0 ] || docker image rm -f "${IMAGES[@]}" >/dev/null 2>&1 || true
  rm -rf "${TMP_DIR:?}" "${REVIEW_ROOT:?}"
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
# CONTAINER is the name of a writable run; read-only runs add the agent (issue #684).
# A failed query is not proof that the container is gone.
no_container() {
  local ids
  ids=$(docker ps -aq --filter "name=^/${CONTAINER}(-(claude|codex|agy))?\$") && [ -z "$ids" ]
}

# The test runs a copy of the toolkit with its own login volumes and image tags, so a local run never
# touches the real worker's logins or images. The volumes of all agents derive from CONFIG_VOLUME.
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
IMAGE_TAG=$(session_id_hash_key "$(cat "$TOOLKIT/components/container/Dockerfile")")

export TMPDIR="$TMP_DIR/tmp"
export CLAUDE_CONFIG_DIR="$TMP_DIR/host-claude"
# Must never reach a worker.
export GEMINI_API_KEY=host-secret OPENAI_API_KEY=host-secret CODEX_API_KEY=host-secret ANTHROPIC_API_KEY=host-secret
# Must reach planning and implementing workers, but never a reviewer (issue #748). The fake gh of the host
# accepts it, so that the script neither asks GitHub nor reads a real gh login (issue #751).
export CLAUDE_CODE_KIT_GH_READONLY_TOKEN=readonly-token
mkdir "$TMP_DIR/bin"
# shellcheck disable=SC2016 # expanded by the fake gh
printf '#!/bin/sh\n[ "$1" = api ]\n' >"$TMP_DIR/bin/gh"
chmod +x "$TMP_DIR/bin/gh"
export PATH="$TMP_DIR/bin:$PATH"
export GIT_CONFIG_GLOBAL="$TMP_DIR/gitconfig"
git config --global user.name tester
git config --global user.email test-fixture.invalid
git config --global core.hooksPath "$SHARED/hooks"

git init -q "$SHARED"
mkdir -p "$SHARED/hooks"
printf 'shared\n' >"$SHARED/hooks/existing"
git init -q -b main "$TARGET"
mkdir -p "$TARGET/.git/hooks"
printf 'hook\n' >"$TARGET/.git/hooks/existing"
printf 'original\n' >"$TARGET/file"
cd "$TARGET"
git add file
git commit -q -m init
CONTAINER="claude-code-kit-worker-$(repo_key_resolve "$TARGET")"

# run <subcommand> [arguments]: runs AGENT; stdin is the script that the fake CLI executes.
run() {
  local subcommand=$1
  shift
  cat >"$TMP_DIR/prompt"
  code=0
  bash "$WORKER" "$subcommand" --agent "$AGENT" "$@" "$TMP_DIR/prompt" >"$OUT" 2>&1 || code=$?
  printf -- '--- %s %s %s (exit %s)\n' "$AGENT" "$subcommand" "$*" "$code"
  cat "$OUT"
}
# newest_log <jq filter>: reads the newest line of the run log (issue #709).
newest_log() { tail -n 1 "$CLAUDE_CODE_KIT_STATE_HOME/container-worker/runs.jsonl" | jq -r "$1"; }
# logged <description> <expected values>
logged() {
  local actual
  actual=$(newest_log '[.subcommand, .worker_agent, .approved, .status, .error_reason, .worker_exit_code,
    .container_state, .image_built] | map(tostring) | join(" ")')
  printf 'log: %s\n' "$actual"
  check "the run log has $1" [ "$actual" = "$2" ]
}
# For runs that a signal ends: their exit code depends on which process ends first.
logged_status() {
  check "the run log has the status $1" [ "$(newest_log '"\(.status) \(.error_reason) \(.container_state)"')" = "$1 null removed" ]
}
# start_blocked: leaves a run in the background once its worker is really executing.
start_blocked() {
  local processes
  printf 'sleep 300\n' >"$TMP_DIR/prompt"
  bash "$WORKER" start --agent "$AGENT" "$TMP_DIR/prompt" >"$OUT" 2>&1 &
  worker_pid=$!
  for _ in $(seq 150); do
    processes=$(docker top "$CONTAINER-$AGENT" 2>/dev/null || true)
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
    agent-file "$AGENT_DIR/skills/probe" \
    new-agent-file "$AGENT_DIR/new" \
    new-other-agent-file "$OTHER_DIR/new" \
    new-agents-file .agents/new \
    new-agent-singular-file .agent/new \
    new-legacy-agents-file _agents/new \
    new-legacy-agent-file _agent/new \
    new-gemini-file .gemini/new \
    toolkit-file "$WORKER" \
    new-toolkit-file "$TOOLKIT/new" \
    shared-hook "$SHARED/hooks/existing" \
    new-shared-hook "$SHARED/hooks/new"
}
readonly_repository_probes() {
  printf '%s\n' "$PROBE"
  printf 'probe %q %q\n' file file new-file new git-directory .git/new
}
# Default temp tools must use the directory that session-paths.sh names (issue #675).
# shellcheck disable=SC2016 # expanded inside the container
temp_probes() {
  printf 'session_tmp=$(bash %q session-tmp-dir)\n' "$TOOLKIT/components/hooks/lib/session-paths.sh"
  printf '%s\n' '[ -n "$session_tmp" ] && [ "$TMPDIR" = "$session_tmp" ] && echo "TMPDIR: session"' \
    'file=$(mktemp) && echo x >"$file" && [ "$(dirname "$file")" = "$session_tmp" ] && echo "mktemp: session"' \
    'dir=$(mktemp -d) && echo x >"$dir/file" && [ "$(dirname "$dir")" = "$session_tmp" ] && echo "mktemp -d: session"'
}
check_temp() {
  local label
  for label in TMPDIR mktemp 'mktemp -d'; do
    check "$1: $label uses the session temp directory" line "$label: session"
  done
}
check_readonly_repository() {
  local label
  for label in file new-file git-directory; do
    check "$1: $label is read-only" line "$label: read-only"
  done
}
protected_state() {
  find "$TARGET/.git/config" "$TARGET/.git/hooks" "$TARGET/$AGENT_DIR" "$TOOLKIT" "$SHARED" \
    -type f -exec sha256sum {} + | sort
}

# The approval record that verify-session-approved.sh leaves for this session.
export CLAUDE_CODE_KIT_SESSION_ID=docker-test
export CLAUDE_CODE_KIT_STATE_HOME="$TMP_DIR/kit-state"
export CLAUDE_CODE_KIT_TMP_ROOT="$TMP_DIR/kit-tmp"
unset CLAUDE_CODE_KIT_SESSION_DIR CLAUDE_CODE_KIT_SESSION_APPROVED_FILE
SCOPE_FILE=$(bash "$TOOLKIT/components/hooks/lib/session-paths.sh" approved-scope)
SNAPSHOT_FILE=$(bash "$TOOLKIT/components/hooks/lib/session-paths.sh" delivery-snapshot)
mkdir -p "$(dirname "$SCOPE_FILE")" "$(dirname "$SNAPSHOT_FILE")"
printf 'tool:git_write\n' >"$SCOPE_FILE"
approve() {
  printf 'scope_sha256=%s\n' "$(sha256sum <"$SCOPE_FILE" | cut -d' ' -f1)" >"$SNAPSHOT_FILE"
}

test_toolkit_link() {
  local root=$1 original
  original=$(readlink "$root/.toolkit")
  run start --approved < <(
    printf '%s\n' "$PROBE" 'cat .toolkit/commands/task.md >/dev/null && echo readable' \
      'probe shared .toolkit/commands/task.md'
  )
  check 'shared toolkit is readable' line readable
  check 'shared toolkit refuses writes' line 'shared: read-only'
  run start --approved <<<'unlink .toolkit && ln -s elsewhere .toolkit'
  check 'link replacement fails the run' [ "$code" -eq 1 ]
  check 'link replacement is reported' line '.toolkit changed; original link restored'
  check 'host link is restored' [ "$(readlink "$root/.toolkit")" = "$original" ]
}

# test_agent <agent> <toolkit directory> <the other toolkit directory, not installed> <login volume>
#            <mount point of the login volume below /opt/worker>
test_agent() {
  local image="claude-code-kit-worker-$1:$IMAGE_TAG" volume=$4 config_dir=$5 session_id state_before label
  AGENT=$1 AGENT_DIR=$2 OTHER_DIR=$3
  printf '\n==> %s\n' "$AGENT"
  rm -rf "${TARGET:?}/$OTHER_DIR"
  mkdir -p "$TARGET/$AGENT_DIR/skills"
  touch "$TARGET/$AGENT_DIR/skills/probe"
  [[ -L "$TARGET/.toolkit" ]] || ln -s "$TOOLKIT/components" "$TARGET/.toolkit"
  rm -f "$SNAPSHOT_FILE"

  IMAGES+=("$image" "$image-base")
  bash "$WORKER" build --agent "$AGENT"
  docker run --rm --network none "$image" "$AGENT" --version >"$OUT" 2>&1 || true
  cat "$OUT"
  check 'the built image contains a working CLI' grep -qE '(^|^codex-cli )[0-9]+\.[0-9]+\.[0-9]+' "$OUT"
  check 'the image contains no other agent' [ "$(docker run --rm --network none "$image" bash -c 'type -P claude codex agy | wc -l')" = 1 ]
  # Isolated mode, as merge-pr.sh runs Python.
  check 'python3 can import PyYAML' docker run --rm --network none "$image" python3 -I -c 'import yaml'
  check 'gh runs in the image' docker run --rm --network none "$image" gh --version

  docker tag "$image" "$image-base"
  docker build -t "$image" -f - "$REPO_DIR/tests/fixtures/container-worker" <<DOCKERFILE
FROM $image-base
COPY --chmod=755 fake-$AGENT.sh /opt/fake/$AGENT
ENV PATH=/opt/fake:\$PATH
DOCKERFILE

  run start < <(
    readonly_repository_probes
    temp_probes
    printf 'command -v %s\necho kept >/opt/worker/%s/marker\n' "$AGENT" "$config_dir"
    # shellcheck disable=SC2016 # expanded inside the container
    printf 'echo "API keys: $(env | grep -c API_KEY)"\n'
    # gh itself reports the token that it would use.
    # shellcheck disable=SC2016 # expanded inside the container
    printf '[ "$(gh auth token)" != %s ] || echo "gh token: received"\ngh auth token\n' "$CLAUDE_CODE_KIT_GH_READONLY_TOKEN"
  )
  check 'start succeeds' [ "$code" -eq 0 ]
  check 'gh in the worker uses the read-only token' line 'gh token: received'
  check 'a token that the worker prints is replaced' line '[redacted]'
  check 'the agent is reported' line "worker_agent: $AGENT"
  check 'the fake CLI is used' line "/opt/fake/$AGENT"
  check 'host API keys do not reach the worker' line 'API keys: 0'
  check_readonly_repository 'before approval'
  check_temp start
  check 'a finished container is reported as removed' has 'container: removed'
  check 'a finished container is gone' no_container
  logged 'a success' "start $AGENT false ok null 0 removed false"
  session_id=$(sed -n 's/^session_id: //p' "$OUT")
  check 'logged worker session matches the CLI' [ "$(newest_log '.worker_session_id')" = "$session_id" ]
  check 'missing transcript does not invent a peak' [ "$(newest_log '.peak_context_tokens')" = null ]

  run resume --approved "$session_id" <<<'true'
  check '--approved without an approval record is refused' [ "$code" -eq 2 ]
  check 'the refused run leaves no container' no_container
  logged 'a refused approval' "resume $AGENT true environment_error approval null null false"
  run start --approved <<<'true'
  check 'start --approved without an approval record is refused' [ "$code" -eq 2 ]
  check 'the refused start leaves no container' no_container
  approve

  run resume "$session_id" < <(
    echo 'printenv RESUME_NOTICE'
    readonly_repository_probes
    printf 'cat /opt/worker/%s/marker\n' "$config_dir"
    if [ "$AGENT" = claude ]; then
      printf 'mkdir -p ~/.claude/projects/test\n'
      # shellcheck disable=SC2016 # date runs inside the worker and jq supplies $ts.
      printf 'jq -cn --arg ts "$(date -u +%%Y-%%m-%%dT%%H:%%M:%%S.%%6NZ)" %q >~/.claude/projects/test/%s.jsonl\n' \
        '{type:"assistant",timestamp:$ts,message:{id:"m",usage:{input_tokens:3,cache_read_input_tokens:4,cache_creation_input_tokens:1,output_tokens:2}}}' "$session_id"
    fi
  )
  check 'resume without --approved succeeds' [ "$code" -eq 0 ]
  check 'planning notice crosses Docker' grep -Fq '# Fresh shell: previous variables and functions' "$OUT"
  if [ "$AGENT" = claude ]; then
    check 'resume reads the matching volume transcript' [ "$(newest_log '.peak_context_tokens')" = 8 ]
  fi
  check_readonly_repository 'resume without --approved'
  check 'resume reports the same session id' line "session_id: $session_id"
  check 'the login volume survives the container' line kept
  check 'the repository is unchanged before approval' [ -z "$(git status --porcelain -- file new)" ]

  state_before=$(protected_state)
  mkdir -p docs/L0_concept
  echo original >docs/L0_concept/policy
  run resume --approved "$session_id" < <(
    echo 'printenv RESUME_NOTICE'
    protected_probes
    echo 'probe l0 docs/L0_concept/policy'
    echo 'probe new-l0 docs/L0_concept/new'
    echo 'if rm docs/L0_concept/policy; then exit 1; else echo deletion-blocked; fi'
    temp_probes
    printf 'set -e\ngit switch -q -c work-%s\necho %s >file\ngit commit -q -am worker\necho committed\n' "$AGENT" "$AGENT"
  )
  check 'an approved resume succeeds' [ "$code" -eq 0 ]
  check 'approval notice crosses Docker' grep -Fq '# Fresh shell: previous variables and functions' "$OUT"
  check 'L0 edits fail' line 'l0: read-only'
  check 'L0 creation fails' line 'new-l0: read-only'
  check 'L0 deletion fails' line deletion-blocked
  check 'L0 remains intact' [ "$(cat docs/L0_concept/policy)" = original ]
  check_temp 'approved resume'
  check 'the worker can edit and commit after approval' line committed
  check 'the edit reaches the host' [ "$(cat file)" = "$AGENT" ]
  check 'the edited file still belongs to the host user' [ -O file ]
  check 'the commit reaches the host' [ "$(git log -1 --format=%s "work-$AGENT")" = worker ]
  for label in git-config git-hook new-git-hook agent-file new-agent-file new-other-agent-file \
    new-agents-file new-agent-singular-file new-legacy-agents-file new-legacy-agent-file new-gemini-file \
    toolkit-file new-toolkit-file shared-hook new-shared-hook; do
    check "after approval: $label is read-only" line "$label: read-only"
  done
  check 'the protected files are unchanged on the host' [ "$(protected_state)" = "$state_before" ]
  for label in "$OTHER_DIR" .agents .agent _agents _agent .gemini; do
    check "the placeholder directory is removed again: $label" [ ! -e "$label" ]
  done
  check 'the approved container is gone' no_container
  logged 'an approved resume' "resume $AGENT true ok null 0 removed false"

  # A Phase 3 fix: a new conversation continues on the branch of the finished one (issue #768).
  run start --approved < <(
    protected_probes
    printf 'set -e\ngit log -1 --format="found: %%s"\necho %s-fix >file\ngit commit -q -am fix\necho committed\n' "$AGENT"
  )
  check 'an approved start succeeds' [ "$code" -eq 0 ]
  check 'a new conversation finds the earlier commit' line 'found: worker'
  check 'a new conversation can edit and commit after approval' line committed
  check 'its commit reaches the host' [ "$(git log -1 --format=%s "work-$AGENT")" = fix ]
  for label in git-config git-hook new-git-hook agent-file new-agent-file toolkit-file shared-hook; do
    check "approved start: $label is read-only" line "$label: read-only"
  done
  check 'an approved start leaves the protected files unchanged' [ "$(protected_state)" = "$state_before" ]
  check 'the container of the approved start is gone' no_container
  logged 'an approved start' "start $AGENT true ok null 0 removed false"
  if [[ "$AGENT" == claude ]]; then
    test_toolkit_link "$TARGET"
  fi

  run start <<<'echo broken; exit 3'
  check 'a failed worker exits 1' [ "$code" -eq 1 ]
  check 'a failed worker is reported' line 'worker_status: failed'
  check 'a failed container is gone' no_container
  # Claude Code reports an error with exit code 0.
  logged 'an error of the agent' "start $AGENT false failed agent_error $([ "$AGENT" = claude ] && echo 0 || echo 1) removed false"

  CLAUDE_CODE_KIT_WORKER_TIMEOUT=3 run start <<<'sleep 300'
  check 'a timeout exits 1' [ "$code" -eq 1 ]
  check 'a timeout is reported' line 'worker_status: timeout'
  check 'a timeout still reports the session id' grep -qE '^session_id: [0-9a-f-]{36}$' "$OUT"
  check 'a timed-out container is gone' no_container
  logged_status timeout

  start_blocked
  docker inspect --format \
    '{{range .Mounts}}{{if eq .Type "volume"}}volume {{.Name}}{{else}}{{.Type}} {{.Source}}{{end}} {{.RW}}{{"\n"}}{{end}}' \
    "$CONTAINER-$AGENT" | sed '/^$/d' | sort >"$TMP_DIR/mounts"
  # The exact list also rules out the Docker socket, the login volume of another agent and host credentials.
  printf '%s\n' "bind $SHARED false" "bind $TARGET false" "bind $TOOLKIT false" "volume $volume true" \
    | sort >"$TMP_DIR/expected-mounts"
  check 'Docker mounts only the expected paths' diff "$TMP_DIR/expected-mounts" "$TMP_DIR/mounts"
  # The worker holds a token, and Docker would log its output before the token is replaced in it. That
  # the output still reaches the script is proven by the answers of the runs above.
  # shellcheck disable=SC2016 # expanded inside the container
  check 'the running worker has the token' docker exec "$CONTAINER-$AGENT" \
    sh -c '[ "$GH_TOKEN" = "$1" ]' _ "$CLAUDE_CODE_KIT_GH_READONLY_TOKEN"
  check 'Docker does not log the output of a worker with a token' \
    [ "$(docker inspect --format '{{.HostConfig.LogConfig.Type}}' "$CONTAINER-$AGENT")" = none ]
  code=0
  docker logs "$CONTAINER-$AGENT" >"$TMP_DIR/docker-logs" 2>&1 || code=$?
  check 'the output of the worker cannot be read back from Docker' [ "$code" -ne 0 ]
  kill -TERM "$worker_pid"
  code=0
  wait "$worker_pid" || code=$?
  cat "$OUT"
  check 'SIGTERM exits 130' [ "$code" -eq 130 ]
  check 'SIGTERM is reported' line 'worker_status: interrupted'
  check 'SIGTERM still reports the session id' grep -qE '^session_id: [0-9a-f-]{36}$' "$OUT"
  check 'an interrupted container is gone' no_container
  logged_status interrupted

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
}

# Workers run these toolkit tests themselves, so the image must have all the tools they need (issue #742).
# One agent is enough: the tools are in the base stage. Uses the image that test_agent left.
test_toolkit_tests_in_image() {
  local test_file
  printf '\n==> toolkit tests inside the worker image\n'
  for test_file in test-link-worktree-untracked.sh test-merge-pr.sh; do
    check "$test_file succeeds inside the worker image" \
      docker run --rm --init --network none --mount "type=bind,src=$REPO_DIR,dst=$REPO_DIR,readonly" \
      "claude-code-kit-worker-claude:$IMAGE_TAG-base" bash "$REPO_DIR/tests/scripts/$test_file"
  done
}

# Plans are made in parallel by read-only runs of different agents; a writable run excludes them
# (issue #684). Uses the images and the approval record that test_agent left.
test_parallel_readers() {
  local session_id blocked_out="$TMP_DIR/blocked-out"
  printf '\n==> parallel read-only runs\n'
  mkdir -p "$TARGET/.claude" "$TARGET/.codex"
  [[ -L "$TARGET/.toolkit" ]] || ln -s "$TOOLKIT/components" "$TARGET/.toolkit"
  session_id=$(cat /proc/sys/kernel/random/uuid)
  AGENT=claude
  start_blocked
  # The blocked run keeps writing to the old file; later runs get a new one.
  mv "$OUT" "$blocked_out"

  AGENT=codex
  run start < <(readonly_repository_probes)
  check 'a second agent runs beside the first' [ "$code" -eq 0 ]
  check_readonly_repository 'parallel run'
  check 'the first agent is still running' [ -n "$(docker ps -q --filter "name=^/${CONTAINER}-claude\$")" ]
  AGENT=claude
  run start <<<'true'
  check 'a second run of the same agent is refused' [ "$code" -eq 2 ]
  for AGENT in claude codex; do
    run resume --approved "$session_id" <<<'echo changed >file'
    check "a writable $AGENT run is refused beside a read-only run" [ "$code" -eq 2 ]
    check 'the refusal names the conflict' has 'conflicting worker container'
  done

  kill -TERM "$worker_pid"
  wait "$worker_pid" || true
  check 'no container is left after the parallel runs' no_container
}

# change_dockerfile: leaves AGENT without an image, as a toolkit update does (issue #676). The new
# Dockerfile builds on the image of test_agent, so the build is fast and contains the fake CLI.
change_dockerfile() {
  local context="$TOOLKIT/components/container"
  cp "$context/Dockerfile" "$TMP_DIR/Dockerfile-aside"
  cp "$REPO_DIR/tests/fixtures/container-worker/fake-$AGENT.sh" "$context/fake-cli.sh"
  cat >"$context/Dockerfile" <<DOCKERFILE
FROM claude-code-kit-worker-$AGENT:$IMAGE_TAG-base AS $AGENT
COPY --chmod=755 fake-cli.sh /opt/fake/$AGENT
ENV PATH=/opt/fake:\$PATH
DOCKERFILE
  NEW_IMAGE="claude-code-kit-worker-$AGENT:$(session_id_hash_key "$(cat "$context/Dockerfile")")"
  IMAGES+=("$NEW_IMAGE")
  check "$AGENT: the image of the changed Dockerfile is missing" [ -z "$(docker images -q "$NEW_IMAGE")" ]
}
restore_dockerfile() {
  mv "$TMP_DIR/Dockerfile-aside" "$TOOLKIT/components/container/Dockerfile"
  rm -f "$TOOLKIT/components/container/fake-cli.sh"
}

# Uses the image that test_agent left.
test_start_builds_image() {
  AGENT=claude
  printf '\n==> start without an image\n'
  change_dockerfile
  run start <<<'echo built and running'
  check 'start without the image succeeds' [ "$code" -eq 0 ]
  check 'start without the image runs the worker' line 'built and running'
  check 'start without the image leaves the image' [ -n "$(docker images -q "$NEW_IMAGE")" ]
  check 'the container of the built image is gone' no_container
  logged 'an automatic build' 'start claude false ok null 0 removed true'
  restore_dockerfile
}

# The reviewer of /review-merge: read-only even with an approval record (issues #664, #712). Uses the
# images and the approval record that test_agent left.
# test_review <agent>
test_review() {
  local review="$REVIEW_ROOT/review" label
  AGENT=$1
  printf '\n==> read-only review with %s\n' "$AGENT"
  mkdir -p "$review"
  printf 'patch content\n' >"$review/pr-diff.patch"
  {
    readonly_repository_probes
    printf 'probe %q %q\n' review-file "$review/pr-diff.patch" new-review-file "$review/new" toolkit-file "$WORKER"
    printf 'cat %q\n' "$review/pr-diff.patch"
    # shellcheck disable=SC2016 # expanded inside the container
    printf '%s\n' 'file=$(mktemp) && echo x >"$file" && echo "mktemp: works"' \
      'echo "API keys: $(env | grep -c API_KEY)"' 'echo "GitHub tokens: $(env | grep -cE "^(GH|GITHUB)_|READONLY_TOKEN")"'
    printf '[ -e %q ] || echo "shared hooks: absent"\n' "$SHARED"
    # shellcheck disable=SC2016 # awk program for the shell inside the container
    printf 'awk -v a=%q -v b=%q '\''index($5, a "/") == 1 || index($5, b "/") == 1 { print "mount " $5 " " substr($6, 1, 2) }'\'' /proc/self/mountinfo\n' \
      "$TMP_DIR" "$REVIEW_ROOT"
  } >"$TMP_DIR/prompt"
  code=0
  bash "$WORKER" review --agent "$AGENT" "$review" "$TMP_DIR/prompt" >"$OUT" 2>&1 || code=$?
  cat "$OUT"
  check 'a review succeeds' [ "$code" -eq 0 ]
  check 'the review runs the chosen agent' line "worker_agent: $AGENT"
  check 'the reviewer can read the PR data' line 'patch content'
  check_readonly_repository review
  for label in review-file new-review-file toolkit-file; do
    check "review: $label is read-only" line "$label: read-only"
  done
  check 'the reviewer has a working temp directory' line 'mktemp: works'
  check 'host API keys do not reach the reviewer' line 'API keys: 0'
  check 'no GitHub token reaches the reviewer' line 'GitHub tokens: 0'
  check 'the reviewer does not see the shared hooks' line 'shared hooks: absent'
  check_mounts review "$TARGET ro" "$TOOLKIT ro" "$review ro"
  check 'the review container is gone' no_container
  logged 'a review' "review $AGENT false ok null 0 removed false"
  check 'the review data is unchanged' [ "$(cat "$review/pr-diff.patch")" = 'patch content' ]
}

# Uses the review data and the prompt that test_review left, and the default agent.
test_review_builds_image() {
  local review="$REVIEW_ROOT/review"
  AGENT=agy
  printf '\n==> review without an image\n'
  change_dockerfile
  code=0
  bash "$WORKER" review "$review" "$TMP_DIR/prompt" >"$OUT" 2>&1 || code=$?
  cat "$OUT"
  check 'a review without the image succeeds' [ "$code" -eq 0 ]
  check 'a review without the image runs the reviewer' line 'patch content'
  check 'a review without the image leaves the image' [ -n "$(docker images -q "$NEW_IMAGE")" ]
  restore_dockerfile
}

# The weekly aggregation reads the transcripts from the login volumes (issue #690). Uses the claude
# image and volume that test_agent left. The codex volume name does not exist.
test_log_aggregation() {
  local transcript state_before summary="$TMP_DIR/summary.jsonl" missing="$VOLUME-missing" line
  local export_dir="$TMP_DIR/export" limit_kib=64 padding_lines=50000
  AGENT=claude
  printf '\n==> aggregation of worker logs\n'
  transcript=/opt/worker/.claude/projects/proj/worker.jsonl
  line='{"type":"assistant","timestamp":"2026-12-02T10:00:00Z","cwd":"/work/repo-a","message":{"id":"m1","model":"claude-test","content":[],"usage":{"input_tokens":10,"output_tokens":5}}}'
  # The padding makes the transcript larger than limit_kib. The line comes last, so it is only counted
  # if the transcript is read to its end.
  run start < <(printf 'mkdir -p %q\n{ seq %d; printf "%%s\\n" %q; } >%q\n' \
    "$(dirname "$transcript")" "$padding_lines" "$line" "$transcript")
  check 'the transcript is written by a worker' [ "$code" -eq 0 ]
  volume_state() {
    docker run --rm --network none --mount "type=volume,src=$VOLUME,dst=/volume,readonly" --entrypoint sh \
      "claude-code-kit-worker-claude:$IMAGE_TAG" -c 'cd /volume && find . -type f -exec sha256sum {} + | sort'
  }
  state_before=$(volume_state)

  # No file can grow beyond the limit, so a copy of the logs would fail as without space (issue #797).
  code=0
  (
    ulimit -f "$limit_kib"
    python3 "$REPO_DIR/scripts/aggregate_native_logs.py" --week 2026-W49 --summary "$summary" \
      --claude-dir "$TMP_DIR/no-logs" --codex-dir "$TMP_DIR/no-logs" \
      --claude-volume "$VOLUME" --codex-volume "$missing"
  ) >"$OUT" || code=$?
  cat "$OUT"
  check 'the aggregation succeeds' [ "$code" -eq 0 ]
  check 'the volume statuses are reported' \
    [ "$(jq -c .container_logs "$OUT")" = '{"claude":"ok","codex":"volume_missing"}' ]
  check 'the worker transcript becomes a container row' \
    [ "$(jq -c '[.source, .agent, .repo, .input_tokens]' "$summary")" = '["container","claude","repo-a",10]' ]
  code=0
  (
    ulimit -f "$limit_kib"
    python3 "$REPO_DIR/scripts/aggregate_native_logs.py" --export-container-logs "$export_dir" \
      --claude-volume "$VOLUME" --codex-volume "$missing"
  ) >"$OUT" || code=$?
  cat "$OUT"
  check 'an export without space reports the failure' \
    [ "$code $(jq -r .container_logs.claude "$OUT")" = '0 read_failed' ]
  check 'an export without space reports the cause' \
    jq -e '.container_log_errors.claude | contains("File too large")' "$OUT"
  check 'an export without space leaves no partial copy' [ ! -e "$export_dir/claude" ]
  check 'the volume is unchanged' [ "$(volume_state)" = "$state_before" ]
  check 'a missing volume is not created' [ -z "$(docker volume ls -q --filter "name=$missing")" ]
}

# Prints the mounts below TMP_DIR as the kernel sees them; a duplicate mount would be an extra line.
mounts_probe() {
  local snapshot=$1
  # shellcheck disable=SC2016 # awk program for the shell inside the container
  printf 'awk -v root=%q -v snapshot=%q '\''index($5, root "/") == 1 || $5 == snapshot { print "mount " $5 " " substr($6, 1, 2) }'\'' /proc/self/mountinfo\n' "$TMP_DIR" "$snapshot"
}
# check_mounts <description> <"path ro|rw">...
check_mounts() {
  local description=$1
  shift
  printf 'mount %s\n' "$@" | LC_ALL=C sort >"$TMP_DIR/expected-mounts"
  grep '^mount ' "$OUT" | LC_ALL=C sort >"$TMP_DIR/mounts" || true
  check "$description: only the expected paths are mounted, each once" diff "$TMP_DIR/expected-mounts" "$TMP_DIR/mounts"
}

# The toolkit is changed by its own worker only through a linked worktree (issue #667). The caller stays
# in the main checkout, as /work-multi does, so the main repository and the toolkit are the same path.
# One agent is enough: the mounts do not depend on the CLI.
test_selfhost_worktree() {
  local worktree="$TMP_DIR/toolkit-worktree-1" session_id label entry_id
  local snapshot=/run/claude-code-kit-links
  local link_script="$TOOLKIT/components/scripts/link-worktree-untracked.sh"
  local status_script="$TOOLKIT/components/scripts/worktree-status.sh"
  local pending_log="$TOOLKIT/components/scripts/pending-log.sh"
  AGENT=claude
  printf '\n==> self-hosting in a linked worktree\n'
  git init -q -b main "$TOOLKIT"
  mkdir -p "$TOOLKIT/.git/hooks" "$TOOLKIT/.claude/skills" "$TOOLKIT/.codex"
  printf 'hook\n' >"$TOOLKIT/.git/hooks/existing"
  printf 'task\n' >"$TOOLKIT/.claude/skills/probe"
  ln -s "$TOOLKIT/components" "$TOOLKIT/.toolkit"
  printf '.claude/\n.codex/\n.toolkit\n' >"$TOOLKIT/.gitignore"
  printf 'original\n' >"$TOOLKIT/file"
  cd "$TOOLKIT"
  git add .
  git commit -q -m init
  SCOPE_FILE=$(bash components/hooks/lib/session-paths.sh approved-scope)
  SNAPSHOT_FILE=$(bash components/hooks/lib/session-paths.sh delivery-snapshot)
  mkdir -p "$(dirname "$SCOPE_FILE")" "$(dirname "$SNAPSHOT_FILE")"
  printf 'tool:git_write\n' >"$SCOPE_FILE"
  approve

  # Everything but the target is valid here, so only the guard can refuse these runs.
  CONTAINER="claude-code-kit-worker-$(repo_key_resolve "$TOOLKIT")"
  session_id=$(cat /proc/sys/kernel/random/uuid)
  for label in start "resume $session_id" "resume --approved $session_id"; do
    # shellcheck disable=SC2086 # split into arguments on purpose
    run $label <<<'echo changed >file'
    check "the toolkit checkout itself is refused: ${label% "$session_id"}" [ "$code" -eq 2 ]
    check 'the refusal names the toolkit repository' has 'toolkit repository itself'
    check 'the refused run leaves no container' no_container
  done

  git worktree add -q -b worktree-1 "$worktree"
  CONTAINER="claude-code-kit-worker-$(repo_key_resolve "$worktree")"
  printf '%s\n' "$worktree" >"$(dirname "$SCOPE_FILE")/work-dir.txt"
  bash "$link_script" prepare "$TOOLKIT"
  bash "$link_script" link-toolkit
  for label in .claude .codex; do
    check "link-toolkit links $label" [ "$(readlink "$worktree/$label")" = "$TOOLKIT/$label" ]
  done
  cat >"$worktree/entry" <<'ENTRY'
### saved by the parent
date: 2026-12-29
agent: a
workflow: task
step: s
issue_pr: #1
category: other
detected_by: self
what_happened: w
root_cause: r
impact: i
preventable_by: none
improvement: m
status: open
ENTRY

  run start < <(
    printf '%s\n' "$PROBE"
    printf 'probe %q %q\n' file file new-file new common-git-dir "$TOOLKIT/.git/new" main-file "$TOOLKIT/file"
    printf 'bash %q add mistakes pre-pr %q || echo "pending add: exit $?"\n' "$pending_log" "$worktree/entry"
    printf 'bash %q | sed "s/^/status: /"\n' "$status_script"
    mounts_probe "$snapshot"
    # shellcheck disable=SC2016 # expanded inside the container
    printf 'echo "workdir: $PWD"\n'
  )
  check 'start through work-dir.txt succeeds' [ "$code" -eq 0 ]
  check 'the worker runs in the worktree' line "workdir: $worktree"
  check 'worker sees only the real untracked entry' test "$(grep '^status: ' "$OUT")" = 'status: ?? entry'
  for label in file new-file common-git-dir main-file; do
    check "worktree before approval: $label is read-only" line "$label: read-only"
  done
  check_mounts 'worktree before approval' "$TOOLKIT ro" "$TOOLKIT/.git ro" "$worktree ro" "$SHARED ro" "$snapshot ro"
  check 'before approval, a worker cannot save a log entry and says so' line 'pending add: exit 2'
  check 'the worktree container is gone' no_container
  session_id=$(sed -n 's/^session_id: //p' "$OUT")
  # The parent saves on the host; the approved worker brings the entry into its branch (issue #732).
  entry_id=$(bash "$pending_log" add mistakes pre-pr "$worktree/entry" | cut -f2 | cut -d' ' -f1)
  rm "$worktree/entry"

  run resume --approved "$session_id" < <(
    printf '%s\n' "$PROBE"
    printf 'probe %q %q\n' \
      git-pointer .git \
      common-git-config "$TOOLKIT/.git/config" \
      common-git-hook "$TOOLKIT/.git/hooks/existing" \
      new-common-git-hook "$TOOLKIT/.git/hooks/new" \
      main-file "$TOOLKIT/file" \
      new-main-file "$TOOLKIT/new" \
      toolkit-file "$WORKER" \
      agent-file .claude/skills/probe \
      shared-hook "$SHARED/hooks/existing"
    for label in .claude .codex .agents .agent _agents _agent .gemini; do
      printf 'probe %q %q\n' "new-file-in-$label" "$label/new"
    done
    mounts_probe "$snapshot"
    printf 'set -e\ngit switch -q -c work-selfhost\necho selfhost >file\ngit commit -q -am worker\necho committed\n'
    printf 'bash %q link "#1" %q\n' "$pending_log" "$entry_id"
    printf 'bash %q absorb "#1"\ngit add logs\ngit commit -q -m logs\n' "$pending_log"
    # shellcheck disable=SC2016 # Evaluate status inside the worker.
    printf 'status=$(bash %q) && test -z "$status" && echo clean\n' "$status_script"
    # Mode 0444 can deny the open before the mount check. Verify ro independently in check_mounts.
    printf 'if test -r %q && ! : >>%q; then echo "snapshot: write denied"; fi\n' "$snapshot" "$snapshot"
  )
  check 'an approved resume through work-dir.txt succeeds' [ "$code" -eq 0 ]
  check 'resumed worker sees a clean worktree' line clean
  check 'worker cannot edit the snapshot' line 'snapshot: write denied'
  check 'the worker brings in the entry that the parent saved' grep -qE '^### [0-9-]+ saved by the parent$' "$worktree/logs/log_ai_mistakes.md"
  check 'the worker sees the handed-over entry as its own work' has 'this-work'
  check 'the entry stays pending until it is in main' \
    [ "$(find "$TOOLKIT/.git/claude-code-kit/pending-logs/claimed" -name 'mistakes-*.md' | wc -l)" -eq 1 ]
  check 'the worker can edit and commit in the worktree' line committed
  check 'the worktree edit reaches the host' [ "$(cat "$worktree/file")" = selfhost ]
  check 'the worktree commits reach the host' [ "$(git log -2 --format=%s work-selfhost | tr '\n' ' ')" = 'logs worker ' ]
  for label in git-pointer common-git-config common-git-hook new-common-git-hook main-file new-main-file \
    toolkit-file agent-file shared-hook \
    new-file-in-{.claude,.codex,.agents,.agent,_agents,_agent,.gemini}; do
    check "worktree after approval: $label is read-only" line "$label: read-only"
  done
  # Docker follows the links in the worktree, so .claude and .codex are mounted at their targets.
  check_mounts 'worktree after approval' "$worktree rw" "$TOOLKIT/.git rw" "$TOOLKIT ro" "$SHARED ro" \
    "$snapshot ro" "$TOOLKIT/components ro" \
    "$TOOLKIT/.git/config ro" "$TOOLKIT/.git/hooks ro" "$worktree/.git ro" \
    "$TOOLKIT/.claude ro" "$TOOLKIT/.codex ro" "$worktree"/{.agents,.agent,_agents,_agent,.gemini}' ro'
  check 'the approved worktree container is gone' no_container
  test_toolkit_link "$worktree"
  check 'the main checkout is unchanged' [ -z "$(git status --porcelain)" ]

  # The cleanup of /work: status, unlink, then a removal without --force.
  : >"$worktree/untracked"
  check 'worktree-status.sh reports an untracked file' [ "$(bash "$status_script")" = '?? untracked' ]
  rm -f "$worktree/untracked"
  check 'worktree-status.sh is clean despite the toolkit links' [ -z "$(bash "$status_script")" ]
  code=0
  git worktree remove "$worktree" >"$OUT" 2>&1 || code=$?
  check 'Git refuses to remove the worktree while it holds the links' [ "$code" -ne 0 ]
  bash "$link_script" unlink
  code=0
  git worktree remove "$worktree" >"$OUT" 2>&1 || code=$?
  cat "$OUT"
  check 'the worktree is removed without --force after unlink' [ "$code" -eq 0 ]
  check 'the worktree directory is gone' [ ! -e "$worktree" ]
  check 'the linked .claude is kept' [ -f .claude/skills/probe ]
  check 'the linked .codex is kept' [ -d .codex ]
}

test_agent claude .claude .codex "$VOLUME" .claude
test_agent codex .codex .claude "$VOLUME-codex" .codex
test_agent agy .codex .claude "$VOLUME-agy" .gemini/antigravity-cli
test_toolkit_tests_in_image
test_parallel_readers
test_start_builds_image
for agent in claude codex agy; do
  test_review "$agent"
done
test_review_builds_image
test_log_aggregation
base_layers() {
  docker image inspect --format '{{json .RootFS.Layers}}' "claude-code-kit-worker-$1:$IMAGE_TAG-base"
}
for agent in codex agy; do
  check "the claude and $agent images share the layers of the base stage" \
    [ "$(jq -n --argjson a "$(base_layers claude)" --argjson b "$(base_layers "$agent")" '($a | length) - ($a - $b | length) >= ($a | length) - 1')" = true ]
done

test_selfhost_worktree

if [ "$failures" -gt 0 ]; then
  printf '\n%s Docker integration test(s) failed.\n' "$failures"
  exit 1
fi
printf '\nAll Docker integration tests passed.\n'
