#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="${REPO_DIR}/components/hooks/notify-slack.sh"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

mkdir -p "$TMP_DIR/bin" "$TMP_DIR/cfg/notify-server"
printf '%s\n' "$(printf 'a%.0s' {1..64})" > "$TMP_DIR/cfg/notify-server/token"
# Fake curl: record the --data argument.
cat > "$TMP_DIR/bin/curl" <<'F'
#!/bin/bash
while [ $# -gt 0 ]; do
  if [ "$1" = "--data" ]; then printf '%s' "$2" > "$CAPTURE"; fi
  shift
done
F
chmod +x "$TMP_DIR/bin/curl"

failures=0
check() { # description, condition result
    if [ "$2" = "ok" ]; then printf 'PASS: %s\n' "$1"; else printf 'FAIL: %s\n' "$1"; failures=$((failures + 1)); fi
}
run() { # cwd
    rm -f "$TMP_DIR/out"
    local input rc=0
    input=$(jq -nc --arg cwd "$1" '{hook_event_name:"Stop", cwd:$cwd, session_id:"abcdef123"}')
    printf '%s' "$input" | CAPTURE="$TMP_DIR/out" XDG_CONFIG_HOME="$TMP_DIR/cfg" PATH="$TMP_DIR/bin:$PATH" bash "$SCRIPT" || rc=$?
    echo "$rc"
}

rc=$(run "/work/my-project")
check 'exit 0 on normal run' "$([ "$rc" = 0 ] && echo ok)"
check 'repo is the directory name' "$([ "$(jq -r .repo "$TMP_DIR/out")" = my-project ] && echo ok)"

rc=$(run "")
check 'exit 0 with empty cwd' "$([ "$rc" = 0 ] && echo ok)"
check 'repo omitted with empty cwd' "$(jq -e 'has("repo")|not' "$TMP_DIR/out" >/dev/null && echo ok)"

long=$(printf 'x%.0s' {1..201})
rc=$(run "/work/$long")
check 'exit 0 with 201-char dir' "$([ "$rc" = 0 ] && echo ok)"
check 'repo omitted for 201 chars' "$(jq -e 'has("repo")|not' "$TMP_DIR/out" >/dev/null && echo ok)"

ok200=$(printf 'x%.0s' {1..200})
run "/work/$ok200" >/dev/null
check 'repo kept for 200 chars' "$(jq -e '.repo|length==200' "$TMP_DIR/out" >/dev/null && echo ok)"

run "/work/unknown" >/dev/null
check 'repo omitted for unknown dir' "$(jq -e 'has("repo")|not' "$TMP_DIR/out" >/dev/null && echo ok)"

rc=$(run "/work/   ")
check 'exit 0 with whitespace-only dir' "$([ "$rc" = 0 ] && echo ok)"
check 'repo omitted for whitespace-only dir' "$(jq -e 'has("repo")|not' "$TMP_DIR/out" >/dev/null && echo ok)"

[ "$failures" -eq 0 ]
