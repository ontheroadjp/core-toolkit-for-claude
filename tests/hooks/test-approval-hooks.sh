#!/bin/bash
# shellcheck disable=SC2016  # test fixtures below are single-quoted command strings; $ must stay literal
set -euo pipefail

# A container worker that runs this test has the marker set; only the cases that need it set it.
unset CLAUDE_CODE_KIT_CONTAINER_WORKER

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
GUARD_HOOK="${REPO_DIR}/components/hooks/guard-destructive-cmd.sh"
CLEANUP_HOOK="${REPO_DIR}/components/hooks/cleanup-session.sh"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TEST_REPO_DIR="${TMP_DIR}/repo"
mkdir -p "${TEST_REPO_DIR}/components/hooks/lib"
cp "${REPO_DIR}/components/hooks/auto-approve-readonly.sh" "${TEST_REPO_DIR}/components/hooks/auto-approve-readonly.sh"
cp "${REPO_DIR}/components/hooks/lib/approval-safety.sh" "${TEST_REPO_DIR}/components/hooks/lib/approval-safety.sh"
cp "${REPO_DIR}/components/hooks/lib/session-id.sh" "${TEST_REPO_DIR}/components/hooks/lib/session-id.sh"
AUTO_HOOK="${TEST_REPO_DIR}/components/hooks/auto-approve-readonly.sh"
LOG_FILE="${TEST_REPO_DIR}/logs/auto-approve/$(date '+%Y-%m').log"
SESSION_FILE="${TMP_DIR}/session-approved"
SESSION_ID="test-session-fixed"
TMP_ROOT="${TMP_DIR}/tmp-root"
# Session state is per repository (issue #515): payloads carry a cwd inside this
# throwaway git repo so the hook resolves a repo-key.
WORK_REPO="${TMP_DIR}/work-repo"
mkdir -p "$WORK_REPO"
# A fixed branch name: git commit is judged by branch, and the git default differs per machine.
git -C "$WORK_REPO" init -q -b work
# shellcheck source=components/hooks/lib/session-id.sh
. "${REPO_DIR}/components/hooks/lib/session-id.sh"
REPO_KEY="$(repo_key_resolve "$WORK_REPO")"
export TEST_PAYLOAD_CWD="$WORK_REPO"
SESSION_TMP_DIR="${TMP_ROOT}/${SESSION_ID}/${REPO_KEY}"

# Writes the verification marker (issue #516) for a session-approved file so the hook
# consults it. Mirrors what scripts/verify-session-approved.sh records.
mark_verified() {
    local file=$1
    printf 'scope_sha256=%s\napproved_sha256=%s\n' \
        "$(printf 'scope' | sha256sum | cut -d' ' -f1)" "$(sha256sum < "$file" | cut -d' ' -f1)" > "${file}.verified"
}

run_auto() {
    local command="$1"
    jq -cn --arg command "$command" '{cwd:($ENV.TEST_PAYLOAD_CWD // ""),tool_name:"Bash",tool_input:{command:$command}}' \
        | env -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID \
            CLAUDE_CODE_KIT_STATE_HOME="$TMP_DIR/state" \
            CLAUDE_CODE_KIT_SESSION_ID="$SESSION_ID" \
            CLAUDE_CODE_KIT_SESSION_APPROVED_FILE="$SESSION_FILE" \
            CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
            bash "$AUTO_HOOK"
}

run_auto_file_tool() {
    local tool_name="$1" file_path="$2"
    jq -cn --arg tool_name "$tool_name" --arg file_path "$file_path" \
        '{cwd:($ENV.TEST_PAYLOAD_CWD // ""),tool_name:$tool_name,hook_event_name:"PermissionRequest",tool_input:{file_path:$file_path}}' \
        | CODEX_CI=1 \
            CLAUDE_CODE_KIT_STATE_HOME="$TMP_DIR/state" \
            CLAUDE_CODE_KIT_SESSION_ID="$SESSION_ID" \
            CLAUDE_CODE_KIT_SESSION_APPROVED_FILE="$SESSION_FILE" \
            CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
            bash "$AUTO_HOOK"
}

run_auto_codex_symlink() {
    local command="$1"
    local codex_hook_dir="${TMP_DIR}/.codex/hooks"
    local codex_hook="${codex_hook_dir}/auto-approve-readonly.sh"
    mkdir -p "$codex_hook_dir"
    ln -sf "$AUTO_HOOK" "$codex_hook"
    jq -cn --arg command "$command" --arg hook_event_name "PermissionRequest" \
        '{cwd:($ENV.TEST_PAYLOAD_CWD // ""),tool_name:"Bash",hook_event_name:$hook_event_name,tool_input:{command:$command}}' \
        | CLAUDE_CODE_KIT_STATE_HOME="$TMP_DIR/state" \
            CLAUDE_CODE_KIT_SESSION_ID="$SESSION_ID" \
            CLAUDE_CODE_KIT_SESSION_APPROVED_FILE="$SESSION_FILE" \
            CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
            bash "$codex_hook"
}

run_auto_codex_legacy_pre_tool_use() {
    local command="$1"
    local codex_hook_dir="${TMP_DIR}/.codex/hooks"
    local codex_hook="${codex_hook_dir}/auto-approve-readonly.sh"
    mkdir -p "$codex_hook_dir"
    ln -sf "$AUTO_HOOK" "$codex_hook"
    jq -cn --arg command "$command" --arg hook_event_name "PreToolUse" \
        '{cwd:($ENV.TEST_PAYLOAD_CWD // ""),tool_name:"Bash",hook_event_name:$hook_event_name,tool_input:{command:$command}}' \
        | CLAUDE_CODE_KIT_STATE_HOME="$TMP_DIR/state" \
            CLAUDE_CODE_KIT_SESSION_ID="$SESSION_ID" \
            CLAUDE_CODE_KIT_SESSION_APPROVED_FILE="$SESSION_FILE" \
            CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
            bash "$codex_hook"
}

# The Stop cleanup only acts when the turn ends with [workflow-status:complete]; $2 overrides the message.
run_cleanup() {
    local session_id="$1" message="${2-[workflow-status:complete] Finished.}"
    jq -cn --arg session_id "$session_id" --arg message "$message" '{session_id:$session_id,last_assistant_message:$message}' \
        | env -u CLAUDE_CODE_KIT_SESSION_ID -u CLAUDE_CODE_SESSION_ID \
            -u CODEX_THREAD_ID \
            CLAUDE_CODE_KIT_STATE_HOME="$TMP_DIR/state" \
            CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
            bash "$CLEANUP_HOOK"
}

run_auto_without_session() {
    local command="$1"
    jq -cn --arg command "$command" '{cwd:($ENV.TEST_PAYLOAD_CWD // ""),tool_name:"Bash",tool_input:{command:$command}}' \
        | env -u CLAUDE_CODE_KIT_SESSION_ID -u CLAUDE_CODE_SESSION_ID \
            -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID \
            CLAUDE_CODE_KIT_STATE_HOME="$TMP_DIR/state" \
            bash "$AUTO_HOOK"
}

run_guard() {
    local command="$1"
    jq -cn --arg command "$command" '{cwd:($ENV.TEST_PAYLOAD_CWD // ""),tool_name:"Bash",tool_input:{command:$command}}' \
        | bash "$GUARD_HOOK"
}

assert_json_decision() {
    local output="$1" expected="$2"
    local actual
    actual=$(printf '%s' "$output" | jq -r '.decision')
    if [ "$actual" != "$expected" ]; then
        printf 'Expected decision=%s, got decision=%s\nOutput: %s\n' "$expected" "$actual" "$output" >&2
        exit 1
    fi
}

assert_no_output() {
    local output="$1"
    if [ -n "$output" ]; then
        printf 'Expected no output, got: %s\n' "$output" >&2
        exit 1
    fi
}

# Codex-invoked prompt-fallback case: unlike Claude (no output), the hook
# must emit a valid-but-neutral JSON object so Codex's hook engine doesn't
# error with "hook returned invalid pre-tool-use JSON output".
assert_codex_fallback() {
    local output="$1"
    if [ "$output" != '{}' ]; then
        printf 'Expected codex fallback {}, got: %s\n' "$output" >&2
        exit 1
    fi
}

assert_codex_permission_allow() {
    local output="$1"
    local behavior
    behavior=$(printf '%s' "$output" | jq -r '.hookSpecificOutput | select(.hookEventName == "PermissionRequest") | .decision.behavior')
    if [ "$behavior" != "allow" ]; then
        printf 'Expected Codex PermissionRequest allow, got: %s\n' "$output" >&2
        exit 1
    fi
}

assert_log_matches() {
    local pattern="$1"
    local line
    line=$(tail -n 1 "$LOG_FILE")
    if ! printf '%s' "$line" | grep -qE "$pattern"; then
        printf 'Log line did not match pattern %s\nLine: %s\n' "$pattern" "$line" >&2
        exit 1
    fi
}

# Parallel runner for independent run_auto cases: same expected outcome, no
# log-tail assertion, no session/repo state mutation within the group. Loops
# that check assert_log_matches or mutate SESSION_FILE/TEST_GIT_REPO stay
# sequential and are not converted to this helper.
JOBS="$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)"

run_parallel_case() {
    local expected="$1" command="$2"
    local output
    output=$(run_auto "$command")
    if [ "$expected" = "NO_OUTPUT" ]; then
        if [ -n "$output" ]; then
            printf 'Expected no output, got: %s\nCommand: %s\n' "$output" "$command" >&2
            return 1
        fi
        return 0
    fi
    local actual
    actual=$(printf '%s' "$output" | jq -r '.decision')
    if [ "$actual" != "$expected" ]; then
        printf 'Expected decision=%s, got decision=%s\nCommand: %s\nOutput: %s\n' "$expected" "$actual" "$command" "$output" >&2
        return 1
    fi
}
export -f run_auto run_parallel_case
export TMP_DIR SESSION_FILE SESSION_ID TMP_ROOT AUTO_HOOK

# expected: a decision value ("approve"/"block"/...) or the sentinel
# "NO_OUTPUT" for assert_no_output-equivalent checks. Remaining args are each
# run as an independent run_auto case in parallel.
run_parallel_group() {
    local expected="$1"
    shift
    printf '%s\0' "$@" | xargs -0 -P "$JOBS" -I CMD bash -c 'run_parallel_case "$0" "$1"' "$expected" CMD
}

output=$(run_auto 'git reset --hard')
assert_json_decision "$output" "block"

output=$(run_auto 'rm -fr /usr')
assert_json_decision "$output" "block"

run_parallel_group "approve" \
    'nl -ba README.md' \
    'cd site' \
    'test -f README.md && echo present' \
    'if [ -f README.md ]; then sed -n '\''1p'\'' README.md; else echo missing; fi' \
    'for f in README.md CLAUDE.md; do test -f "$f" || echo missing; done' \
    $'for f in README.md CLAUDE.md\ndo\n  test -f "$f"\ndone' \
    'gh pr checks 143' \
    'git -C /tmp status --porcelain' \
    'rg -n "foo|bar" README.md' \
    'printf value | sed -n '\''1p'\''' \
    'echo value | sha256sum' \
    'SESSION_ID="codex-$(printf '\''%s'\'' "$CODEX_THREAD_ID" | sha256sum | cut -c1-16)"' \
    'strings README.md' \
    'readlink AGENTS.md' \
    'ss -ltnp' \
    'apt-cache policy vim' \
    'desktop-file-validate applications/alacritty/Alacritty.desktop' \
    'man keyd' \
    'diff file1.txt file2.txt' \
    'sleep 1' \
    'sed -n '\''/error/p'\'' README.md' \
    'sed -e '\''s/error/warning/'\'' README.md' \
    'awk '\''{ getline value; print value }'\'' README.md' \
    'curl --head localhost' \
    'curl -sSI localhost' \
    'node --version' \
    'npm --version' \
    'python --version' \
    'go version' \
    'bash --version' \
    'npm view vitepress version' \
    'npm list --depth=0' \
    'npm config get registry' \
    'npm run' \
    'gh --version' \
    'mise current' \
    'mise ls' \
    'mise list' \
    'git merge-base main HEAD' \
    'git merge-base --is-ancestor main HEAD' \
    'pgrep -f node' \
    'gh api repos/octocat/hello-world' \
    'gh api repos/octocat/hello-world --paginate' \
    'gsettings get org.gnome.desktop.interface gtk-theme' \
    'gsettings list-recursively org.gnome.desktop.interface' \
    'journalctl -u ssh -n 50' \
    'journalctl --since today' \
    'gnome-extensions info example-extension-uuid' \
    'gnome-extensions list' \
    'dpkg -l gnome-shell' \
    'dpkg -L gnome-shell' \
    'dpkg -s gnome-shell' \
    'dpkg -S /usr/bin/git' \
    'dpkg --list' \
    'dpkg --listfiles gnome-shell' \
    'dpkg --status gnome-shell' \
    'dpkg --search /usr/bin/git' \
    'gdbus introspect --session --dest org.freedesktop.Notifications --object-path /org/freedesktop/Notifications' \
    'gresource list /usr/share/gnome-shell/gnome-shell-theme.gresource' \
    'gresource list-sections /usr/share/gnome-shell/gnome-shell-theme.gresource' \
    'tmux display-message -p "#W"' \
    'tmux list-windows' \
    'tmux list-sessions' \
    'tmux list-panes' \
    'tmux show-options -g' \
    'bash -n script.sh' \
    'node --check script.js' \
    'node -c script.js'

output=$(run_auto $'git diff --check\nnode --version\ncd site')
assert_json_decision "$output" "approve"

output=$(run_auto $'gh pr view 143 --json mergeable,mergeStateStatus,isDraft,state,url,headRefOid\ngh pr checks 143')
assert_json_decision "$output" "approve"

# git add / commit / fetch in their narrow known-safe shapes must auto-approve
# unconditionally, independent of any session-approved state (no SESSION_FILE
# has been written yet at this point in the test).
run_parallel_group "approve" \
    'git add README.md' \
    'git add README.md docs/L0_concept/policy.md' \
    'git commit -m "docs: sync documentation"' \
    "git commit --message 'fix: correct typo'" \
    'git fetch' \
    'git fetch origin' \
    'git fetch origin main' \
    'git -C /tmp fetch origin' \
    'git -C /tmp fetch origin main' \
    'git checkout main' \
    'git switch main'

