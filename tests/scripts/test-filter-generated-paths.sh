#!/usr/bin/env bash
set -euo pipefail
script=$(cd "$(dirname "$0")/../../components/scripts" && pwd)/filter-generated-paths.py
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
git init -q -b main
git config user.name fixture
git config user.email test-fixture.invalid
git commit -qm base --allow-empty
git switch -qc feature
mkdir -p docs/.ai gen/sub
touch gen/sub/a.txt A.txt $'odd\n name'
git add gen A.txt $'odd\n name'
git commit -qm changes
profile=docs/.ai/repo.profile.json
echo '{"generated_paths":["gen/*","a.txt"]}' > "$profile"
printf 'A.txt\0odd\n name\0' > expected
filter() { python3 -IB "$script" "$@"; }
filter > actual
cmp expected actual
filter "$(git rev-parse HEAD)" > actual
test ! -s actual
for config in '{}' '{"generated_paths":[]}'; do
    echo "$config" > "$profile"
    filter > actual
    git diff main...HEAD --name-only -z > expected
    cmp expected actual
done
for bad in '"*"' '[""]' '[2]'; do
    printf '{"generated_paths":%s}' "$bad" > "$profile"
    if filter 2>err; then exit 1; fi
    grep -q generated_paths err
done
