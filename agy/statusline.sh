#!/usr/bin/env bash
# Antigravity CLI custom status line script.
# Reads the live session state JSON from stdin and formats model, mode,
# context usage, and quota buckets cleanly on a single line.
set -euo pipefail

RESET=$'\033[0m'
CYAN=$'\033[36m'
GREEN=$'\033[32m'
YELLOW=$'\033[33m'
MAGENTA=$'\033[35m'
BLUE=$'\033[34m'
DIM=$'\033[2m'

if ! command -v jq >/dev/null 2>&1; then
    exit 0
fi

input="$(cat)"
[[ -n "$input" ]] || exit 0

format_reset_time() {
    local iso="$1"
    local secs="$2"
    local formatted=""
    if [[ -n "$iso" ]]; then
        local today target_day
        today="$(date '+%Y-%m-%d' 2>/dev/null || true)"
        target_day="$(date -d "$iso" '+%Y-%m-%d' 2>/dev/null || true)"
        if [[ -n "$target_day" && "$target_day" == "$today" ]]; then
            formatted="$(date -d "$iso" '+%H:%M' 2>/dev/null || true)"
        elif [[ -n "$target_day" ]]; then
            formatted="$(date -d "$iso" '+%m/%d %H:%M' 2>/dev/null || true)"
        fi
    fi
    if [[ -z "$formatted" && -n "$secs" && "$secs" =~ ^[0-9]+$ ]]; then
        local days hours mins
        days=$((secs / 86400))
        hours=$(((secs % 86400) / 3600))
        mins=$(((secs % 3600) / 60))
        if (( days > 0 )); then
            formatted="${days}d${hours}h"
        elif (( hours > 0 )); then
            formatted="${hours}h${mins}m"
        else
            formatted="${mins}m"
        fi
    fi
    printf '%s' "$formatted"
}

line1_parts=()
line2_parts=()

# 1. Cycle mode (plan / accept-edits / auto)
cycle_mode="$(printf '%s' "$input" | jq -r '.cycle_mode // empty' 2>/dev/null || true)"
if [[ -n "$cycle_mode" ]]; then
    line1_parts+=("${BLUE}[${cycle_mode}]${RESET}")
fi

# 2. Active model
model_name="$(printf '%s' "$input" | jq -r '.model.display_name // .model.id // empty' 2>/dev/null || true)"
if [[ -n "$model_name" ]]; then
    line1_parts+=("${GREEN}${model_name}${RESET}")
fi

# 3. Context window usage
ctx_pct="$(printf '%s' "$input" | jq -r '
    if (.context_window.used_percentage | type) == "number" then
        (.context_window.used_percentage | floor | tostring)
    elif (.context_window.context_window_size | type) == "number"
         and .context_window.context_window_size > 0
         and (.context_window.current_usage | type) == "object" then
        ((((.context_window.current_usage.input_tokens // 0)
          + (.context_window.current_usage.output_tokens // 0)
          + (.context_window.current_usage.cache_creation_input_tokens // 0)
          + (.context_window.current_usage.cache_read_input_tokens // 0))
          * 100 / .context_window.context_window_size) | floor | tostring)
    else
        empty
    end
' 2>/dev/null || true)"

if [[ -n "$ctx_pct" ]]; then
    line1_parts+=("${CYAN}CTX:${ctx_pct}%${RESET}")
else
    line1_parts+=("${CYAN}CTX:--%${RESET}")
fi

# 4. Quota buckets (remaining % + reset time); break to line 2 after 3p-weekly
quota_lines="$(printf '%s' "$input" | jq -r '
    (.quota // {}) | to_entries[]
    | select((.value | type) == "object" and (.value.disabled // false) != true)
    | [
        .key,
        (if (.value.remaining_fraction | type) == "number" then
            ((.value.remaining_fraction * 100) | round | tostring)
         elif (.value.remaining_amount | type) == "number" then
            (.value.remaining_amount | tostring)
         else "" end),
        (.value.reset_time // ""),
        (if (.value.reset_in_seconds | type) == "number" then
            (.value.reset_in_seconds | floor | tostring)
         else "" end)
      ]
    | join("\u001f")
' 2>/dev/null || true)"

if [[ -n "$quota_lines" ]]; then
    idx=0
    after_break=0
    while IFS=$'\x1f' read -r bucket rem reset_iso reset_secs; do
        [[ -n "$bucket" && -n "$rem" ]] || continue
        color="$YELLOW"
        if (( idx % 2 == 1 )); then
            color="$MAGENTA"
        fi
        reset_str="$(format_reset_time "$reset_iso" "$reset_secs")"
        if [[ -n "$reset_str" ]]; then
            part="${color}${bucket}:${rem}%${DIM}(>${reset_str})${RESET}"
        else
            part="${color}${bucket}:${rem}%${RESET}"
        fi
        if (( after_break == 0 )); then
            line1_parts+=("$part")
        else
            line2_parts+=("$part")
        fi
        if [[ "$bucket" == "3p-weekly" ]]; then
            after_break=1
        fi
        idx=$((idx + 1))
    done <<< "$quota_lines"
fi

join_parts() {
    local sep="${DIM} | ${RESET}"
    local result=""
    local i
    local items=("$@")
    for i in "${!items[@]}"; do
        if (( i > 0 )); then
            result+="$sep"
        fi
        result+="${items[$i]}"
    done
    printf '%s\n' "$result"
}

if (( ${#line1_parts[@]} > 0 )); then
    join_parts "${line1_parts[@]}"
fi
if (( ${#line2_parts[@]} > 0 )); then
    join_parts "${line2_parts[@]}"
fi
