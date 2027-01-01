#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 2 || ! $1 =~ ^[1-9][0-9]*$ || ! -d $2 || ! -x $2 ]]; then
    echo 'Expected a positive issue number and an accessible SESSION_TMP_DIR' >&2
    exit 2
fi

# A session can contain a previous issue's files. Only the title prefix
# identifies the issue; the description may mention other issues (#780).
prefix='^[a-z]+\(#([0-9]+)\):'
status=0
for name in pr-title.txt pr-body.md docs-sync-handoff.md; do
    path="$2/$name"
    if [[ ! -f "$path" ]] || ! grep -q '[^[:space:]]' -- "$path"; then
        printf '%s: missing, unreadable or empty\n' "$name" >&2
        status=1
    elif [[ "$name" == pr-title.txt ]]; then
        title=$(<"$path")
        if [[ ! "$title" =~ $prefix || "${BASH_REMATCH[1]}" != "$1" ]]; then
            printf '%s: expected issue #%s in title prefix\n' "$name" "$1" >&2
            status=1
        fi
    fi
done
exit "$status"
