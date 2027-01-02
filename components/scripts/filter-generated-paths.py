import argparse
import json
import os
import subprocess
import sys
from fnmatch import fnmatchcase
from pathlib import Path

profile = json.loads(Path("docs/.ai/repo.profile.json").read_text(encoding="utf-8"))
patterns = profile.get("generated_paths", [])
if not isinstance(patterns, list) or any(
    not isinstance(pattern, str) or not pattern for pattern in patterns
):
    sys.exit("generated_paths must be an array of non-empty glob strings")

parser = argparse.ArgumentParser()
parser.add_argument("base", nargs="?", default="main")
base = parser.parse_args().base
changed_paths = subprocess.check_output(
    ["git", "diff", f"{base}...HEAD", "--name-only", "-z"]
)
for path in changed_paths.split(b"\0")[:-1]:
    if not any(fnmatchcase(os.fsdecode(path), pattern) for pattern in patterns):
        sys.stdout.buffer.write(path + b"\0")
