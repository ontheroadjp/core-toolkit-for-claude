#!/usr/bin/env bash
set -euo pipefail
parent=$1 child=$2 title=$3
git switch --quiet "$parent"
# Each step is skipped when it is already done, so a rerun continues an interrupted one.
git diff --cached --quiet "$child" || git merge --quiet --squash "$child"
git diff --quiet "$child" # before the commit: the result must be exactly the content of the child
git diff --cached --quiet HEAD || git commit --quiet -m "$title"
[ "$(git log -1 --format=%s)" = "$title" ]
git switch --quiet --detach "$parent"