run_parallel_group "NO_OUTPUT" \
    'if [ -f README.md ]; then touch unsafe; fi' \
    'for f in a b; do touch unsafe; done' \
    'for ((i=0;i<3;i++)); do echo $i; done' \
    'for f in $(rm -rf /); do echo "$f"; done' \
    'for f; do echo "$f"; done' \
    'printf value | some-unknown-command' \
    'echo value & touch unsafe' \
    'git branch new-branch' \
    'git branch -d old-branch' \
    'git remote add origin ../repo.git' \
    'git tag v1.0.0' \
    'git tag -d v1.0.0' \
    'git reflog expire --all' \
    'git config user.name example' \
    'git diff --output=/tmp/diff.txt' \
    'find . -delete' \
    'sed -i s/a/b/ README.md' \
    'sed -e '\''w unsafe-output'\'' README.md' \
    'sed '\''1w unsafe-output'\'' README.md' \
    'sed -e '\''e touch unsafe-output'\'' README.md' \
    'sort -o /tmp/sorted README.md' \
    'yq -i .key=value config.yml' \
    'awk '\''BEGIN { system("touch /tmp/unsafe") }'\''' \
    'awk '\''BEGIN { "touch unsafe-output" | getline result }'\''' \
    'env echo value' \
    'date --set tomorrow' \
    'hostname changed-host' \
    'curl -X POST localhost' \
    'curl --data value localhost' \
    'curl -dvalue localhost' \
    'curl -T artifact localhost' \
    'curl -oartifact localhost' \
    'curl -K curl.conf localhost' \
    'curl -so unsafe-output localhost' \
    'curl -sO localhost/file' \
    'npm run docs:build' \
    'npm publish' \
    'npm audit --fix' \
    'npm exec tool' \
    'npm test' \
    'npm version patch' \
    'mise use node@20' \
    'mise install' \
    'mise settings set idiomatic_version_file_enable_tools true' \
    'bash version' \
    'python -v script.py' \
    'ruby version' \
    'pytest' \
    'python -m pytest' \
    'echo "$(some-unknown-command)"' \
    'cat <(some-unknown-command)' \
    'git merge-base --output=/tmp/x main HEAD' \
    'gsettings set org.gnome.desktop.interface gtk-theme Adwaita' \
    'gsettings reset org.gnome.desktop.interface gtk-theme' \
    'journalctl --vacuum-time=1s' \
    'journalctl --rotate' \
    'journalctl --flush' \
    'journalctl --update-catalog' \
    'journalctl --smart-relinquish-var' \
    'gh api repos/octocat/hello-world -X POST' \
    'gh api repos/octocat/hello-world -XPOST' \
    'gh api repos/octocat/hello-world -f key=value' \
    'gh api repos/octocat/hello-world -fkey=value' \
    'gh api repos/octocat/hello-world -Fkey=value' \
    'gh api repos/octocat/hello-world --input body.json' \
    'gh api -X POST repos/octocat/hello-world/issues/42/dependencies/blocked_by -F issue_id=1' \
    'gnome-extensions disable example-extension-uuid' \
    'gnome-extensions enable example-extension-uuid' \
    'dpkg -i package.deb' \
    'dpkg -r gnome-shell' \
    'dpkg -P gnome-shell' \
    'dpkg --configure -a' \
    'dpkg -l -L gnome-shell' \
    'dpkg -l -i package.deb' \
    'dpkg' \
    'dpkg -x package.deb /tmp' \
    'gdbus call --session --dest org.freedesktop.Notifications --object-path /org/freedesktop/Notifications --method org.freedesktop.Notifications.CloseNotification 1' \
    'gresource compile --target=out.gresource src' \
    'tmux send-keys -t 0 "echo hi" Enter' \
    'tmux kill-session -t 0' \
    'tmux kill-window -t 0' \
    'tmux new-session -d' \
    'bash -n -c "echo hi"' \
    'bash script.sh' \
    'node --check -e "process.exit(1)"' \
    'node --check -r ./side-effect.js target.js' \
    'node --check --require ./side-effect.js target.js' \
    'node --check --import ./side-effect.js target.js' \
    'node --check --experimental_loader=./side-effect.js target.js' \
    'node --check --experimental-config-file=./config.json target.js' \
    'node --check ./a.js ./b.js' \
    'bash -n -x script.sh' \
    'bash -n script.sh extra-arg' \
    'node script.js' \
    'git add -A' \
    'git add --all' \
    'git add .' \
    'git add *' \
    'git add -A README.md' \
    'git add -p README.md' \
    'git commit --amend' \
    'git commit --amend -m "docs: sync documentation"' \
    'git commit -m "docs: sync documentation" --no-verify' \
    'git commit -n -m "docs: sync documentation"' \
    'git commit -a -m "docs: sync documentation"' \
    'git commit -m "docs: sync documentation" README.md' \
    'git commit -m docs' \
    'git commit -m "unterminated' \
    'git fetch origin +main:main' \
    'git fetch origin main:main' \
    'git fetch origin +main' \
    'git fetch origin main extra' \
    'git fetch --all' \
    'git fetch --prune origin' \
    'git checkout other-branch' \
    'git switch other-branch' \
    'git checkout -- main' \
    'git checkout -b main' \
    'git switch -c main' \
    'git checkout main extra-arg'

# Quote-aware write-redirect detection: a '>' used as a comparison operator
# inside a single-quoted script (not a real file-write redirect) must not be
# misread as one. cmd 2>&1 / cmd 1>&2 (fd duplication, not a background
# operator) must also stay auto-approved when otherwise read-only.
run_parallel_group "approve" \
    'awk -F: '\''$1>130 && $1<200'\'' README.md' \
    'grep -n foo README.md | awk -F: '\''$1>10 && $1<20'\''' \
    'cat README.md 2>&1' \
    'cat README.md 1>&2'

# awk's own print/printf output-redirect ('>' / '>>') writes a file
# independently of the shell-level write-redirect check, which sees the
# single-quoted script as opaque text. Must still prompt fallback.
for command in \
    'awk '\''BEGIN { print 1 > "/tmp/unsafe" }'\''' \
    'awk '\''{ print $1 >> "out.txt" }'\'' README.md'; do
    output=$(run_auto "$command")
    assert_no_output "$output"
done

# '>&word' where word is not a bare fd number/'-' is a real file-write
# redirect in bash (equivalent to &>word), not fd duplication — must not be
# exempted from write-redirect / background-operator rejection.
for command in \
    'cat README.md >&somefile' \
    'echo value >&some-log.txt'; do
    output=$(run_auto "$command")
    assert_no_output "$output"
done

# command -v <name>: read-only lookup equivalent to `type`.
output=$(run_auto 'command -v codex')
assert_json_decision "$output" "approve"

# command -v with more than a single argument does not match the strict
# single-argument shape and falls back to prompt.
output=$(run_auto 'command -v codex extra-arg')
assert_no_output "$output"

# codex --version / --help: runtime version/help check.
for command in 'codex --version' 'codex --help'; do
    output=$(run_auto "$command")
    assert_json_decision "$output" "approve"
done

# codex subcommands are not version/help checks and must prompt fallback.
output=$(run_auto 'codex exec "do something"')
assert_no_output "$output"

# kill -0 <pid...>: signal 0 sends nothing — a pure liveness check.
for command in \
    'kill -0 2475016' \
    'kill -0 111 222 333'; do
    output=$(run_auto "$command")
    assert_json_decision "$output" "approve"
done

# Any other kill invocation (real signal, negative/process-group pid, bare
# pid with no signal flag, non-numeric target) must prompt fallback.
for command in \
    'kill -9 2475016' \
    'kill -0 -2475016' \
    'kill 2475016' \
    'kill -0 not-a-pid'; do
    output=$(run_auto "$command")
    assert_no_output "$output"
done

# mkdir -p restricted to the session tmp directory (or a descendant).
for command in \
    "mkdir -p \"${SESSION_TMP_DIR}\"" \
    "mkdir -p \"${SESSION_TMP_DIR}/subdir\""; do
    output=$(run_auto "$command")
    assert_json_decision "$output" "approve"
done

# mkdir outside the session tmp dir, without -p, or with multiple paths must
# prompt fallback.
for command in \
    'mkdir -p /etc/evil' \
    "mkdir -p ${TMP_ROOT}/other-session" \
    "mkdir \"${SESSION_TMP_DIR}\"" \
    "mkdir -p \"${SESSION_TMP_DIR}\" \"${SESSION_TMP_DIR}/other\""; do
    output=$(run_auto "$command")
    assert_no_output "$output"
done

# xargs / find -exec: recursively validate the wrapped command instead of
# always prompting (issue #254). Read-only wrapped commands are approved,
# including through a full pipeline and the batching (+) terminator and
# multiple -exec clauses in one find command.
run_parallel_group "approve" \
    'find logs/auto-approve -name "*.log" | head -1 | xargs -I{} tail -20 {}' \
    'xargs -I{} tail -20 {}' \
    'xargs -I {} cat {}' \
    'xargs -0 grep -l TODO' \
    'xargs -n1 -P4 echo' \
    'xargs -- cat' \
    'xargs cat' \
    'find . -type f -exec cat {} \;' \
    'find . -name "*.log" -execdir head -5 {} \;' \
    'find . -type f -exec grep -l TODO {} +' \
    'find . -exec echo start \; -exec cat {} \;'

# Unsafe wrapped commands, a missing terminator, one unsafe clause among
# several, an unrecognized xargs option (long option or clustered short
# flags), a wrapped command the hook doesn't otherwise recognize (sh -c), and
# variable-expansion smuggling of the wrapped command must all prompt
# fallback.
run_parallel_group "NO_OUTPUT" \
    'xargs -I{} rm {}' \
    'xargs rm -rf' \
    'xargs --max-args=1 cat' \
    'xargs -rt cat' \
    'find . -type f -exec rm {} \;' \
    'find . -exec cat {}' \
    'find . -exec cat {} \; -exec rm {} \;' \
    'find . -exec sh -c "rm {}" \;' \
    "XARGSOPT='-I{} rm'; xargs \$XARGSOPT {}" \
    "FINDEXEC='-exec rm {} \\;'; find . \$FINDEXEC"

# -fprintf writes to a file directly and doesn't wrap a command, so it stays
# unconditionally rejected like -delete (tested above) even though
# -exec/-execdir/-ok/-okdir are no longer a blanket reject.
output=$(run_auto 'find . -fprintf out.txt "%p\n"')
assert_no_output "$output"

# $() with read-only content → approve
run_parallel_group "approve" \
    'PR_BODY=$(cat /tmp/file)' \
    'SYNC_RESULT=$(cat /tmp/other)' \
    'SESSION_ID=$(basename "$(dirname "/tmp/x")" 2>/dev/null)' \
    'echo "$(cat /tmp/file)"' \
    $'PR_BODY=$(cat /tmp/a)\nSYNC=$(cat /tmp/b)'

# $() with unsafe content → prompt fallback
for command in \
    'VAR=$(rm -rf /tmp/x)' \
    'VAR=$(curl -o /tmp/file http://example.com)' \
    'VAR=$(some-unknown-command)'; do
    output=$(run_auto "$command")
    assert_no_output "$output"
done

# Unquoted variable expansion bypass: a pure-assignment segment stages a
# dangerous flag string, and a later unquoted reference smuggles it past an
# exclusion-based/single-token-shape allowlist check. All must prompt fallback.
run_parallel_group "NO_OUTPUT" \
    'ARGS="--require=./side-effect.js target.js"; node --check $ARGS' \
    "FILE='script.sh extra-arg'; bash -n \$FILE" \
    "OPTS='-o /tmp/evil http://example.com'; curl \$OPTS" \
    "OPTS='-XPOST'; gh api repos/octocat/hello-world \$OPTS" \
    "GITOPT='--output=/tmp/evil'; git diff \$GITOPT" \
    "SEDOPT='-i'; sed \$SEDOPT s/a/b/ README.md" \
    "FINDOPT='-delete'; find . \$FINDOPT" \
    "SORTOPT='-o /tmp/sorted'; sort \$SORTOPT README.md" \
    "DATEOPT='--set tomorrow'; date \$DATEOPT" \
    "JOPT='--rotate'; journalctl \$JOPT" \
    "ADDOPT='-A'; git add \$ADDOPT" \
    "MSG='\"pwned\" --amend'; git commit -m \$MSG" \
    "REF='+main:main'; git fetch origin \$REF"

# Unquoted variable expansion in flag-invariant plain tools remains safe and
# stays auto-approved (no exclusion/single-token-shape check to bypass).
for command in \
    'FILE=README.md; cat $FILE' \
    'FILE=README.md; grep -n foo $FILE'; do
    output=$(run_auto "$command")
    assert_json_decision "$output" "approve"
done

