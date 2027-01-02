#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

python3 - <<'PY'
from pathlib import Path
import subprocess
import sys
import tempfile


def read(path: Path, start: int, limit: int) -> subprocess.CompletedProcess:
    return subprocess.run(
        [sys.executable, "components/scripts/read-spec.py", str(path), str(start), str(limit)],
        capture_output=True,
    )


def verify(path: Path, limit: int) -> None:
    original = path.read_bytes()
    result = bytearray()
    calls = 0
    while True:
        page = read(path, len(result), limit)
        page.check_returncode()
        calls += 1
        assert len(page.stdout) <= limit
        body, separator, cursor = page.stdout.rpartition(b"\n")
        assert separator and (body or not original)
        body.decode("utf-8")
        result.extend(body)
        assert original.startswith(result)
        if cursor == b"END":
            break
        assert cursor == f"NEXT {len(result)}".encode()
    assert result == original
    print(path, len(result), calls)


for name in ("work-multi", "work", "task-manager", "git-pr", "review-merge", "task"):
    verify(Path("components/commands") / f"{name}.md", 16000)

with tempfile.TemporaryDirectory() as directory:
    fixture = Path(directory) / "spec.md"
    fixture.write_bytes(("日本語🌱" * 20 + "\r\n末尾").encode())
    verify(fixture, 32)
    for start, limit in [(-1, 32), (1, 32), (999, 32), (0, 1)]:
        failed = read(fixture, start, limit)
        assert failed.returncode and not failed.stdout
PY
