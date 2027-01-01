"""Text snapshots and a small operation protocol. No checkout or host command execution."""
from pathlib import Path
import json
import re
import subprocess
from pathlib import PurePosixPath

from . import sandbox
from .contracts import child_env
from .history import safe

LIMIT = 4_000_000
BLOCKED = re.compile(
    r"(?i)(^|/)(?:\.|logs?(?:/|$)|credentials|secrets?|auth\.|id_rsa|AGENTS\.md|CLAUDE\.md|"
    r"config(?:\.|/)|node_modules/|__pycache__/)|\.(?:log|jsonl|key|pem|pyc|env|p12)$")


def path_ok(name: str) -> bool:
    return (bool(name) and not name.startswith("/") and not BLOCKED.search(name)
            and "\\" not in name and str(PurePosixPath(name)) == name
            and name.isprintable() and len(name)<512)


def source(name: str) -> bool:
    return (path_ok(name) and PurePosixPath(name).suffix in
            {".py",".sh",".js",".ts",".jsx",".tsx",".go",".rs",".java",".c",".cpp",".h"}
            and not re.search(r"(?i)settings|config|credentials|password|secret|private[_-]?key",name))


def snapshot(repo: Path, sha: str, sources: set[str] | None = None) -> tuple[dict, dict]:
    def raw(*args: str) -> bytes:
        return subprocess.check_output(["git","--no-replace-objects",*args],
                                       cwd=repo, env=child_env())

    files = {}
    excluded = {}
    total = 0
    for row in raw("ls-tree","-rz",sha).split(b"\0"):
        if not row:
            continue
        info, name = row.decode().split("\t",1)
        mode, kind, oid = info.split()
        if kind != "blob" or mode not in ("100644","100755"):
            raise ValueError("symlink or submodule")
        if not source(name) or (sources is not None and name not in sources):
            excluded[name] = info
            continue
        data = raw("cat-file","blob",oid)
        total += len(data)
        if total > LIMIT or data.startswith(b"version https://git-lfs"):
            raise ValueError("unsupported snapshot")
        files[name] = safe(data.decode())
    return files, excluded


def validate(files: dict) -> None:
    if not isinstance(files,dict) or len(json.dumps(files,ensure_ascii=False).encode()) > 2*LIMIT:
        raise ValueError("invalid tree")
    for name, data in files.items():
        if not path_ok(name):
            raise ValueError("unsafe path")
        safe(data)


# Only the controller writes files. Test processes run in another disposable container.
OPERATE = r"""
import json, tempfile
from pathlib import Path
payload=json.loads(input())
root=Path(tempfile.mkdtemp())
def put(name,text):
    path=root/name
    path.parent.mkdir(exist_ok=True,parents=True)
    path.write_bytes(text.encode())
for name,text in payload["files"].items():
    put(name,text)
notes=[]
for item in payload["operations"]:
    op,name=item["op"],item["path"]
    path=root/name
    if op=="list":
        notes.append(sorted(str(p.relative_to(root)) for p in path.rglob("*") if p.is_file()))
    elif op=="read":
        start=int(item["text"] or 0)
        notes.append(path.read_bytes().decode()[start:start+8000] if path.is_file() else "missing")
    elif op=="write":
        put(name,item["text"])
    elif op=="delete":
        path.unlink()
files={str(p.relative_to(root)):p.read_bytes().decode() for p in root.rglob("*") if p.is_file()}
print(json.dumps([files, notes]))
"""


def operate(image: str, files: dict, operations: list[dict]) -> tuple[dict, list]:
    validate(files)
    if not isinstance(operations,list) or len(operations)>20:
        raise ValueError("invalid operations")
    for item in operations:
        op = item["op"]
        if op not in ("read","write","delete","list","test") or not isinstance(item["text"],str):
            raise ValueError("invalid operation")
        if not (op in ("list","test") and item["path"]=="") and not path_ok(item["path"]):
            raise ValueError("invalid operation path")
        safe(item["text"])
    data = json.dumps(dict(files=files,operations=operations))
    proc = sandbox.python(image, OPERATE, data)
    if proc.returncode:
        raise ValueError("offline operation failed")
    tree, notes = json.loads(proc.stdout)
    validate(tree)
    return tree, notes