# awk script field references ($1, $2, ...) inside a single-quoted script are
# not flagged as unquoted variable expansion.
output=$(run_auto 'awk '\''{ print $1 }'\'' README.md')
assert_json_decision "$output" "approve"

# Round-2 review findings: (1) normalize_git_directory_prefix discards the
# "-C <dir>" operand before the variable guard ran, hiding a variable placed
# there; (2) a double-quoted "$VAR" is not word-split but its resolved value
# can still itself be a single dangerous flag, invisible to exclusion scans;
# (3) escape handling ran before the single-quote check, so a literal
# backslash immediately before a closing single quote (e.g. 'foo\') was
# misread as escaping it, desyncing quote-tracking for the rest of the
# segment. All must prompt fallback.
run_parallel_group "NO_OUTPUT" \
    "DIR='repo branch -D victim'; git -C \$DIR diff" \
    'OUT="--output=/tmp/evil"; git diff "$OUT"' \
    "OPTS='-o /tmp/evil'; curl --user-agent 'foo\\' \$OPTS https://example.com" \
    "YQOPT='-i'; yq \$YQOPT .key=value config.yml" \
    "SCRIPT='{system(\"touch unsafe\")}'; awk \$SCRIPT README.md" \
    "OPTS='-o /tmp/evil'; curl --user-agent \"foo'bar\" \$OPTS https://example.com"

# Round-3 review finding: _extract_subshell_contents / _strip_subshells had
# no escape handling, so an escaped double quote (\") inside a $(...)
# argument was misread as closing the string, miscounting paren depth for
# the rest of the segment. When depth never returns to 0, the trailing text
# (including a variable reference) is silently dropped from what
# _has_variable_expansion ever sees, so it auto-approves. Must prompt fallback.
output=$(run_auto 'OPTS='"'"'-o /tmp/evil'"'"'; curl $(printf https://example.com "\"(") $OPTS')
assert_no_output "$output"

# Follow-up finding: neither helper tracked single quotes at depth=0 (before
# entering any $(...)), so a literal $( inside a single-quoted argument (e.g.
# curl '$(' ...) was mistaken for a real subshell start. No matching )
# exists anywhere in the string, so depth never returns to 0 and everything
# after it — including a variable reference — is silently dropped from what
# gets validated. Must prompt fallback; single quotes suppress all expansion
# in real bash, so '$(' is just two literal characters.
output=$(run_auto "OPTS='-o /tmp/evil'; curl '\$(' \$OPTS https://example.com")
assert_no_output "$output"

# Follow-up finding: the depth=0 fix above only tracked single quotes, not
# double quotes, so a literal ' appearing inside a "..." string (not
# starting a real quote in real bash) was misread as opening one, which then
# swallowed a genuine following $( that should have been caught and
# recursively validated. Must prompt fallback: cat "foo'$(touch ...)" really
# does run touch in real bash.
output=$(run_auto 'cat "foo'"'"'$(touch /tmp/unsafe)"')
assert_no_output "$output"

# Follow-up finding: nested $(...) did not save/restore the enclosing
# quote state, so a nested substitution inside a double-quoted string one
# level down (e.g. $(printf '%s' "$(touch ...)")) leaked the outer level's
# quote='"' into the nested level, causing the nested closing ) to be
# misread as a literal character inside a (stale) quote instead of closing
# the nested subshell. Depth then never returns to 0, so extraction yields
# no content and the pure-assignment segment is wrongly treated as safe.
# Must prompt fallback: the nested touch really does run in real bash.
output=$(run_auto "X=\$(printf '%s' \"\$(touch /tmp/unsafe)\")")
assert_no_output "$output"

# Redesign (tokenizer unification) regression: the old saw_dollar look-ahead
# flag used only inside _extract_subshell_contents was not reset when an
# escaped character was consumed, so an escaped " could leave saw_dollar
# stuck at 1 and cause a later ( to be misread as starting a nested $(,
# corrupting depth tracking for the rest of the segment. The unified
# tokenizer has no such flag to leak. Must prompt fallback: the nested touch
# really does run in real bash.
output=$(run_auto 'cat $(printf "$\"(" $(touch /tmp/unsafe))')
assert_no_output "$output"

# Redesign (tokenizer unification) regression: ANSI-C quoting ($'...') was
# previously parsed as an ordinary single-quoted string (no escape
# awareness), so an escaped quote inside it (\' — a real escape sequence in
# $'...') was misread as the closing quote, causing the actual closing quote
# and everything after it — including a genuine $(...) — to be misclassified
# as still being inside the string (or, once mis-closed, letting a
# subsequent read-only-looking allowlist match hide the trailing subshell).
# Must prompt fallback: the trailing touch really does run in real bash.
output=$(run_auto "cat \$'foo\\'bar'\$(touch /tmp/unsafe)")
assert_no_output "$output"

mkdir -p "$(dirname "$SESSION_FILE")"
printf '%s\n' 'tool:git_write' > "$SESSION_FILE"
mark_verified "$SESSION_FILE"
# Log contract (issue #485): only blocked decisions are appended to the log.
# approved and user_prompt decisions must not write anything.
log_line_count() {
    if [ -f "$LOG_FILE" ]; then wc -l < "$LOG_FILE" | tr -d ' '; else printf '0'; fi
}
assert_log_unchanged() {
    local before="$1" after
    after=$(log_line_count)
    if [ "$before" != "$after" ]; then
        printf 'Log changed (%s -> %s lines) for a non-blocked decision\n' "$before" "$after" >&2
        exit 1
    fi
}

output=$(run_auto 'git reset --hard')
assert_json_decision "$output" "block"
assert_log_matches '] agent=claude session=test-session-fixed result=blocked[[:space:]]+tool=Bash[[:space:]]+duration_ms=(NA|[0-9]+)[[:space:]]+git reset --hard \(.+\)$'

log_before=$(log_line_count)
output=$(run_auto 'git status --porcelain')
assert_json_decision "$output" "approve"
assert_log_unchanged "$log_before"

output=$(run_auto_codex_symlink 'git status --porcelain')
assert_codex_permission_allow "$output"
assert_log_unchanged "$log_before"

output=$(run_auto_codex_legacy_pre_tool_use 'git status --porcelain')
assert_codex_fallback "$output"

output=$(run_auto_without_session 'git status --porcelain')
assert_json_decision "$output" "approve"
assert_log_unchanged "$log_before"

# user_prompt (fallback to the normal confirmation) must not be logged either.
output=$(run_auto 'sed -i s/a/b/ somefile')
assert_no_output "$output"
assert_log_unchanged "$log_before"

# blocked without a resolvable session is logged with session=n/a.
output=$(run_auto_without_session 'git reset --hard')
assert_json_decision "$output" "block"
assert_log_matches '] agent=claude session=n/a result=blocked[[:space:]]+tool=Bash'

output=$(run_auto 'git add hooks/auto-approve-readonly.sh')
assert_json_decision "$output" "approve"

for command in \
    'git fetch origin main' \
    'git -C /tmp fetch origin main' \
    'git pull --ff-only origin main' \
    'git branch -d merged-branch'; do
    output=$(run_auto "$command")
    assert_json_decision "$output" "approve"
done

output=$(run_auto $'git status --porcelain\ngit checkout main\ngit pull --ff-only origin main\ngit status --short\ngit log -1 --oneline')
assert_json_decision "$output" "approve"

output=$(run_auto 'test -d . && git branch --show-current && test -f README.md')
assert_json_decision "$output" "approve"

output=$(run_auto $'if [ -f ~/.config/claude-code-kit/partials/git-pr.md ]; then\n  sed -n '\''1,280p'\'' ~/.config/claude-code-kit/partials/git-pr.md\nelse\n  sed -n '\''1,280p'\'' partials/git-pr.md\nfi\ngit add docs/L3_implementation/specification_summary.md\ngit diff --staged\ngit commit -m "docs: sync documentation"\ngit push origin feature\ngit status --porcelain')
assert_json_decision "$output" "approve"

for command in \
    'git pull origin main' \
    'git pull --ff-only --rebase origin main' \
    'gh pr merge 143'; do
    output=$(run_auto "$command")
    assert_no_output "$output"
done

run_parallel_group "block" \
    'git push origin +main:main' \
    'git checkout -f main' \
    'git checkout --force main' \
    'git checkout main --force' \
    'git switch --force main' \
    'git checkout .' \
    'git branch --delete --force old-branch' \
    'git branch -df old-branch'

printf '%s\n' 'tool:git_write' 'tool:gh_pr_write:143' > "$SESSION_FILE"
mark_verified "$SESSION_FILE"
output=$(run_auto 'gh pr merge 143')
assert_json_decision "$output" "approve"

# Numbered gh_pr_write/gh_issue_write grants (issue #297): the grant only
# covers its own target number for verbs other than create; create stays
# number-agnostic (no existing target to scope to). A grant for a different
# number must not authorize the command (cross-number negative case).
output=$(run_auto 'gh pr merge 144')
assert_no_output "$output"

output=$(run_auto 'gh pr edit 143 --title "new title"')
assert_json_decision "$output" "approve"

output=$(run_auto 'gh pr edit 144 --title "new title"')
assert_no_output "$output"

output=$(run_auto 'gh pr checkout 143')
assert_json_decision "$output" "approve"

output=$(run_auto 'gh pr checkout 144')
assert_no_output "$output"

output=$(run_auto 'gh pr checkout some-branch')
assert_no_output "$output"

output=$(run_auto 'gh pr create --title "feat: x" --body "y"')
assert_json_decision "$output" "approve"

printf '%s\n' 'tool:git_write' 'tool:gh_issue_write:42' 'tool:gh_issue_write:99' > "$SESSION_FILE"
mark_verified "$SESSION_FILE"
output=$(run_auto 'gh issue edit 42 --add-label bug')
assert_json_decision "$output" "approve"

output=$(run_auto 'gh issue edit 99 --add-label bug')
assert_json_decision "$output" "approve"

output=$(run_auto 'gh issue edit 43 --add-label bug')
assert_no_output "$output"

# blocked_by writes via gh issue edit stay within the existing per-issue gh_issue_write scope (issue #492)
output=$(run_auto 'gh issue edit 42 --add-blocked-by 7')
assert_json_decision "$output" "approve"

output=$(run_auto 'gh issue edit 43 --add-blocked-by 7')
assert_no_output "$output"

output=$(run_auto 'gh issue comment 42 --body "done"')
assert_json_decision "$output" "approve"

output=$(run_auto 'gh issue comment 100 --body "done"')
assert_no_output "$output"

output=$(run_auto 'gh issue close 99')
assert_json_decision "$output" "approve"

output=$(run_auto 'gh issue reopen 42')
assert_json_decision "$output" "approve"

output=$(run_auto 'gh issue delete 42')
assert_json_decision "$output" "approve"

output=$(run_auto 'gh issue create --title "feat: x" --body "y"')
assert_json_decision "$output" "approve"

# A malformed (non-numeric) grant suffix must never match, including for
# create — the grant is inert rather than falling back to the old
# number-agnostic behavior.
printf '%s\n' 'tool:gh_issue_write:abc' > "$SESSION_FILE"
mark_verified "$SESSION_FILE"
output=$(run_auto 'gh issue create --title "feat: x" --body "y"')
assert_no_output "$output"

output=$(run_auto 'gh issue edit 42 --add-label bug')
assert_no_output "$output"

# tool:gh_label_write (issue #301): bare category (no numbered target, unlike
# gh_issue_write/gh_pr_write) that covers commands/new-issue.md's Step 4
# proposed-new-label creation. Only `gh label create` is in scope; other verbs
# and other gh subcommands must not be covered by this grant.
printf '%s\n' 'tool:gh_label_write' > "$SESSION_FILE"
mark_verified "$SESSION_FILE"
output=$(run_auto 'gh label create --name "needs-info" --description "d" --color "0075ca"')
assert_json_decision "$output" "approve"

output=$(run_auto 'gh label edit bug --description "d"')
assert_no_output "$output"

output=$(run_auto 'gh issue create --title "feat: x" --body "y"')
assert_no_output "$output"

printf '%s\n' 'tool:git_write' > "$SESSION_FILE"
mark_verified "$SESSION_FILE"
output=$(run_auto 'gh label create --name "needs-info" --description "d" --color "0075ca"')
assert_no_output "$output"

printf '%s\n' 'tool:git_write' 'tool:gh_pr_write:143' > "$SESSION_FILE"
mark_verified "$SESSION_FILE"

output=$(run_auto_file_tool "Write" "${SESSION_TMP_DIR}/scratch.txt")
assert_codex_permission_allow "$output"

output=$(run_auto_file_tool "Edit" "${SESSION_TMP_DIR}/scratch.txt")
assert_codex_permission_allow "$output"

output=$(run_auto_file_tool "Write" "${TMP_ROOT}/other-session/scratch.txt")
assert_codex_fallback "$output"

rm -rf "$SESSION_TMP_DIR"
mkdir -p "$TMP_ROOT" "${TMP_DIR}/symlink-target"
ln -s "${TMP_DIR}/symlink-target" "$SESSION_TMP_DIR"
output=$(run_auto_file_tool "Write" "${SESSION_TMP_DIR}/scratch.txt")
assert_codex_fallback "$output"
rm -f "$SESSION_TMP_DIR"

output=$(run_auto 'gh run rerun 12345')
assert_no_output "$output"

output=$(run_auto 'some-unknown-command --flag')
assert_no_output "$output"

# Codex-invoked fallback: unlike Claude (no output), the hook must emit
# valid {} JSON so Codex's hook engine doesn't error on empty stdout
# (issue #265).
output=$(run_auto_codex_symlink 'some-unknown-command --flag')
assert_codex_fallback "$output"

output=$(run_auto_codex_symlink 'TMP_DIR=$(mktemp -d) && echo "$TMP_DIR"')
assert_codex_fallback "$output"

output=$(run_guard 'git reset --hard')
assert_json_decision "$output" "block"

for command in \
    'git push origin +main:main' \
    'git checkout --force main' \
    'git branch --delete --force old-branch'; do
    output=$(run_guard "$command")
    assert_json_decision "$output" "block"
done

output=$(run_guard 'git status --porcelain')
assert_no_output "$output"

output=$(run_guard 'test -d . && git branch --show-current && test -f README.md')
assert_no_output "$output"

run_cleanup "$SESSION_ID"

# --- Working repo file operation tests ---

TEST_GIT_REPO="${TMP_DIR}/test-git-repo"
mkdir -p "$TEST_GIT_REPO"
git -C "$TEST_GIT_REPO" init -q -b feature-test
git -C "$TEST_GIT_REPO" config user.email "ci-test-noreply"
git -C "$TEST_GIT_REPO" config user.name "Test"
echo "initial" > "${TEST_GIT_REPO}/initial.txt"
git -C "$TEST_GIT_REPO" add -A
git -C "$TEST_GIT_REPO" commit --no-verify -q -m "initial commit"

run_auto_in_repo() {
    local command="$1"
    TEST_PAYLOAD_CWD="$TEST_GIT_REPO" jq -cn --arg command "$command" '{cwd:($ENV.TEST_PAYLOAD_CWD // ""),tool_name:"Bash",tool_input:{command:$command}}' \
        | env -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID \
            CLAUDE_CODE_KIT_STATE_HOME="$TMP_DIR/state" \
            CLAUDE_CODE_KIT_SESSION_ID="$SESSION_ID" \
            CLAUDE_CODE_KIT_SESSION_APPROVED_FILE="$SESSION_FILE" \
            CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
            bash -c "cd '$TEST_GIT_REPO' && bash '$AUTO_HOOK'"
}

run_file_tool_in_repo() {
    local tool_name="$1" file_path="$2"
    TEST_PAYLOAD_CWD="$TEST_GIT_REPO" jq -cn --arg tool_name "$tool_name" --arg file_path "$file_path" \
        '{cwd:($ENV.TEST_PAYLOAD_CWD // ""),tool_name:$tool_name,tool_input:{file_path:$file_path}}' \
        | env -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID \
            CLAUDE_CODE_KIT_STATE_HOME="$TMP_DIR/state" \
            CLAUDE_CODE_KIT_SESSION_ID="$SESSION_ID" \
            CLAUDE_CODE_KIT_SESSION_APPROVED_FILE="$SESSION_FILE" \
            CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
            bash -c "cd '$TEST_GIT_REPO' && bash '$AUTO_HOOK'"
}

run_apply_patch_in_repo() {
    jq -cn '{cwd:($ENV.TEST_PAYLOAD_CWD // ""),tool_name:"apply_patch",tool_input:{patch:"dummy"}}' \
        | env -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID \
            CLAUDE_CODE_KIT_STATE_HOME="$TMP_DIR/state" \
            CLAUDE_CODE_KIT_SESSION_ID="$SESSION_ID" \
            CLAUDE_CODE_KIT_SESSION_APPROVED_FILE="$SESSION_FILE" \
            CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
            bash -c "cd '$TEST_GIT_REPO' && bash '$AUTO_HOOK'"
}

# A reset moves the branch, so no shape of it is approved without a grant.
output=$(run_auto_in_repo "git reset --soft $(git -C "$TEST_GIT_REPO" rev-parse HEAD)")
assert_no_output "$output"

# On every kind of branch, approving a file operation must leave HEAD, the
# index and the working tree untouched, including existing staged files.
echo "staged" > "${TEST_GIT_REPO}/staged.txt"
git -C "$TEST_GIT_REPO" add staged.txt
echo "unstaged" >> "${TEST_GIT_REPO}/initial.txt"
echo "untracked" > "${TEST_GIT_REPO}/untracked.txt"
for state in feature main detached; do
    case "$state" in
        main) git -C "$TEST_GIT_REPO" switch -q -c main ;;
        detached) git -C "$TEST_GIT_REPO" switch -q --detach ;;
    esac
    head_before=$(git -C "$TEST_GIT_REPO" rev-parse HEAD)
    status_before=$(git -C "$TEST_GIT_REPO" status --porcelain)
    index_before=$(git -C "$TEST_GIT_REPO" write-tree)
    for action in Write Edit apply_patch rm rm-rf; do
        case "$action" in
            Write|Edit) output=$(run_file_tool_in_repo "$action" "${TEST_GIT_REPO}/initial.txt") ;;
            apply_patch) output=$(run_apply_patch_in_repo) ;;
            rm) output=$(run_auto_in_repo "rm -f ${TEST_GIT_REPO}/initial.txt") ;;
            rm-rf) output=$(run_auto_in_repo "rm -rf ${TEST_GIT_REPO}/subdir") ;;
        esac
        assert_json_decision "$output" "approve"
        [ "$(git -C "$TEST_GIT_REPO" rev-parse HEAD)" = "$head_before" ] || { printf 'Unexpected commit on %s for %s\n' "$state" "$action" >&2; exit 1; }
        [ "$(git -C "$TEST_GIT_REPO" status --porcelain)" = "$status_before" ] || { printf 'Unexpected status change on %s for %s\n' "$state" "$action" >&2; exit 1; }
        [ "$(git -C "$TEST_GIT_REPO" write-tree)" = "$index_before" ] || { printf 'Unexpected index change on %s for %s\n' "$state" "$action" >&2; exit 1; }
    done
done
git -C "$TEST_GIT_REPO" switch -q feature-test
git -C "$TEST_GIT_REPO" add -A
git -C "$TEST_GIT_REPO" commit --no-verify -q -m 'prepare file operation tests'

# Write on repo-internal path → approved
output=$(run_file_tool_in_repo "Write" "${TEST_GIT_REPO}/new.txt")
assert_json_decision "$output" "approve"

# Write outside repo → user_prompt
output=$(run_file_tool_in_repo "Write" "/tmp/outside.txt")
assert_no_output "$output"

