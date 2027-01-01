import os
import tempfile
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
AXES = ("correctness", "design", "simplicity", "maintainability", "tests", "safety")
SIDES = ("A", "B")


def read(path: Path) -> dict:
    return json.loads(path.read_text())


def write(path: Path, data: object) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as tmp:
        tmp.write(data if isinstance(data, str) else json.dumps(
            data, ensure_ascii=False, indent=2, allow_nan=False) + "\n")
    os.replace(tmp.name, path)


def digest(data: object) -> str:
    return hashlib.sha256(json.dumps(data, sort_keys=True).encode()).hexdigest()


def child_env() -> dict:
    import os
    return {key: os.environ[key] for key in ("PATH", "HOME", "XDG_RUNTIME_DIR")
            if key in os.environ}
