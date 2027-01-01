#!/usr/bin/env bash
set -euo pipefail

script="$(dirname "$0")/../../components/scripts/check-docs-sync-inputs.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
dir="$tmp/session files"
mkdir "$dir"

check() {
    local expected=$1 rc=0
    shift
    bash "$script" "$@" >"$tmp/out" 2>"$tmp/err" || rc=$?
    if [[ $rc != "$expected" || -s "$tmp/out" || ( $rc == 0 && -s "$tmp/err" ) ]]; then
        cat "$tmp/out" "$tmp/err" >&2
        echo "Expected $expected, got $rc for $*" >&2
        exit 1
    fi
}

reject() {
    check 1 780 "$dir"
    for name in "$@"; do
        grep -Fq "$name" "$tmp/err"
    done
}

check 2
check 2 invalid "$dir"
check 2 780 "$tmp/absent"
files=(pr-title.txt pr-body.md docs-sync-handoff.md)
reject "${files[@]}"
printf 'feat(#780): guard inputs' >"$dir/pr-title.txt"
printf 'body\n' >"$dir/pr-body.md"
printf 'notes\n' >"$dir/docs-sync-handoff.md"
check 0 780 "$dir"
for file in "${files[@]}"; do
    mv "$dir/$file" "$tmp/saved"
    reject "$file"
    : >"$dir/$file"
    reject "$file"
    printf ' \t\n' >"$dir/$file"
    reject "$file"
    mv "$tmp/saved" "$dir/$file"
    check 0 780 "$dir"
done
for title in 'feat(#781): mention #780' 'fix(#7800): longer' 'missing (#780): prefix'; do
    printf '%s\n' "$title" >"$dir/pr-title.txt"
    reject pr-title.txt
done