# Edit on repo-internal path → approved
output=$(run_file_tool_in_repo "Edit" "${TEST_GIT_REPO}/initial.txt")
assert_json_decision "$output" "approve"

# Edit outside repo → user_prompt
output=$(run_file_tool_in_repo "Edit" "/tmp/outside.txt")
assert_no_output "$output"

# apply_patch inside repo → approved
output=$(run_apply_patch_in_repo)
assert_json_decision "$output" "approve"

# apply_patch outside any repo → user_prompt
output=$(jq -cn '{cwd:($ENV.TEST_PAYLOAD_CWD // ""),tool_name:"apply_patch",tool_input:{patch:"dummy"}}' \
    | env -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID \
        CLAUDE_CODE_KIT_STATE_HOME="$TMP_DIR/state" \
        CLAUDE_CODE_KIT_SESSION_ID="$SESSION_ID" \
        CLAUDE_CODE_KIT_SESSION_APPROVED_FILE="$SESSION_FILE" \
        CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
        bash -c "cd /tmp && bash '$AUTO_HOOK'")
assert_no_output "$output"

# rm -rf on system directory → blocked (static defense, unaffected by repo check)
output=$(run_auto_in_repo "rm -rf /usr")
assert_json_decision "$output" "block"

# rm -rf on repo root itself → NOT approved (would destroy the history)
output=$(run_auto_in_repo "rm -rf ${TEST_GIT_REPO}")
assert_no_output "$output"

# rm -rf with variable → NOT approved (ambiguous, falls to approval_safety)
output=$(run_auto_in_repo 'rm -rf $SOME_DIR')
assert_no_output "$output"

# rm -rf with multiple paths → NOT approved (ambiguous)
output=$(run_auto_in_repo "rm -rf ${TEST_GIT_REPO}/a ${TEST_GIT_REPO}/b")
assert_no_output "$output"

# --- rm [-f] <literal-path> auto-approval tests (issue #248) ---

# rm -f on the current session's own session-approved file → NOT approved.
# session-approved is a protected path (is_rm_protected_path): it is a
# security-control state file, not disposable/recoverable data, so deleting
# it must always fall through to a real human confirmation prompt rather
# than being silently auto-approved (this is what let an agent bypass the
# Write scope-expansion guard by rm-ing the file and rewriting it as if
# fresh — see issue #250).
output=$(run_auto_in_repo "rm -f ${SESSION_FILE}")
assert_no_output "$output"

# bare rm (no -f) on the session-approved file → also NOT approved
output=$(run_auto_in_repo "rm ${SESSION_FILE}")
assert_no_output "$output"

# rm -f on repo root itself → NOT approved (would destroy the history)
output=$(run_auto_in_repo "rm -f ${TEST_GIT_REPO}")
assert_no_output "$output"

# rm -f on a .git-internal path → NOT approved
output=$(run_auto_in_repo "rm -f ${TEST_GIT_REPO}/.git/config")
assert_no_output "$output"

# rm -f on a path that is neither the session-approved file nor in-repo → NOT approved
output=$(run_auto_in_repo "rm -f /tmp/unrelated-outside-path.txt")
assert_no_output "$output"

# rm -f with a variable reference instead of a literal path → NOT approved
output=$(run_auto_in_repo 'rm -f $SOME_VAR')
assert_no_output "$output"

# rm -f with the session-approved path plus an extra token → NOT approved
output=$(run_auto_in_repo "rm -f ${SESSION_FILE} extra")
assert_no_output "$output"

# rm -f with a glob instead of a literal path → NOT approved
output=$(run_auto_in_repo "rm -f ${TEST_GIT_REPO}/*.txt")
assert_no_output "$output"

# rm -rf (recursive) on the session-approved file → NOT approved by the
# literal-path branch (only plain rm/-f is in scope; -rf stays on the
# separate working-repo-only rule, which this path doesn't match)
output=$(run_auto_in_repo "rm -rf ${SESSION_FILE}")
assert_no_output "$output"

# --- git commit is judged by the branch it goes to (issue #727) ---
COMMIT_ROOT="${TMP_DIR}/commit-repos"
mkdir -p "${COMMIT_ROOT}/plain/sub"
for branch in main feature detached; do
    git init -q -b "$branch" "${COMMIT_ROOT}/${branch}"
    git -C "${COMMIT_ROOT}/${branch}" -c user.email=ci-test-noreply -c user.name=Test commit --allow-empty --no-verify -q -m init
    echo x > "${COMMIT_ROOT}/${branch}/file.txt"
done
git -C "${COMMIT_ROOT}/detached" switch -q --detach
git -C "${COMMIT_ROOT}/feature" branch main
git -C "${COMMIT_ROOT}/main" branch existing
mkdir "${COMMIT_ROOT}/main/sub" "${COMMIT_ROOT}/feature/sub"
# A second worktree of the feature repository, and a repository whose tag main hides the short branch name.
git -C "${COMMIT_ROOT}/feature" worktree add -q -b linked "${COMMIT_ROOT}/linked"
git clone -q "${COMMIT_ROOT}/main" "${COMMIT_ROOT}/tagged"
git -C "${COMMIT_ROOT}/tagged" tag main
NO_GRANT="${COMMIT_ROOT}/no-grant"
GIT_GRANT="${COMMIT_ROOT}/git-grant"
printf 'tool:git_write\n' > "$GIT_GRANT"
mark_verified "$GIT_GRANT"

# <expected: block|approve|prompt> <start directory below COMMIT_ROOT> <session file> <command>
expect_commit() {
    local expected="$1" dir="$2" grant="$3" command="$4" output actual guard_expected=""
    output=$(TEST_PAYLOAD_CWD="${COMMIT_ROOT}/${dir}" SESSION_FILE="$grant" run_auto "$command")
    actual=$(printf '%s' "${output:-{\}}" | jq -r '.decision // "prompt"')
    if [ "$actual" != "$expected" ]; then
        printf 'Expected %s in %s, got %s: %s\n' "$expected" "$dir" "$actual" "$command" >&2
        exit 1
    fi
    # The guard hook only blocks; it must agree on exactly the commands that go to main.
    [ "$expected" != block ] || guard_expected=block
    output=$(TEST_PAYLOAD_CWD="${COMMIT_ROOT}/${dir}" run_guard "$command")
    actual=$(printf '%s' "${output:-{\}}" | jq -r '.decision // ""')
    if [ "$actual" != "$guard_expected" ]; then
        printf 'Expected guard decision "%s" in %s, got "%s": %s\n' "$guard_expected" "$dir" "$actual" "$command" >&2
        exit 1
    fi
}

expect_commit block main "$NO_GRANT" 'git commit -m "feat: x"'
expect_commit block main "$GIT_GRANT" 'git commit -m "feat: x"'
expect_commit block main "$GIT_GRANT" 'git commit --amend --no-edit'
expect_commit block main "$GIT_GRANT" 'git -c user.name=x commit -a -F -'
expect_commit block main "$GIT_GRANT" 'git add file.txt && git commit -m "feat: x"'
expect_commit block main "$NO_GRANT" $'git commit -m "$(cat <<\'EOF\'\nfix: don\'t\nEOF\n)"'
expect_commit approve feature "$NO_GRANT" 'git commit -m "feat: x"'
expect_commit approve feature "$NO_GRANT" 'git add file.txt && git commit -m "feat: x"'

expect_commit approve feature "$GIT_GRANT" 'git commit --amend --no-edit'
expect_commit block tagged "$NO_GRANT" 'git commit -m "feat: x"'
expect_commit block tagged "$GIT_GRANT" 'git commit -m "feat: x"'

# Without a known branch there is no automatic approval, not even with a grant, and no block either.
for grant in "$NO_GRANT" "$GIT_GRANT"; do
    expect_commit prompt detached "$grant" 'git commit -m "feat: x"'
    expect_commit prompt detached "$grant" 'git add file.txt && git commit -m "feat: x"'
    expect_commit prompt plain "$grant" 'git commit -m "feat: x"'
    expect_commit prompt missing "$grant" 'git commit -m "feat: x"'
    expect_commit prompt feature "$grant" "cd ${COMMIT_ROOT}/detached && git commit -m \"feat: x\""
    expect_commit prompt feature "$grant" "git -C ${COMMIT_ROOT}/detached commit -m \"feat: x\""
    expect_commit prompt main "$grant" 'cd "$SOMEWHERE" && git commit -m "feat: x"'
    expect_commit prompt feature "$grant" "cd ${COMMIT_ROOT}/plain && git commit -m \"feat: x\""
    expect_commit prompt feature "$grant" "git -C ${COMMIT_ROOT}/missing commit -m \"feat: x\""
    expect_commit prompt feature "$grant" 'git switch --detach && git commit -m "feat: x"'
    expect_commit prompt feature "$grant" 'git checkout --detach && git switch feature && git checkout - && git commit -m "feat: x"'
done

# The branch and directory at the time of the commit count, not those at the start.
expect_commit block feature "$GIT_GRANT" "git -C ${COMMIT_ROOT}/main commit -m \"feat: x\""
expect_commit block feature "$GIT_GRANT" "cd ${COMMIT_ROOT}/main && git commit -m \"feat: x\""
expect_commit block feature "$GIT_GRANT" 'cd ../main && git commit -m "feat: x"'
expect_commit block feature "$GIT_GRANT" 'git switch main && git commit -m "feat: x"'
expect_commit block feature "$GIT_GRANT" 'git checkout main && git commit -m "feat: x"'
expect_commit approve main "$NO_GRANT" "git -C ${COMMIT_ROOT}/feature commit -m \"feat: x\""
expect_commit approve main "$GIT_GRANT" 'git switch -c new && git commit -m "feat: x"'
expect_commit approve main "$GIT_GRANT" 'git checkout -b new && git commit -m "feat: x"'
expect_commit approve main "$GIT_GRANT" 'git checkout existing && git commit -m "feat: x"'
expect_commit block main "$GIT_GRANT" 'git checkout file.txt && git commit -m "feat: x"'
expect_commit block main "$GIT_GRANT" 'git checkout -- existing && git commit -m "feat: x"'

# A switch counts only if git would really change the branch; anything else stays on the current one.
# `switched` has a tracked file deleted from the working tree, the previous branch `existing` and a
# branch `remote-only` that exists only in origin; `back` is on `existing` and came from main.
git init -q -b main "${COMMIT_ROOT}/origin"
printf 'x\n' > "${COMMIT_ROOT}/origin/deleted.txt"
git -C "${COMMIT_ROOT}/origin" add deleted.txt
git -C "${COMMIT_ROOT}/origin" -c user.email=ci-test-noreply -c user.name=Test commit --no-verify -q -m init
git -C "${COMMIT_ROOT}/origin" branch remote-only
for dir in switched back; do
    git clone -q "${COMMIT_ROOT}/origin" "${COMMIT_ROOT}/${dir}"
    git -C "${COMMIT_ROOT}/${dir}" switch -q -c existing
done
git -C "${COMMIT_ROOT}/switched" switch -q main
rm "${COMMIT_ROOT}/switched/deleted.txt" "${COMMIT_ROOT}/back/deleted.txt"

expect_commit_after_switch() {
    local grant="$1" operand
    for operand in HEAD @ '-q HEAD' deleted.txt no-such-name '-b existing' '--orphan existing' \
        '-p existing' 'HEAD deleted.txt' '-- deleted.txt' '-t origin/existing'; do
        expect_commit block switched "$grant" "git checkout ${operand} && git commit -m \"feat: x\""
    done
    for operand in HEAD no-such-name origin/remote-only '-c existing'; do
        expect_commit block switched "$grant" "git switch ${operand}; git commit -m \"feat: x\""
    done
    for operand in - '"@{-1}"' 'main --' '--conflict merge main' -Bmain; do
        expect_commit block back "$grant" "git checkout ${operand} && git commit -m \"feat: x\""
    done
    expect_commit block back "$grant" 'git switch -- main && git commit -m "feat: x"'
    expect_commit block switched "$grant" 'git switch existing && git switch - && git commit -m "feat: x"'
    expect_commit block switched "$grant" 'git checkout --detach; git switch main; git switch -; git commit -m "feat: x"'
    # These leave every branch, so the commit needs a prompt.
    for operand in '--detach HEAD' '-d' 'HEAD~0' origin/remote-only refs/heads/main '"$BRANCH"'; do
        expect_commit prompt switched "$grant" "git checkout ${operand} && git commit -m \"feat: x\""
    done
    expect_commit prompt detached "$grant" 'git checkout HEAD && git commit -m "feat: x"'
    expect_commit prompt back "$grant" 'git checkout "$BRANCH" && git commit -m "feat: x"'
}
expect_commit_after_switch "$NO_GRANT" &
no_grant_pid=$!
expect_commit_after_switch "$GIT_GRANT"
wait "$no_grant_pid"
# Without a grant, the checkout itself is what needs the prompt.
expect_commit prompt back "$NO_GRANT" 'git checkout HEAD && git commit -m "feat: x"'
for operand in HEAD deleted.txt no-such-name; do
    expect_commit approve back "$GIT_GRANT" "git checkout ${operand} && git commit -m \"feat: x\""
done
for operand in - existing remote-only '-t origin/remote-only' -bnew '--orphan new' '-B existing'; do
    expect_commit approve switched "$GIT_GRANT" "git checkout ${operand} && git commit -m \"feat: x\""
done
# A directory change inside a subshell ends with it; a branch switch does not.
expect_commit block main "$GIT_GRANT" "(cd ${COMMIT_ROOT}/feature && git status); git commit -m \"feat: x\""
expect_commit block feature "$GIT_GRANT" '(git switch main) && git commit -m "feat: x"'
expect_commit block feature "$GIT_GRANT" '(cd sub && git switch main); git commit -m "feat: x"'
# A switch applies to the whole worktree, whatever directory the commit starts from.
expect_commit block feature "$GIT_GRANT" 'git switch main && cd sub && git commit -m "feat: x"'
expect_commit block feature "$GIT_GRANT" 'cd sub && git switch main && cd .. && git commit -m "feat: x"'
expect_commit block feature "$GIT_GRANT" 'git switch main && git -C sub commit -m "feat: x"'
expect_commit block feature "$GIT_GRANT" 'git switch main && (cd sub && git commit -m "feat: x")'
expect_commit approve main "$GIT_GRANT" 'git switch -c new && git -C sub commit -m "feat: x"'
# Other worktrees and repositories keep their own branch.
expect_commit approve linked "$GIT_GRANT" "git -C ${COMMIT_ROOT}/feature switch main && git commit -m \"feat: x\""
expect_commit block linked "$GIT_GRANT" "git switch -c new && git -C ${COMMIT_ROOT}/main commit -m \"feat: x\""
expect_commit block linked "$GIT_GRANT" "git -C ${COMMIT_ROOT}/feature switch main && git switch -c new && git -C ${COMMIT_ROOT}/feature/sub commit -m \"feat: x\""

# Text that mentions a commit is not one.
expect_commit approve main "$NO_GRANT" 'echo "git commit -m x"'
expect_commit approve main "$NO_GRANT" 'git log --grep "git commit"'
expect_commit prompt main "$NO_GRANT" $'gh issue comment 1 --body-file - <<\'EOF\'\ngit commit -m "x"\nEOF'

# --- Multibyte log line regression test ---
# log_decision() no longer truncates (issue #280): a multibyte Bash command
# must still produce a valid UTF-8, grep-matchable log line end to end.
multibyte_command="git reset --hard AB$(printf 'あ%.0s' $(seq 1 5))"
output=$(jq -cn --arg command "$multibyte_command" '{cwd:($ENV.TEST_PAYLOAD_CWD // ""),tool_name:"Bash",tool_input:{command:$command}}' \
    | env -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID \
        CLAUDE_CODE_KIT_STATE_HOME="$TMP_DIR/state" \
        CLAUDE_CODE_KIT_SESSION_ID="$SESSION_ID" \
        CLAUDE_CODE_KIT_SESSION_APPROVED_FILE="$SESSION_FILE" \
        CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
        bash "$AUTO_HOOK")
