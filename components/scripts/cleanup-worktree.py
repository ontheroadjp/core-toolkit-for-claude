"""Remove a session's linked worktree from the original checkout (#836)."""
from __future__ import annotations

import argparse
import os
from pathlib import Path
import subprocess
import sys

SCRIPTS = Path(__file__).resolve().parent
ROOT = Path.cwd()
LINKER = SCRIPTS / "link-worktree-untracked.sh"


def run(*args: str | Path) -> bytes:
    return subprocess.check_output(args, stderr=subprocess.PIPE)


def record(path: Path) -> str:
    if path.is_symlink() or not path.is_file():
        raise ValueError(f"invalid session record: {path}")
    return path.read_text().removesuffix("\n")


def verify(session: Path, target: Path, mode: str) -> str:
    if (target == ROOT or ROOT.is_relative_to(target) or target.resolve() != target
            or record(session / "work-dir.txt") != str(target)
            or record(session / "worktree-untracked-source.txt") != str(ROOT)):
        raise ValueError("session ownership mismatch")
    trees = run("git", "worktree", "list", "--porcelain", "-z").split(b"\0\0")
    registered = [tree.split(b"\0")[0] for tree in trees]
    entry = b"worktree " + os.fsencode(target)
    if entry not in registered[1:] or not (target / ".git").is_file():
        raise ValueError("not a registered linked worktree")
    if run("git", "-C", target, "rev-parse", "--show-toplevel") != os.fsencode(target) + b"\n":
        raise ValueError("wrong Git root")

    head = run("git", "-C", target, "rev-parse", "HEAD").decode().strip()
    # Squashed child branches normally survive delivery. Only this HEAD matters.
    refs = ["refs/remotes/origin/main"]
    if mode == "unstarted":
        refs.append("--branches")
    if run("git", "rev-list", "-1", head, "--not", *refs):
        raise ValueError("HEAD not covered by " + " ".join(refs))

    links = set()
    for name in record(session / "worktree-untracked-symlinks.txt").splitlines():
        path = target / name
        if (not name or Path(name).is_absolute() or ".." in path.parts or ".git" in path.parts
                or path.parent.resolve() != path.parent or str(Path(name)) != name):
            raise ValueError(f"unsafe manifest path: {name}")
        if path.is_symlink() and os.readlink(path) == str(ROOT / name):
            links.add(os.fsencode(name))
        elif path.name not in ("venv", ".venv") or path.is_symlink() or not path.is_dir():
            raise ValueError(f"unexpected manifest entry: {name}")
    if run("bash", SCRIPTS / "worktree-status.sh"):
        raise ValueError("uncommitted changes")
    # The helper can suppress a whole parent directory containing another file.
    status = run("git", "-C", target, "status", "--porcelain", "-z", "-uall",
                 "--ignore-submodules=none")
    for change in status.split(b"\0"):
        if change and (not change.startswith(b"?? ") or change[3:] not in links):
            raise ValueError(f"uncommitted change: {os.fsdecode(change)}")
    return head


def cleanup(target: Path, mode: str) -> None:
    if run("git", "rev-parse", "--show-toplevel") != os.fsencode(ROOT) + b"\n":
        raise ValueError("run at the original checkout root")
    session = Path(os.fsdecode(run("bash", ".toolkit/hooks/lib/session-paths.sh",
                                   "session-tmp-dir")).rstrip("\n"))
    if not session.is_absolute() or "\n" in str(session):
        raise ValueError("invalid session directory")
    head = verify(session, target, mode)
    try:
        run("bash", LINKER, "unlink")
        if verify(session, target, mode) != head:
            raise ValueError("HEAD changed during cleanup")
        run("git", "worktree", "remove", "--", target)
    except (OSError, ValueError, subprocess.CalledProcessError):
        if target.is_dir() and record(session / "work-dir.txt") == str(target):
            restored = subprocess.run(["bash", LINKER, "link-toolkit"])
            print(f"link-toolkit exit {restored.returncode}", file=sys.stderr)
        raise


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=["merged", "unstarted"])
    parser.add_argument("target", type=Path)
    args = parser.parse_args()
    try:
        cleanup(args.target, args.mode)
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        reason = os.fsdecode(error.stderr) if isinstance(error, subprocess.CalledProcessError) and error.stderr else str(error)
        sys.exit(f"kept {args.target}: {reason}")
    print(f"removed {args.target}")
