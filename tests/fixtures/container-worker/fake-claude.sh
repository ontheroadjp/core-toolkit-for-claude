#!/usr/bin/env bash
# Stands in for Claude Code in the Docker integration test (issue #621). It runs the prompt as a
# shell script and answers in the `--output-format json` form, without login or network access.
set -euo pipefail

is_error=false
if [[ " $* " == *' --resume '* ]]; then
  IFS= read -r RESUME_NOTICE
  export RESUME_NOTICE
fi
result="$(bash -s 2>&1)" || is_error=true
jq -n --arg result "$result" --argjson is_error "$is_error" '{is_error: $is_error, result: $result}'