assert_json_decision "$output" "block"

multibyte_log_line=$(tail -n 1 "$LOG_FILE")
if ! printf '%s' "$multibyte_log_line" | grep -qE 'result=blocked[[:space:]]+tool=Bash'; then
    printf 'Multibyte log line not grep-matchable: %s\n' "$multibyte_log_line" >&2
    exit 1
fi
if ! printf '%s' "$multibyte_log_line" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1; then
    printf 'Multibyte log line contains invalid UTF-8: %s\n' "$multibyte_log_line" >&2
    exit 1
fi
if ! printf '%s' "$multibyte_log_line" | grep -qF "$multibyte_command"; then
    printf 'Multibyte log line does not retain the full command: %s\n' "$multibyte_log_line" >&2
    exit 1
fi

# --- Concurrent-session isolation regression test (issue #210) ---
# Before the fix, both the hook and commands/*.md derived SESSION_ID by reading
# one shared, unscoped ${STATE_ROOT}/current-session-approved-path file, so
# whichever session's hook ran last "won" that file and a concurrent session's
# later read could resolve the wrong session's path. The fix derives SESSION_ID
# directly from $CLAUDE_CODE_SESSION_ID (mirroring what commands/*.md now do)
# instead of reading any shared file, so this collision must no longer be
# reproducible, and the shared pointer file must never be written at all.
CONCURRENT_STATE_ROOT="${TMP_DIR}/state-concurrent"
SESSION_A_ID="session-A-fixed"
SESSION_B_ID="session-B-fixed"
SESSION_A_APPROVED="${CONCURRENT_STATE_ROOT}/sessions/${SESSION_A_ID}/${REPO_KEY}/session-approved"
SESSION_B_APPROVED="${CONCURRENT_STATE_ROOT}/sessions/${SESSION_B_ID}/${REPO_KEY}/session-approved"

run_auto_write_as() {
    local id="$1" file_path="$2" content="$3"
    jq -cn --arg file_path "$file_path" --arg content "$content" \
        '{cwd:($ENV.TEST_PAYLOAD_CWD // ""),tool_name:"Write",tool_input:{file_path:$file_path,content:$content}}' \
        | env -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID \
            -u CLAUDE_CODE_KIT_SESSION_ID -u CLAUDE_CODE_KIT_SESSION_APPROVED_FILE \
            CLAUDE_CODE_SESSION_ID="$id" \
            CLAUDE_CODE_KIT_STATE_HOME="$CONCURRENT_STATE_ROOT" \
            CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
            bash "$AUTO_HOOK"
}

# Interleave A's hook firing, then B's, then A's again — this ordering is
# exactly when the removed shared pointer file used to get overwritten by B
# and mislead a subsequent read done on behalf of A.
# Note: the hook only emits an approval decision, it never performs the Write
# itself (the real Write tool would do that after receiving "approve"), so
# these checks assert on the decision only, not on-disk file state.
output=$(run_auto_write_as "$SESSION_A_ID" "$SESSION_A_APPROVED" "tool:git_write")
assert_json_decision "$output" "approve"
output=$(run_auto_write_as "$SESSION_B_ID" "$SESSION_B_APPROVED" "tool:git_write")
assert_json_decision "$output" "approve"
output=$(run_auto_write_as "$SESSION_A_ID" "$SESSION_A_APPROVED" "tool:git_write")
assert_json_decision "$output" "approve"

# Session A must never be auto-approved to write into session B's file (proves
# the two sessions resolve to genuinely different, non-colliding paths).
cross_output=$(run_auto_write_as "$SESSION_A_ID" "$SESSION_B_APPROVED" "tool:git_write")
if [ -n "$cross_output" ]; then
    cross_decision=$(printf '%s' "$cross_output" | jq -r '.decision // empty')
    if [ "$cross_decision" = "approve" ] || [ "$cross_decision" = "allow" ]; then
        printf 'session A was auto-approved to write into session B session-approved file\n' >&2
        exit 1
    fi
fi

# The removed global pointer file must never be recreated by the hook.
if [ -e "${CONCURRENT_STATE_ROOT}/current-session-approved-path" ]; then
    printf 'current-session-approved-path was recreated; the shared pointer file must stay removed\n' >&2
    exit 1
fi

# Absolute-path invocations of already-allowlisted commands under a fixed set
# of known-safe system directories (issue #237 decision, implemented in #244)
# must auto-approve identically to their bare-name equivalents.
run_parallel_group "approve" \
    '/usr/bin/git status' \
    '/usr/bin/git -C /tmp status --porcelain' \
    '/bin/nl README.md' \
    '/usr/local/bin/rg -n foo README.md' \
    '/usr/bin/git add README.md' \
    '/usr/bin/git commit -m "docs: sync documentation"' \
    '/usr/bin/git fetch origin'

# Absolute paths outside the recognized system directories — in particular
# agent-writable locations — must NOT be normalized away: a binary planted at
# such a path bypasses PATH resolution and must not be misclassified as the
# trusted bare command.
for command in \
    '/tmp/evil/git status' \
    '/opt/attacker-controlled/nl README.md' \
    './git status'; do
    output=$(run_auto "$command")
    assert_no_output "$output"
done

# --- Heredoc-aware auto-approve masking regression test (issue #246) ---
# Before the fix, split_shell_segments split a heredoc body on every embedded
# newline, so free-form PR/issue body text (used by commands/git-pr.md,
# new-issue.md, and triage-issues.md via `... --body-file - <<'EOF' ... EOF`)
# never matched any allow-shape and the whole command fell through to a user
# prompt even when tool:gh_pr_write was already approved for the session.
# _mask_quoted_heredoc_bodies collapses a quoted-delimiter heredoc body to a
# single inert placeholder before write-redirect detection, the destructive
# command guard, and split_shell_segments run.

output=$(run_auto $'gh pr create --title "feat: add x" --body-file - <<\'EOF\'\n## Summary\n- did a thing\n- did another thing\n\nEOF')
assert_json_decision "$output" "approve"

# Body content that would otherwise trip other scanners (write-redirect '>',
# the destructive-command guard) must not matter once it is inside a
# quoted-delimiter heredoc body -- it is inert data, never parsed as shell
# syntax by bash.
output=$(run_auto $'gh pr create --title "feat: add x" --body-file - <<\'EOF\'\nscore > 100, before -> after\nrm -rf /\nEOF')
assert_json_decision "$output" "approve"

# A double-quoted delimiter disables body expansion identically to a
# single-quoted one.
output=$(run_auto $'gh pr create --title "feat: add x" --body-file - <<"EOF"\n## Summary\n- did a thing\nEOF')
assert_json_decision "$output" "approve"

# A dangerous operation BEFORE the heredoc operator (outside the masked
# body) must still be blocked -- masking only ever touches the body itself.
output=$(run_auto $'git push --force <<\'EOF\'\nsome note\nEOF')
assert_json_decision "$output" "block"

# Masking must not bypass the session-approval gate itself: the same
# heredoc command with no tool:gh_pr_write approved must still fall through
# to a user prompt.
output=$(run_auto_without_session $'gh pr create --title "feat: add x" --body-file - <<\'EOF\'\n## Summary\n- did a thing\nEOF')
assert_no_output "$output"

# Unquoted-delimiter heredocs ARE subject to bash expansion inside the body,
# so they are deliberately left unmasked (known limitation, not a
# regression) and continue to fall through to a user prompt.
output=$(run_auto $'gh pr create --title "feat: add x" --body-file - <<EOF\n## Summary\n- did a thing\nEOF')
assert_no_output "$output"

# --- Heredoc nested inside a quoted $(...) (issue #257 / #258) ---
# Before this fix, _mask_quoted_heredoc_bodies had no $(...)-nesting
# awareness, so a heredoc opened inside a double-quoted $(...) (the shape
# this repo's own commit convention uses for multi-line messages) was never
# recognized: its literal body newlines survived into split_shell_segments,
# fragmenting the command into pieces that matched no allow-shape. The
# unconditional free-pass shape for `git commit -m "..."` already covers
# this once the subshell reduces to `-m "__SUBSHELL_SAFE__"`, so no
# tool:git_write session grant is needed here.
output=$(run_auto $'git commit -m "$(cat <<\'EOF\'\nSome commit message here.\n\nCo-Authored-By: Claude Sonnet 5 <noreply@anthropic.com>\nEOF\n)"')
assert_json_decision "$output" "approve"

# A heredoc body containing characters that would desync a non-heredoc-aware
# quote/paren tracker (an apostrophe, unbalanced-looking parens) must not
# break $(...) span detection now that _find_top_level_subshell_spans skips
# heredoc bodies from its own tracking (issue #257).
output=$(run_auto $'git commit -m "$(cat <<\'EOF\'\nFix the thing that wasn\x27t working (#123).\nEOF\n)"')
assert_json_decision "$output" "approve"

# An unquoted-delimiter heredoc nested inside a quoted $(...) is left
# unrecognized, matching the existing top-level unquoted-delimiter behavior
# (known limitation, not a regression) -- falls through to a user prompt.
output=$(run_auto $'git commit -m "$(cat <<EOF\nSome message\nEOF\n)"')
assert_no_output "$output"

# Masking a heredoc nested inside a quoted $(...) must not create a blanket
# bypass for content that follows the heredoc terminator within the same
# $(...): a destructive command placed there is still recursively validated
# (via _subshells_are_safe on the unmasked remainder) and rejected.
output=$(run_auto $'git commit -m "$(cat <<\'EOF\'\nmessage\nEOF\n; rm -rf /)"')
assert_no_output "$output"

# --- session-approved Write-handler state transitions (issue #261) ---
# commands/work.md's G-0 used to write an empty string to session-approved
# unconditionally before every /work invocation. That converted an absent
# file (the normal case once hooks/cleanup-session.sh's Stop hook has
# deleted it) into an existing-but-empty file, and the hook's initial-write
# free pass only applies while the file is absent -- so the very next real
# write (task.md Step 2's actual approved content) was diffed
# against that empty baseline and every line was flagged as scope expansion,
# deterministically blocking Step 2 on every /work run. G-0 no longer
# performs that write; these tests characterize the Write handler states
# that fix now relies on (and the states it deliberately still blocks).
SESSION_262_STATE_ROOT="${TMP_DIR}/state-262"
SESSION_262_ID="session-262-fixed"
SESSION_262_APPROVED="${SESSION_262_STATE_ROOT}/sessions/${SESSION_262_ID}/${REPO_KEY}/session-approved"

run_auto_write_262() {
    local content="$1"
    jq -cn --arg file_path "$SESSION_262_APPROVED" --arg content "$content" \
        '{cwd:($ENV.TEST_PAYLOAD_CWD // ""),tool_name:"Write",tool_input:{file_path:$file_path,content:$content}}' \
        | env -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID \
            -u CLAUDE_CODE_KIT_SESSION_ID -u CLAUDE_CODE_KIT_SESSION_APPROVED_FILE \
            CLAUDE_CODE_SESSION_ID="$SESSION_262_ID" \
            CLAUDE_CODE_KIT_STATE_HOME="$SESSION_262_STATE_ROOT" \
            CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
            bash "$AUTO_HOOK"
}

# Absent file + a real (non-empty) approval write, exactly what task.md
# Step 2 does now that G-0 no longer writes first -- must be
# approved as an initial write, with no confirmation prompt.
output=$(run_auto_write_262 $'tool:git_write\nfile:/abs/path/to/file.md')
assert_json_decision "$output" "approve"

# Fresh session: writing empty content over an absent file (what G-0 used to
# do) is still approved -- shrinking to nothing is never scope expansion.
# This is not exercised by commands/*.md anymore, but the hook itself is
# intentionally unchanged (see issue #261 assessment), so pin the behavior.
SESSION_262B_ID="session-262b-fixed"
SESSION_262B_APPROVED="${SESSION_262_STATE_ROOT}/sessions/${SESSION_262B_ID}/${REPO_KEY}/session-approved"
run_auto_write_262b() {
    local content="$1"
    jq -cn --arg file_path "$SESSION_262B_APPROVED" --arg content "$content" \
        '{cwd:($ENV.TEST_PAYLOAD_CWD // ""),tool_name:"Write",tool_input:{file_path:$file_path,content:$content}}' \
        | env -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID \
            -u CLAUDE_CODE_KIT_SESSION_ID -u CLAUDE_CODE_KIT_SESSION_APPROVED_FILE \
            CLAUDE_CODE_SESSION_ID="$SESSION_262B_ID" \
            CLAUDE_CODE_KIT_STATE_HOME="$SESSION_262_STATE_ROOT" \
            CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
            bash "$AUTO_HOOK"
}
output=$(run_auto_write_262b '')
assert_json_decision "$output" "approve"

# ... but once that empty content has actually been written (file now exists
# with empty content, mirroring G-0's old behavior), the next real-content
# write is still blocked as scope expansion against the empty baseline. This
# is the collision issue #261 identified and the reason G-0 stopped writing
# first, rather than a hook fix -- the hook's scope-expansion guard is
# deliberately left unchanged.
mkdir -p "$(dirname "$SESSION_262B_APPROVED")"
printf '' > "$SESSION_262B_APPROVED"
mark_verified "$SESSION_262B_APPROVED"
output=$(run_auto_write_262b $'tool:git_write\nfile:/abs/path/to/file.md')
assert_json_decision "$output" "block"

# --- --explain diagnostic mode (issue #283) ---
# Debug-only entry point: reachable only via an explicit --explain argv
# argument, never through the normal PreToolUse JSON-stdin path exercised by
# run_auto above. These tests pin its output format and confirm it reuses
# the real decision-path helpers (is_safe_<name>_command, check_session_approved)
# rather than a separate, potentially-drifting implementation.
EXPLAIN_SESSION_ID="test-explain-session"
EXPLAIN_SESSION_FILE="${TMP_DIR}/explain-session-approved"

run_auto_explain() {
    local command="$1"
    env -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID \
        CLAUDE_CODE_KIT_STATE_HOME="$TMP_DIR/state" \
        CLAUDE_CODE_KIT_SESSION_ID="$EXPLAIN_SESSION_ID" \
        CLAUDE_CODE_KIT_SESSION_APPROVED_FILE="$EXPLAIN_SESSION_FILE" \
        CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
        bash "$AUTO_HOOK" --explain "$command" < /dev/null
}

assert_contains() {
    local output="$1" needle="$2"
    if ! printf '%s' "$output" | grep -qF "$needle"; then
        printf 'Expected output to contain %q\nOutput: %s\n' "$needle" "$output" >&2
        exit 1
    fi
}

# Never reads stdin: --explain must not block waiting on it, and must not go
# through the PreToolUse JSON protocol at all (no {"decision": ...} output).
output=$(run_auto_explain 'cat foo.txt')
assert_contains "$output" 'matched: is_safe_unix_read_tool_command'
assert_contains "$output" 'verdict: approve'
if printf '%s' "$output" | jq -e . >/dev/null 2>&1; then
    printf 'Expected --explain output to be plain text, not JSON\nOutput: %s\n' "$output" >&2
    exit 1
fi

