#!/bin/bash
# PreToolUse compatibility wrapper for blocking destructive Bash commands and environment dumps.
set -euo pipefail

payload=$(cat)
tool_name=$(echo "$payload" | jq -r '.tool_name // ""')

[ "$tool_name" != "Bash" ] && exit 0

_SCRIPT="${BASH_SOURCE[0]}"
[ -L "$_SCRIPT" ] && _SCRIPT="$(readlink "$_SCRIPT")"
REPO_DIR="$(cd "$(dirname "$_SCRIPT")/../.." && pwd)"

# shellcheck source=components/hooks/lib/approval-safety.sh
. "${REPO_DIR}/components/hooks/lib/approval-safety.sh"

command=$(echo "$payload" | jq -r '.tool_input.command // ""')

if destructive_reason=$(approval_safety_destructive_reason "$command"); then
    approval_safety_emit_block "$destructive_reason"
    exit 0
fi

if approval_safety_dumps_environment "$command"; then
    approval_safety_emit_env_block
    exit 0
fi

if approval_safety_is_container_worker && tmp_target=$(approval_safety_forbidden_tmp_target "$command"); then
    approval_safety_emit_tmp_block "$tmp_target"
    exit 0
fi

exit 0