# No named allow-shape matches (sed -i) and no session-approved file: reports
# the opaque "none matched" case and the absent-file state explicitly.
output=$(run_auto_explain 'sed -i s/x/y/ f')
assert_contains "$output" 'none of the'
assert_contains "$output" 'named allow-shape checks'
assert_contains "$output" "session-approved: no file at ${EXPLAIN_SESSION_FILE}"
assert_contains "$output" 'verdict: user_prompt'

# Destructive guard short-circuits before segmentation.
output=$(run_auto_explain 'git push --force')
assert_contains "$output" 'verdict: block'

# A commit is reported by the branch it goes to.
output=$(run_auto_explain "git -C ${COMMIT_ROOT}/main commit -m \"feat: x\"")
assert_contains "$output" 'verdict: block (git commit on main)'
output=$(run_auto_explain "git -C ${COMMIT_ROOT}/feature commit -m \"feat: x\"")
assert_contains "$output" 'verdict: approve'
output=$(run_auto_explain "git -C ${COMMIT_ROOT}/detached commit -m \"feat: x\"")
assert_contains "$output" 'verdict: user_prompt'

# usage message when no command is given.
output=$(run_auto_explain '')
assert_contains "$output" 'usage:'

mkdir -p "$(dirname "$EXPLAIN_SESSION_FILE")"
printf 'tool:git_write\n' > "$EXPLAIN_SESSION_FILE"
mark_verified "$EXPLAIN_SESSION_FILE"

# Whole-command session-approved fast path: single segment, category covers it.
output=$(run_auto_explain 'git checkout foo')
assert_contains "$output" 'session-approved fast path'
assert_contains "$output" 'verdict: approve'

# The grant covers a commit only when its branch is known.
output=$(run_auto_explain "git -C ${COMMIT_ROOT}/feature commit -m \"feat: x\"")
assert_contains "$output" 'session-approved fast path'
output=$(run_auto_explain "git -C ${COMMIT_ROOT}/detached commit -m \"feat: x\"")
assert_contains "$output" 'commit branch: unknown'
assert_contains "$output" 'verdict: user_prompt'
output=$(run_auto_explain "git -C ${COMMIT_ROOT}/tagged commit -m \"feat: x\"")
assert_contains "$output" 'verdict: block (git commit on main)'

# Compound command where the fast path does NOT apply (git status is not a
# tool:git_write category shape), but each segment is independently safe:
# one via a named allow-shape function, the other via check_session_approved.
# Exercises both match paths inside _explain_segment in one command.
output=$(run_auto_explain 'git status && git checkout foo')
assert_contains "$output" 'matched: is_safe_git_read_command'
assert_contains "$output" 'matched: check_session_approved'
assert_contains "$output" 'verdict: approve (every segment matched'

rm -f "$EXPLAIN_SESSION_FILE"

# --- Per-repository session state (issue #515) ---
# session-approved lives at sessions/<sid>/<repo-key>/session-approved. The hook
# resolves the repo from the payload cwd; outside a repo it must not consult
# any session state and falls back to the confirmation prompt.
REPO_STATE_ROOT="${TMP_DIR}/state-515"
REPO_SID="session-515-fixed"
OTHER_REPO="${TMP_DIR}/other-work-repo"
NOT_A_REPO="${TMP_DIR}/not-a-repo"
mkdir -p "$OTHER_REPO" "$NOT_A_REPO"
git -C "$OTHER_REPO" init -q
OTHER_REPO_KEY="$(repo_key_resolve "$OTHER_REPO")"
if [ "$OTHER_REPO_KEY" = "$REPO_KEY" ]; then
    printf 'Expected distinct repo keys for two repositories\n' >&2
    exit 1
fi
REPO_SESSION_FILE="${REPO_STATE_ROOT}/sessions/${REPO_SID}/${REPO_KEY}/session-approved"
mkdir -p "$(dirname "$REPO_SESSION_FILE")"
printf '%s\n' 'tool:git_write' > "$REPO_SESSION_FILE"
mark_verified "$REPO_SESSION_FILE"

run_auto_repo_state() {
    local cwd="$1" command="$2"
    jq -cn --arg command "$command" --arg cwd "$cwd" '{cwd:$cwd,tool_name:"Bash",tool_input:{command:$command}}' \
        | env -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID \
            -u CLAUDE_CODE_KIT_SESSION_APPROVED_FILE -u CLAUDE_CODE_KIT_SESSION_DIR \
            CLAUDE_CODE_KIT_STATE_HOME="$REPO_STATE_ROOT" \
            CLAUDE_CODE_KIT_SESSION_ID="$REPO_SID" \
            CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
            bash "$AUTO_HOOK"
}

output=$(run_auto_repo_state "$WORK_REPO" 'git checkout -b feat/session-scoped')
assert_json_decision "$output" "approve"

# same session, different repository -> its own (absent) session-approved
output=$(run_auto_repo_state "$OTHER_REPO" 'git checkout -b feat/session-scoped')
assert_no_output "$output"

# cwd outside any repository -> fallback prompt, session state not consulted
output=$(run_auto_repo_state "$NOT_A_REPO" 'git checkout -b feat/session-scoped')
assert_no_output "$output"

# missing cwd in the payload -> fallback prompt
output=$(jq -cn '{tool_name:"Bash",tool_input:{command:"git checkout -b feat/session-scoped"}}' \
    | env -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID \
        -u CLAUDE_CODE_KIT_SESSION_APPROVED_FILE -u CLAUDE_CODE_KIT_SESSION_DIR \
        CLAUDE_CODE_KIT_STATE_HOME="$REPO_STATE_ROOT" \
        CLAUDE_CODE_KIT_SESSION_ID="$REPO_SID" \
        bash "$AUTO_HOOK")
assert_no_output "$output"

# session tmp dir is per repo too: approved under the repo's own key only
output=$(jq -cn --arg p "${TMP_ROOT}/${REPO_SID}/${REPO_KEY}/x.txt" --arg cwd "$WORK_REPO" \
    '{cwd:$cwd,tool_name:"Write",tool_input:{file_path:$p,content:"x"}}' \
    | env -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID \
        -u CLAUDE_CODE_KIT_SESSION_APPROVED_FILE -u CLAUDE_CODE_KIT_SESSION_DIR \
        CLAUDE_CODE_KIT_STATE_HOME="$REPO_STATE_ROOT" CLAUDE_CODE_KIT_SESSION_ID="$REPO_SID" \
        CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" bash "$AUTO_HOOK")
assert_json_decision "$output" "approve"
output=$(jq -cn --arg p "${TMP_ROOT}/${REPO_SID}/${REPO_KEY}/x.txt" --arg cwd "$OTHER_REPO" \
    '{cwd:$cwd,tool_name:"Write",tool_input:{file_path:$p,content:"x"}}' \
    | env -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID \
        -u CLAUDE_CODE_KIT_SESSION_APPROVED_FILE -u CLAUDE_CODE_KIT_SESSION_DIR \
        CLAUDE_CODE_KIT_STATE_HOME="$REPO_STATE_ROOT" CLAUDE_CODE_KIT_SESSION_ID="$REPO_SID" \
        CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" bash "$AUTO_HOOK")
assert_no_output "$output"
output=$(jq -cn --arg p "${TMP_ROOT}/${REPO_SID}/${REPO_KEY}/x.txt" --arg cwd "$NOT_A_REPO" \
    '{cwd:$cwd,tool_name:"Write",tool_input:{file_path:$p,content:"x"}}' \
    | env -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID \
        -u CLAUDE_CODE_KIT_SESSION_APPROVED_FILE -u CLAUDE_CODE_KIT_SESSION_DIR \
        CLAUDE_CODE_KIT_STATE_HOME="$REPO_STATE_ROOT" CLAUDE_CODE_KIT_SESSION_ID="$REPO_SID" \
        CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" bash "$AUTO_HOOK")
assert_no_output "$output"

# A linked worktree uses the approval of the main checkout only while the session's work-dir.txt names it (issue #759).
APPROVED_WT="${TMP_DIR}/approved-worktree"
UNRELATED_WT="${TMP_DIR}/unrelated-worktree"
git -C "$WORK_REPO" -c user.name=t -c user.email=test-fixture.invalid commit -q --allow-empty -m init
git -C "$WORK_REPO" worktree add -q --detach "$APPROVED_WT"
git -C "$WORK_REPO" worktree add -q --detach "$UNRELATED_WT"
WORK_DIR_RECORD="${TMP_ROOT}/${REPO_SID}/${REPO_KEY}/work-dir.txt"
mkdir -p "$(dirname "$WORK_DIR_RECORD")"
output=$(run_auto_repo_state "$APPROVED_WT" 'git checkout -b feat/session-scoped')
assert_no_output "$output"
printf '%s\n' "$APPROVED_WT" > "$WORK_DIR_RECORD"
output=$(run_auto_repo_state "$APPROVED_WT" 'git checkout -b feat/session-scoped')
assert_json_decision "$output" "approve"
output=$(run_auto_repo_state "$UNRELATED_WT" 'git checkout -b feat/session-scoped')
assert_no_output "$output"
rm -f "$WORK_DIR_RECORD"

# cleanup removes the whole session state (all repos); tmp is left alone (#169), leaving other sessions alone
mkdir -p "${REPO_STATE_ROOT}/sessions/${REPO_SID}/${OTHER_REPO_KEY}" \
    "${TMP_ROOT}/${REPO_SID}/${REPO_KEY}" \
    "${REPO_STATE_ROOT}/sessions/keep-session/${REPO_KEY}"
printf 'x' > "${REPO_STATE_ROOT}/sessions/${REPO_SID}/${OTHER_REPO_KEY}/session-approved"
printf 'x' > "${TMP_ROOT}/${REPO_SID}/${REPO_KEY}/pr-body.md"
run_repo_cleanup() { # optional last_assistant_message (default: workflow complete)
    jq -cn --arg session_id "$REPO_SID" --arg message "${1-[workflow-status:complete] Finished.}" \
        '{session_id:$session_id,last_assistant_message:$message}' \
        | env -u CLAUDE_CODE_KIT_SESSION_ID -u CLAUDE_CODE_SESSION_ID -u CODEX_THREAD_ID \
            -u CLAUDE_CODE_KIT_SESSION_DIR -u CLAUDE_CODE_KIT_SESSION_APPROVED_FILE \
            CLAUDE_CODE_KIT_STATE_HOME="$REPO_STATE_ROOT" CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
            bash "$CLEANUP_HOOK"
}
# A Stop that is not a completed workflow keeps the whole session state (issue #539).
for pause_message in \
    '[workflow-status:approval] Review the plan.' \
    '[workflow-status:answer] Which branch?' \
    '[workflow-status:subagent] Reviewer is checking.' \
    'No status line here.' \
    ''; do
    run_repo_cleanup "$pause_message"
    if [ ! -f "${REPO_STATE_ROOT}/sessions/${REPO_SID}/${OTHER_REPO_KEY}/session-approved" ]; then
        printf 'Cleanup must keep session state for a non-complete Stop: %s\n' "$pause_message" >&2
        exit 1
    fi
done
jq -cn --arg session_id "$REPO_SID" '{session_id:$session_id}' \
    | env -u CLAUDE_CODE_KIT_SESSION_ID -u CLAUDE_CODE_SESSION_ID -u CODEX_THREAD_ID \
        -u CLAUDE_CODE_KIT_SESSION_DIR -u CLAUDE_CODE_KIT_SESSION_APPROVED_FILE \
        CLAUDE_CODE_KIT_STATE_HOME="$REPO_STATE_ROOT" CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
        bash "$CLEANUP_HOOK"
if [ ! -f "${REPO_STATE_ROOT}/sessions/${REPO_SID}/${OTHER_REPO_KEY}/session-approved" ]; then
    printf 'Cleanup must keep session state when the Stop payload has no message\n' >&2
    exit 1
fi
printf '%s' 'not json' \
    | env -u CLAUDE_CODE_KIT_SESSION_ID -u CLAUDE_CODE_SESSION_ID -u CODEX_THREAD_ID \
        CLAUDE_CODE_KIT_STATE_HOME="$REPO_STATE_ROOT" CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
        bash "$CLEANUP_HOOK"
if [ ! -f "${REPO_STATE_ROOT}/sessions/${REPO_SID}/${OTHER_REPO_KEY}/session-approved" ]; then
    printf 'Cleanup must keep session state for an unparsable payload\n' >&2
    exit 1
fi
# A running subagent keeps the state even when the response says complete.
jq -cn --arg session_id "$REPO_SID" '{session_id:$session_id,last_assistant_message:"[workflow-status:complete] Done.",background_tasks:[{type:"subagent",status:"running"}]}' \
    | env -u CLAUDE_CODE_KIT_SESSION_ID -u CLAUDE_CODE_SESSION_ID -u CODEX_THREAD_ID \
        CLAUDE_CODE_KIT_STATE_HOME="$REPO_STATE_ROOT" CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
        bash "$CLEANUP_HOOK"
if [ ! -f "${REPO_STATE_ROOT}/sessions/${REPO_SID}/${OTHER_REPO_KEY}/session-approved" ]; then
    printf 'Cleanup must keep session state while a subagent is running\n' >&2
    exit 1
fi
run_repo_cleanup
if [ ! -f "${TMP_ROOT}/${REPO_SID}/${REPO_KEY}/pr-body.md" ]; then
    printf "Cleanup must not delete tmp handoff files\n" >&2
    exit 1
fi
gone="${REPO_STATE_ROOT}/sessions/${REPO_SID}"
if [ -e "$gone" ]; then
    printf 'Expected cleanup to remove %s\n' "$gone" >&2
    exit 1
fi
kept="${REPO_STATE_ROOT}/sessions/keep-session"
if [ ! -d "$kept" ]; then
    printf 'Expected cleanup to keep %s\n' "$kept" >&2
    exit 1
fi

# A Codex Stop hook gets payload.session_id but no CODEX_THREAD_ID, while the Bash tool
# names its state codex-<hash(CODEX_THREAD_ID)>; cleanup must hit that same directory (issue #541).
CODEX_THREAD="codex-thread-fixture-0001"
CODEX_STATE_ID="codex-$(printf '%s' "$CODEX_THREAD" | sha256sum | cut -c1-16)"
CODEX_CLEANUP_DIR="${TMP_DIR}/.codex/hooks"
mkdir -p "$CODEX_CLEANUP_DIR" "${REPO_STATE_ROOT}/sessions/${CODEX_STATE_ID}/${REPO_KEY}" \
    "${REPO_STATE_ROOT}/sessions/${CODEX_THREAD}/${REPO_KEY}" \
    "${REPO_STATE_ROOT}/sessions/keep-session/${REPO_KEY}"
ln -sf "$CLEANUP_HOOK" "${CODEX_CLEANUP_DIR}/cleanup-session.sh"
printf 'x' > "${REPO_STATE_ROOT}/sessions/${CODEX_STATE_ID}/${REPO_KEY}/session-approved"
printf 'x' > "${REPO_STATE_ROOT}/sessions/${CODEX_THREAD}/${REPO_KEY}/session-approved"
run_codex_cleanup() { # $1 = hook script to run
    jq -cn --arg session_id "$CODEX_THREAD" '{session_id:$session_id,last_assistant_message:"[workflow-status:complete] Done."}' \
        | env -u CLAUDE_CODE_KIT_SESSION_ID -u CLAUDE_CODE_SESSION_ID -u CODEX_THREAD_ID \
            CLAUDE_CODE_KIT_STATE_HOME="$REPO_STATE_ROOT" CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
            bash "$1"
}
run_codex_cleanup "${CODEX_CLEANUP_DIR}/cleanup-session.sh"
if [ -e "${REPO_STATE_ROOT}/sessions/${CODEX_STATE_ID}" ]; then
    printf 'Codex cleanup must remove the Bash-tool-side state dir %s\n' "$CODEX_STATE_ID" >&2
    exit 1
fi
if [ ! -d "${REPO_STATE_ROOT}/sessions/${CODEX_THREAD}" ] || [ ! -d "${REPO_STATE_ROOT}/sessions/keep-session" ]; then
    printf 'Codex cleanup must not touch the raw-id dir or other sessions\n' >&2
    exit 1
fi
# The same payload through the Claude install path keeps the raw id (Claude behavior unchanged).
mkdir -p "${REPO_STATE_ROOT}/sessions/${CODEX_STATE_ID}/${REPO_KEY}"
run_codex_cleanup "$CLEANUP_HOOK"
if [ -e "${REPO_STATE_ROOT}/sessions/${CODEX_THREAD}" ]; then
    printf 'Claude-path cleanup must still resolve payload.session_id as is\n' >&2
    exit 1
fi
if [ ! -d "${REPO_STATE_ROOT}/sessions/${CODEX_STATE_ID}" ]; then
    printf 'Claude-path cleanup must not hash payload.session_id\n' >&2
    exit 1
fi

# --- verification marker (issue #516) ---
# session-approved is consulted only while a valid marker exists beside it.
VERIFY_FILE="${TMP_DIR}/verify-marker-session-approved"
run_auto_verify() {
    local command="$1"
    jq -cn --arg command "$command" '{cwd:($ENV.TEST_PAYLOAD_CWD // ""),tool_name:"Bash",tool_input:{command:$command}}' \
        | env -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID \
            CLAUDE_CODE_KIT_STATE_HOME="$TMP_DIR/state" \
            CLAUDE_CODE_KIT_SESSION_ID="$SESSION_ID" \
            CLAUDE_CODE_KIT_SESSION_APPROVED_FILE="$VERIFY_FILE" \
            CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
            bash "$AUTO_HOOK"
}
run_auto_verify_write() {
    local file_path="$1" content="$2"
    jq -cn --arg file_path "$file_path" --arg content "$content" \
        '{cwd:($ENV.TEST_PAYLOAD_CWD // ""),tool_name:"Write",tool_input:{file_path:$file_path,content:$content}}' \
        | env -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID \
            CLAUDE_CODE_KIT_STATE_HOME="$TMP_DIR/state" \
            CLAUDE_CODE_KIT_SESSION_ID="$SESSION_ID" \
            CLAUDE_CODE_KIT_SESSION_APPROVED_FILE="$VERIFY_FILE" \
            CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
            bash "$AUTO_HOOK"
}
rm -f "$VERIFY_FILE" "${VERIFY_FILE}.verified"
printf '%s\n' 'tool:git_write' > "$VERIFY_FILE"

# no marker: session-approved is not consulted
output=$(run_auto_verify 'git push origin feat/x')
assert_no_output "$output"

# valid marker: consulted
mark_verified "$VERIFY_FILE"
output=$(run_auto_verify 'git push origin feat/x')
assert_json_decision "$output" "approve"

# tampered marker hash: not consulted
printf 'scope_sha256=x\napproved_sha256=%s\n' "$(printf 'other' | sha256sum | cut -d' ' -f1)" > "${VERIFY_FILE}.verified"
output=$(run_auto_verify 'git push origin feat/x')
assert_no_output "$output"

# garbage marker: not consulted
printf 'garbage\n' > "${VERIFY_FILE}.verified"
output=$(run_auto_verify 'git push origin feat/x')
assert_no_output "$output"

# session-approved edited after verification: not consulted
mark_verified "$VERIFY_FILE"
printf '%s\n' 'tool:gh_label_write' >> "$VERIFY_FILE"
output=$(run_auto_verify 'git push origin feat/x')
assert_no_output "$output"

# symlinked marker: not consulted
printf '%s\n' 'tool:git_write' > "$VERIFY_FILE"
mark_verified "$VERIFY_FILE"
mv "${VERIFY_FILE}.verified" "${TMP_DIR}/real-marker"
ln -s "${TMP_DIR}/real-marker" "${VERIFY_FILE}.verified"
output=$(run_auto_verify 'git push origin feat/x')
assert_no_output "$output"
rm -f "${VERIFY_FILE}.verified"

# direct Write to the marker is blocked
output=$(run_auto_verify_write "${VERIFY_FILE}.verified" 'approved_sha256=abc')
assert_json_decision "$output" "block"

# rm of the marker is never auto-approved
output=$(run_auto_verify "rm -f ${VERIFY_FILE}.verified")
assert_no_output "$output"

# unverified: session-approved can be regenerated freely (verifier NG retry)
output=$(run_auto_verify_write "$VERIFY_FILE" $'tool:git_write\nfile:/abs/new.md')
assert_json_decision "$output" "approve"

# verified: scope expansion is still blocked
printf '%s\n' 'tool:git_write' > "$VERIFY_FILE"
mark_verified "$VERIFY_FILE"
output=$(run_auto_verify_write "$VERIFY_FILE" $'tool:git_write\nfile:/abs/new.md')
assert_json_decision "$output" "block"

# --- issue #598: execution/file-writing forms of allowlisted commands -------
# Quoted heredocs keep each case exactly as an agent would type it.
run_case_lines() {
    local expected="$1" line
    local -a cases=()
    while IFS= read -r line; do
        [ -n "$line" ] && cases+=("$line")
    done
    run_parallel_group "$expected" "${cases[@]}"
}

# No session grant: only the unconditional allow-shapes are under test here.
rm -f "$SESSION_FILE" "${SESSION_FILE}.verified"

run_case_lines "NO_OUTPUT" <<'EOF'
git log -p --ext-diff
git diff --ext-diff
git show --textconv HEAD
git cat-file --filters HEAD:a
git log --outpu=/tmp/x
git diff "--output=/tmp/x"
git diff --out\put=/tmp/x
git diff $'--output=/tmp/x'
git branch -a -f main HEAD~1
git branch -a --force main HEAD~1
git branch -a -u origin/x
git branch --list --edit-desc
git tag -n -afoo
gh api -iXPOST repos/x
gh api "-XPOST" repos/x
rg --pre sh foo
rg --pre=/tmp/x foo
rg "--pre=sh" foo
rg $'\x2d-pre=sh' foo
rg --hostname-bin /tmp/x foo
rg {--pre=sh,foo}
rg --{pre,x}=sh foo
rg {,x}--pre=sh foo
/usr/bin/rg --pre x y
fd -x sh -c id
fd . -X rm
fd -Hx rm
fd -xrm
fd --exec rm
fd --exec-batch=rm
fd -x cat {} \; -x rm
fd . "-x" rm
find . -fprint0 /tmp/x
find . "-delete"
find . -del\ete
find . '-exec' rm {} +
find . {-delete,}
man -P sh ls
man -P/tmp/x ls
man --pager=sh ls
man -H/tmp/x ls
man --html=x ls
man -C /tmp/conf ls
man --config-file=/tmp/conf ls
sort -ofile a
sort -uo file a
sort --outp=file a
sort "-o" file a
sort {-o,/tmp/x} a
sort --compress-program=/tmp/x a
uniq in out
uniq -c in out
uniq -f 1 in out
sed -ni p a
sed -Ei s/a/b/ a
sed "-i" s/a/b/ a
sed --in-pl s/a/b/ a
sed -f script a
sed --file=script a
sed 's/a/id/ge' a
sed 's/a/b/w/tmp/x' a
sed 's/[/]/id/ge' a
sed -n 'w/tmp/x' a
sed -n '/x/w/tmp/x' a
sed -n '1,/x/!{p;w/tmp/x' a
sed 'W /tmp/x' a
sed 'eid' a
sed -n -e p -e 'eid' a
awk '{print | "sh"}' f
awk '{print|"sh"}' f
awk '{print |& "sh"}' f
awk 'BEGIN{"id" |& getline x}' f
awk '{print /"/; print | "sh"}' f
awk '/[/"]/; {print | "sh"}' f
awk '{if (1) /"/; print | "sh"}' f
awk -f prog.awk f
awk -fprog.awk f
awk --file=prog f
awk -E prog
awk -i inplace 1 f
awk --include=inplace 1 f
awk -l ext 1 f
awk -o/tmp/x 1 f
awk -d/tmp/x 1 f
awk -p/tmp/x 1 f
awk --profile=/tmp/x 1 f
awk -W exec prog
awk -e '{print | "sh"}' f
awk '@load "filefuncs"; 1' f
awk '@include "x"' f
awk 'BEGIN{f="system"; @f("id")}'
yq -Pi . f
yq --inpl . f
yq -s .a f
yq --split-exp .a f
yq '.a = system("id")' f
curl -D /tmp/x https://x
curl -sD /tmp/x https://x
curl --dump-header /tmp/x https://x
curl -c /tmp/jar https://x
curl --cookie-jar=/tmp/jar https://x
curl --trace /tmp/x https://x
curl --trace-ascii /tmp/x https://x
curl --stderr /tmp/x https://x
curl --etag-save /tmp/x https://x
curl --hsts /tmp/x https://x
curl --alt-svc /tmp/x https://x
curl --libcurl /tmp/x https://x
curl --output-dir /tmp https://x
curl -sJ https://x
curl -w '%output{/tmp/x}a' https://x
curl --write-out '%output{/tmp/x}a' https://x
curl -Q "DELE x" ftp://x
curl --quote "DELE x" ftp://x
curl --engine x https://x
curl --mail-from a smtp://x
curl --outp /tmp/x https://x
curl "-o" /tmp/x https://x
date -us 10
date -uset x
date --s=x
date 01010000
journalctl --cursor-file=/tmp/x
journalctl --vacuum-si=1
file -C -m x
file --compile -m x
ss -K dst 192.0.2.1
ss --kill
ss -D /tmp/x
ss --diag=/tmp/x
apt-cache -o Dir::Bin=x show y
apt-cache -c /tmp/x show y
apt-cache gencaches
npm help x --viewer=/tmp/x
npm view x --git=/tmp/x
npm view x --node-options=--require=/tmp/x
npm view x --script-shell=/tmp/x
npm config list --userconfig /tmp/x
npm config list --globalconfig /tmp/x
tmux display-message -p '#(id)'
tmux list-panes -F "#(id)"
tmux list-panes \; run-shell id
tmux list-panes ';' run-shell id
printf -v PATH /tmp/x
printf -v 'a[$(id)]' x
test -v 'a[$(id)]'
[ -v 'a[$(id)]' ]
if [ -v 'a[$(id)]' ]; then echo x; fi
echo $(rg --pre sh foo)
xargs rg --pre sh
find . -exec rg --pre sh foo {} +
sort {"-o",/tmp/x} a
curl $'-o' x https://x
sed -n $'1p\nw/tmp/x' a
sed --expression 'eid' a
awk '{print "a\"b" | "sh"}' f
awk '{x++ /"/; print | "sh"}' f
awk '{print /[/ | "sh" #]/}' f
awk $'{print $1 \\\n > "/tmp/x"}' f
curl -sSLD/tmp/x https://x
uniq -- in out
uniq in out 2>&1
fd -x rg --pre sh foo
PATH=/tmp/x
PATH=/tmp/x; git status
IFS=x
BASH_ENV=/tmp/x
LD_PRELOAD=/tmp/x
DYLD_INSERT_LIBRARIES=/tmp/x
HOME=/tmp/x; git log
PAGER=/tmp/x
GIT_EXTERNAL_DIFF=/tmp/x; git diff
GIT_SSH_COMMAND=/tmp/x; git fetch
GIT_CONFIG_COUNT=1
GH_HOST=x; gh pr view 1
NODE_OPTIONS=--require=/tmp/x
npm_config_viewer=/tmp/x
RIPGREP_CONFIG_PATH=/tmp/x; rg foo
for PATH in /tmp/x; do git status; done
for GIT_EXTERNAL_DIFF in /tmp/x; do git diff; done
EOF

run_case_lines "approve" <<'EOF'
git log --text --output-indicator-new=x -p
git branch -a --sort -committerdate
git branch -r --contains HEAD
git tag -l --sort -v:refname
git log @{-1}
git diff -- src/{a,b}.ts
GIT_BRANCH=$(git branch --show-current)
gh api -i -H "Accept: text/plain" repos/x -q .name
rg -n --pre-glob '*.pdf' foo
rg -g '*.{ts,js}' foo src/{a,b}
rg -g*.{ts,js} foo
rg -tpy -e 'a -o b' src
F=README.md; rg foo $F
D=$(git rev-parse --show-toplevel); rg foo "$D"
for f in a b; do rg foo "$f"; done
fd -t x -e md
fd -tx foo
fd -e md -x cat
fd -e md -x head -5 {} \; -H
find . -name "*.sh" -o -name '-delete.md'
man -k foo
man 3 printf
sort -t o -k 2,2 a
sort -rn --parallel=2 a
sort -u a 2>&1
uniq -c
uniq -c -f 1 in
sort a | uniq -c | sort -rn
sed -n '1,280p' a
sed 's/a/e/' a
sed 's/[/]/w/g' a
sed -n '/start/,/end/{s/w/e/;p;}' a
sed -E 's#^(w|e)/#\1#g; /^$/d' a
sed -e '1i\' -e 'header' a
sed '$!N;y/we/ew/;P;D' a
sed -ne '/foo/{=;p}' a
sed '/x/a appended text' a
awk -F'|' '{print $1 "|" $2}' f
awk -F '|' '$1 || $2 {print $1}' f
awk '/a|b/ {print}' f
awk '$0 ~ /a|b/ && !/c|d/ {print $1/$2}' f
awk '{print ($1+$2)/2}' f
awk -v s='a|b' 'BEGIN{print s}'
awk '{ split($0, a, /[|,]/); print a[1] } # note | here' f
awk '/^[^/]+$/ {n++} END {print n+0}' f
sed 's/x/y/;# we comment' f
man -s 3 -- printf
yq -r .a f
yq -o=json -I2 .a f
yq -ojson .is f
curl -sD - https://x
curl -D /dev/stderr https://x
curl --trace-ascii - https://x
curl -sw '%{http_code}' https://x
curl -u user:cDJQ https://x
curl -m 5 -H 'X-Code: -c' https://x
date +%F
date -u +%F
date -d '2 days ago' +%F
date -Iseconds
date -r README.md +%s
date -j -f %Y 2026 +%s
journalctl --cursor=abc -u ssh
file -b README.md
ss -tlnp state listening
apt-cache policy cd
npm ls --global
npm view x dist-tags --json
tmux display-message -p '#{pane_id}'
tmux list-panes -F '#{pane_id};#{pane_title}'
printf '%s -v\n' x
test -v HOME
[ -n "$X" ] && echo x
VERSION=1; HOMEPAGE=x; MY_PATH=y
for path in a b; do echo x; done
EOF

# tool:git_write must not extend to options that name a program to run.
printf '%s\n' 'tool:git_write' > "$SESSION_FILE"
mark_verified "$SESSION_FILE"
run_case_lines "NO_OUTPUT" <<'EOF'
git fetch --upload-pack=/tmp/x origin
git fetch origin --upload-pack /tmp/x
git fetch "--upload-pack=/tmp/x" origin
git pull --ff-only --upload-pack=/tmp/x origin main
git push --receive-pack=/tmp/x origin main
git push --rec=/tmp/x origin main
git push --exec=/tmp/x origin main
EOF
run_case_lines "approve" <<'EOF'
git fetch --prune origin
git push -u origin fix/x
git pull --ff-only origin main
git commit -m "use --exec and --upload-pack"
EOF

# Writes to .git and agent settings are not recoverable by discarding a branch.
PROTECT_REPO="${TMP_DIR}/protect-repo"
mkdir -p "$PROTECT_REPO/.claude/hooks" "$PROTECT_REPO/.claude/worktrees/w/src" "$PROTECT_REPO/.codex" \
    "$PROTECT_REPO/components/hooks" "$PROTECT_REPO/tests" "$PROTECT_REPO/.github/workflows" "$PROTECT_REPO/docs"
git -C "$PROTECT_REPO" init -q
printf '{}\n' > "$PROTECT_REPO/.claude/settings.local.json"
printf '{}\n' > "$PROTECT_REPO/.codex/hooks.json"
printf 'gitdir: x\n' > "$PROTECT_REPO/.claude/worktrees/w/.git"
ln -s .git "$PROTECT_REPO/gitlink"
ln -s .claude/settings.local.json "$PROTECT_REPO/settings-link"
ln -s ../../components/hooks/h.sh "$PROTECT_REPO/.claude/hooks/h.sh"

run_protect_payload() {
    env -u CODEX_MANAGED_BY_NPM -u CODEX_MANAGED_BY_BUN -u CODEX_CI -u CODEX_THREAD_ID \
        CLAUDE_CODE_KIT_STATE_HOME="$TMP_DIR/state" \
        CLAUDE_CODE_KIT_SESSION_ID="$SESSION_ID" \
        CLAUDE_CODE_KIT_SESSION_APPROVED_FILE="$SESSION_FILE" \
        CLAUDE_CODE_KIT_TMP_ROOT="$TMP_ROOT" \
        bash -c "cd '$PROTECT_REPO' && bash '$AUTO_HOOK'"
}
run_protect_file() {
    jq -cn --arg cwd "$PROTECT_REPO" --arg tool "$1" --arg p "$2" \
        '{cwd:$cwd,tool_name:$tool,tool_input:{file_path:$p,content:"x"}}' | run_protect_payload
}
run_protect_patch() {
    jq -cn --arg cwd "$PROTECT_REPO" --arg patch "$1" \
        '{cwd:$cwd,tool_name:"apply_patch",tool_input:{command:$patch}}' | run_protect_payload
}
run_protect_bash() {
    jq -cn --arg cwd "$PROTECT_REPO" --arg c "$1" \
        '{cwd:$cwd,tool_name:"Bash",tool_input:{command:$c}}' | run_protect_payload
}

for path in .git .git/config .git/hooks/pre-commit .GIT/config gitlink/config settings-link \
    .claude/settings.json .claude/settings.local.json .codex/hooks.json .codex/config.toml .mcp.json \
    .claude/worktrees/w/.git docs/../.git/config; do
    assert_no_output "$(run_protect_file Write "$PROTECT_REPO/$path")"
    assert_no_output "$(run_protect_file Edit "$PROTECT_REPO/$path")"
    assert_no_output "$(run_protect_patch "*** Begin Patch
*** Update File: $path
*** End Patch")"
done
assert_no_output "$(run_protect_patch $'*** Begin Patch\n*** Update File: docs/a.md\n*** Move to: .git/hooks/pre-commit\n*** End Patch')"
for command in 'rm -f .claude/settings.local.json' 'rm .codex/hooks.json' 'rm -rf .claude' 'rm -rf .codex/' \
    'rm -rf .claude/settings.local.json' 'rm -rf .claude/worktrees/w/.git' 'rm -f .claude/worktrees/w/.git'; do
    assert_no_output "$(run_protect_bash "$command")"
done

for path in .gitignore .github/workflows/test.yml .claude/hooks/h.sh .claude/worktrees/w/src/a.ts \
    components/hooks/h.sh tests/t.sh docs/a.md settings.json AGENTS.md; do
    assert_json_decision "$(run_protect_file Write "$PROTECT_REPO/$path")" "approve"
    assert_json_decision "$(run_protect_file Edit "$PROTECT_REPO/$path")" "approve"
done
assert_json_decision "$(run_protect_patch $'*** Begin Patch\n*** Add File: docs/a.md\n+see .git/config\n*** End Patch')" "approve"
assert_json_decision "$(run_protect_bash 'rm -rf .claude/worktrees/w')" "approve"

# An explicit file: grant in the verified session-approved file still wins.
printf '%s\n' "file:${PROTECT_REPO}/.mcp.json" > "$SESSION_FILE"
mark_verified "$SESSION_FILE"
assert_json_decision "$(run_protect_file Write "$PROTECT_REPO/.mcp.json")" "approve"
rm -f "$SESSION_FILE" "${SESSION_FILE}.verified"

# Temporary files of container workers (issue #675)
run_worker_guard() { CLAUDE_CODE_KIT_CONTAINER_WORKER=1 run_guard "$1"; }

for cmd in 'git add -A' 'git add --all' 'git add -- .' 'git push --no-verify && git -C repo add .'; do
    for guard in run_guard run_worker_guard; do
        "$guard" "$cmd" | jq -e '.decision == "block" and (.reason | contains("git add --"))' >/dev/null
    done
done
for cmd in 'git push --no-verify' 'git commit --no-verify'; do
    run_guard "$cmd" | jq -e '.hookSpecificOutput.permissionDecision == "ask"' >/dev/null
    run_worker_guard "$cmd" | jq -e '.decision == "block"' >/dev/null
done
for cmd in 'git push' 'gh issue create' 'gh auth setup-git' 'gh api -XDELETE repos/o/r' \
    'gh api repos/o/r -F x=y' 'gh api graphql -f "query=mutation { x }"' \
    'gh api graphql --input file' 'gh unknown' 'echo "$(gh pr comment 1)"'; do
    run_worker_guard "$cmd" | jq -e '.decision == "block" and (.reason | contains("parent"))' >/dev/null
done
for cmd in 'git add -- README.md' 'echo "git push"' 'gh pr view 1 --comments' 'gh issue view 2' \
    'gh api repos/o/r' 'gh api -f x=y --method GET repos/o/r' 'gh api graphql -f "query=query { viewer { login } }"'; do
    [[ -z $(run_worker_guard "$cmd") ]] || exit 1
done

forbidden_tmp_commands=(
    'echo x > /tmp/result'
    'echo x >/tmp/result'
    'echo x >> /tmp/result'
    'echo x >| /tmp/result'
    'make &> /tmp/result'
    'make >& /tmp/result'
    'exec 3<> /tmp/result'
    'make 2>/tmp/error'
    'make >"$TMPDIR/out" 2> /tmp/error'
    'echo x > "/tmp/result"'
    "echo x > '/tmp/result'"
    'echo x > /tmp/claude-code-kit-other/result'
    'echo x > /tmp/claude-code-kit/../result'
    'echo x > /var/../tmp/result'
    'mktemp -p /tmp'
    'mktemp -dp /tmp'
    'mktemp -p/tmp'
    'mktemp --tmpdir=/tmp'
    'mktemp /tmp/example.XXXXXX'
    'dir=$(mktemp -d /tmp/example.XXXXXX)'
    'dir="$(mktemp -d /tmp/example.XXXXXX)"'
    'dir=`mktemp -d /tmp/example.XXXXXX`'
    'make 2>&1 | tee /tmp/result'
    'make | tee -a "$TMPDIR/out" /tmp/result'
    'touch /tmp/result'
    'cd site && mkdir -p /tmp/work'
    'if true; then mkdir /tmp/work; fi'
    '(LC_ALL=C touch /tmp/result)'
    'cp README.md /tmp/'
    'cp README.md /tmp'
    'cp -t /tmp README.md'
    'cp --target-directory=/tmp README.md'
    'mv README.md /tmp/README.md'
    'ln -s "$PWD" /tmp/link'
    'install -m 644 README.md /tmp/README.md'
    'install -d /tmp/work'
    $'cat > /tmp/edit.py <<\'EOF\'\nprint(1)\nEOF'
    $'cat <<EOF\nbody\nEOF\ntouch /tmp/result'
    $'cat <<-EOF\n\tbody\n\tEOF\ntouch /tmp/result'
    $'# comment\ntouch /tmp/result'
    $'touch \\\n  /tmp/result'
    'echo $((1 << 3)); touch /tmp/result'
)
for command in "${forbidden_tmp_commands[@]}"; do
    output=$(run_worker_guard "$command")
    [ -n "$output" ] || { printf 'Worker /tmp write was not blocked: %s\n' "$command" >&2; exit 1; }
    assert_json_decision "$output" "block"
    # Host sessions keep their behavior.
    assert_no_output "$(run_guard "$command")"
done
output=$(run_worker_guard 'echo x > /tmp/result')
for hint in /tmp/result '$TMPDIR' 'session-paths.sh session-tmp-dir'; do
    [[ "$(jq -r .reason <<<"$output")" == *"$hint"* ]] || { printf 'Block reason lacks %s: %s\n' "$hint" "$output" >&2; exit 1; }
done

allowed_tmp_commands=(
    'echo x > /tmp/claude-code-kit/session/repo/result'
    'make > "/tmp/claude-code-kit/session/repo/out" 2>&1'
    'mkdir -p /tmp/claude-code-kit/session/repo'
    'mktemp -p /tmp/claude-code-kit/session/repo'
    'mktemp'
    'mktemp -d'
    'echo x > "$TMPDIR/result"'
    'make >/dev/null 2>&1'
    'cat /tmp/result'
    'cat < /tmp/result'
    'grep x <<< /tmp/result'
    'echo /tmp/result'
    'rm -f /tmp/result'
    'cp /tmp/result README.md'
    'cp -t docs /tmp/result'
    'touch -r /tmp/result README.md'
    'echo "a > /tmp/result"'
    "grep -F '> /tmp/result' README.md"
    'true # > /tmp/result'
    'git log --grep tee /tmp/result'
    $'cat > "$TMPDIR/x" <<\'EOF\'\nmktemp /tmp/a.XXXXXX > /tmp/result\nEOF'
    $'git commit -m "$(cat <<\'EOF\'\nfix: don\'t use "touch"\ntouch /tmp/result\nEOF\n)"'
)
for command in "${allowed_tmp_commands[@]}"; do
    output=$(run_worker_guard "$command")
    [ -z "$output" ] || { printf 'Worker command was blocked: %s\nOutput: %s\n' "$command" "$output" >&2; exit 1; }
done

for tool in Write Edit; do
    for path in /tmp/outside.txt /tmp/claude-code-kit-other/result; do
        output=$(CLAUDE_CODE_KIT_CONTAINER_WORKER=1 run_file_tool_in_repo "$tool" "$path")
        assert_json_decision "$output" "block"
    done
    output=$(CLAUDE_CODE_KIT_CONTAINER_WORKER=1 run_file_tool_in_repo "$tool" "${TMP_ROOT}/${SESSION_ID}/$(repo_key_resolve "$TEST_GIT_REPO")/note.txt")
    assert_json_decision "$output" "approve"
    output=$(CLAUDE_CODE_KIT_CONTAINER_WORKER=1 run_file_tool_in_repo "$tool" "/var/outside.txt")
    assert_no_output "$output"
done

# Environment dumps (issue #692): both hooks block them and never approve them.
env_dump_commands=(
    'env'
    '/usr/bin/env'
    'env -0'
    'env -u HOME'
    'env LC_ALL=C'
    'env env'
    'printenv'
    'printenv -0'
    'export'
    'export -p'
    'declare'
    'declare -x'
    'declare -px'
    'typeset -x'
    'set'
    'env | sort'
    'env | grep -i claude'
    'env > "$TMPDIR/env.txt"'
    'printenv 2>/dev/null | head -5'
    'cd site && env'
    'if true; then env; fi'
    '(LC_ALL=C env)'
    'command env'
    'echo "$(env)"'
    'values=`printenv`'
    $'# comment\nenv'
    $'case "$1" in\n    a) env ;;\nesac'
    'cat /proc/self/environ'
    "tr '\\0' '\\n' < /proc/self/environ"
    'cat "/proc/$$/environ"'
)
for command in "${env_dump_commands[@]}"; do
    for hook in run_guard run_auto; do
        output=$(DUMP_CANARY=canary-value-692 "$hook" "$command")
        [ -n "$output" ] || { printf '%s did not block: %s\n' "$hook" "$command" >&2; exit 1; }
        assert_json_decision "$output" "block"
        for hint in 'printenv <NAME>' 'session-paths.sh'; do
            assert_contains "$(jq -r .reason <<<"$output")" "$hint"
        done
        [[ "$output" != *canary-value-692* ]] || { printf 'Block reason shows a value: %s\n' "$command" >&2; exit 1; }
    done
done
run_auto 'env | sort' >/dev/null
assert_log_matches 'blocked.*env \| sort'
assert_contains "$(run_auto_explain 'env | sort')" 'verdict: block'

# Not dumps; the guard stays silent.
env_safe_commands=(
    'printenv CLAUDE_CODE_SESSION_ID CODEX_THREAD_ID CLAUDE_CODE_KIT_SESSION_ID'
    'printenv -0 HOME'
    'env LC_ALL=C sort README.md'
    'env -u CODEX_CI bash tests/run.sh'
    'env -i'
    'env -i PATH=/usr/bin'
    'env --version'
    'env -S "bash -e" script.sh'
    'export LC_ALL=C'
    'export -n LC_ALL'
    'export -f helper'
    'declare -p HOME'
    'declare -x LC_ALL=C'
    'declare -f'
    'declare -F'
    'declare -A map'
    'set -euo pipefail'
    'set -- a b'
    'set +x'
    'command -v env'
    'command -v printenv'
    'type env'
    'echo env'
    'echo "run env; printenv"'
    "grep -rn 'env | sort' docs"
    'git config set user.name x'
    'true # env'
    $'cat > "$TMPDIR/x" <<\'EOF\'\nenv\nprintenv\nEOF'
    $'case "$1" in\n    env) echo a ;;\n    set) echo b ;;\nesac'
    "awk 'BEGIN { for (name in ENVIRON) print name }'"
    "awk 'BEGIN { print (\"NAME\" in ENVIRON) }'"
    'bash .toolkit/hooks/lib/session-paths.sh session-tmp-dir'
    'CLAUDE_CODE_KIT_SESSION_ID=agy-1 bash .toolkit/hooks/lib/session-paths.sh session-tmp-dir'
)
for command in "${env_safe_commands[@]}"; do
    output=$(run_guard "$command")
    [ -z "$output" ] || { printf 'Guard blocked a safe command: %s\nOutput: %s\n' "$command" "$output" >&2; exit 1; }
done

# Targeted lookups keep their auto-approval; wrappers that would run a bare dump do not get one.
(
    unset NAME
    [ "$(awk 'BEGIN { print ("NAME" in ENVIRON) }')" = 0 ]
    [ "$(NAME='' awk 'BEGIN { print ("NAME" in ENVIRON) }')" = 1 ]
    [ "$(NAME=canary821 awk 'BEGIN { print ("NAME" in ENVIRON) }')" = 1 ]
    names=$(NAME=canary821 awk 'BEGIN { for (name in ENVIRON) print name }')
    grep -Fxq NAME <<< "$names"
    [[ "$names" != *canary821* ]]
)
run_parallel_group "approve" \
    "awk 'BEGIN { print (\"NAME\" in ENVIRON) }'" \
    'printenv HOME' \
    'printenv CLAUDE_CODE_SESSION_ID CODEX_THREAD_ID CLAUDE_CODE_KIT_SESSION_ID' \
    "awk 'BEGIN { for (name in ENVIRON) print name }'"
run_parallel_group "NO_OUTPUT" \
    'find . -maxdepth 0 -exec printenv \;' \
    'find . -maxdepth 0 -exec env \;' \
    'echo x | xargs env'

printf 'approval hook tests passed\n'
