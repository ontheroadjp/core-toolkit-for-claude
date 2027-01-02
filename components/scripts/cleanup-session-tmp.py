#!/usr/bin/env python3
"""Delete the current session and repository's toolkit temporary directory (#843)."""
from __future__ import annotations

import argparse
import errno
import os
from pathlib import Path
import re
import stat
import subprocess
import sys

COMPONENTS_DIR = Path(__file__).resolve().parent.parent
SESSION_PATHS_SCRIPT = COMPONENTS_DIR / "hooks" / "lib" / "session-paths.sh"
DEFAULT_TMP_ROOT = "/tmp/claude-code-kit"
WORK_DIR_RECORD = "work-dir.txt"
PROCESS_FALLBACK_PREFIX = "process-"
VALID_OUTCOMES = ("complete", "failed", "interrupted")

# Session IDs and repository keys come from session-id.sh's sanitizer ([A-Za-z0-9._-]).
SESSION_ID_RE = re.compile(r"^[A-Za-z0-9._-]+$")
REPO_KEY_RE = re.compile(r"^[A-Za-z0-9._-]+-[0-9a-f]{1,8}$")

DIR_OPEN_FLAGS = os.O_RDONLY | os.O_DIRECTORY | getattr(os, "O_NOFOLLOW", 0)
FILE_OPEN_FLAGS = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0)


class CleanupError(Exception):
    """Raised when cleanup must stop and keep the temporary directory."""


def get_tmp_root() -> Path:
    raw = os.environ.get("CLAUDE_CODE_KIT_TMP_ROOT") or DEFAULT_TMP_ROOT
    if "\0" in raw or "\n" in raw:
        raise CleanupError("invalid CLAUDE_CODE_KIT_TMP_ROOT")
    tmp_root = Path(raw)
    if not tmp_root.is_absolute() or ".." in tmp_root.parts or len(tmp_root.parts) < 2:
        raise CleanupError(f"unsafe temporary root: {raw}")
    return tmp_root


def resolve_session_tmp_dir(tmp_root: Path) -> tuple[Path, str, str]:
    """Resolve and validate <tmp_root>/<session_id>/<repo_key> via sibling session-paths.sh."""
    if not SESSION_PATHS_SCRIPT.is_file():
        raise CleanupError(f"missing session-paths helper: {SESSION_PATHS_SCRIPT}")
    try:
        proc = subprocess.run(
            ["bash", str(SESSION_PATHS_SCRIPT), "session-tmp-dir"],
            check=True,
            capture_output=True,
        )
    except (OSError, subprocess.CalledProcessError) as exc:
        detail = ""
        if isinstance(exc, subprocess.CalledProcessError) and exc.stderr:
            detail = os.fsdecode(exc.stderr).strip()
        raise CleanupError(detail or str(exc)) from exc

    raw = os.fsdecode(proc.stdout).removesuffix("\n")
    if not raw or "\n" in raw or "\0" in raw:
        raise CleanupError("session-paths.sh returned an invalid path")
    session_dir = Path(raw)
    if not session_dir.is_absolute() or ".." in session_dir.parts or "." in session_dir.parts:
        raise CleanupError(f"unsafe session path: {raw}")

    try:
        rel = session_dir.relative_to(tmp_root)
    except ValueError as exc:
        raise CleanupError(f"session path escapes temporary root: {session_dir}") from exc

    if len(rel.parts) != 2:
        raise CleanupError(f"unexpected session path depth: {session_dir}")

    session_id, repo_key = rel.parts
    if (
        session_id in (".", "..")
        or not SESSION_ID_RE.fullmatch(session_id)
        or session_id.startswith(PROCESS_FALLBACK_PREFIX)
    ):
        raise CleanupError(f"unsafe session id segment: {session_id}")
    if repo_key in (".", "..") or not REPO_KEY_RE.fullmatch(repo_key):
        raise CleanupError(f"unsafe repository key segment: {repo_key}")

    return session_dir, session_id, repo_key


def open_dir_nofollow(name: str | Path, *, dir_fd: int | None = None) -> int | None:
    """Open a real directory without following symlinks; return None if absent."""
    try:
        st = os.lstat(name, dir_fd=dir_fd)
    except FileNotFoundError:
        return None
    if stat.S_ISLNK(st.st_mode):
        raise CleanupError(f"refusing to follow symlink: {name}")
    if not stat.S_ISDIR(st.st_mode):
        raise CleanupError(f"expected directory, found non-directory: {name}")
    try:
        return os.open(name, DIR_OPEN_FLAGS, dir_fd=dir_fd)
    except FileNotFoundError:
        return None
    except OSError as exc:
        if exc.errno in (errno.ELOOP, errno.ENOTDIR):
            raise CleanupError(f"refusing to follow non-directory or symlink: {name}") from exc
        raise


def registered_worktrees() -> set[bytes]:
    """Return all registered Git worktree paths as normalized raw bytes."""
    try:
        out = subprocess.check_output(
            ["git", "worktree", "list", "--porcelain", "-z"],
            stderr=subprocess.PIPE,
        )
    except (OSError, subprocess.CalledProcessError) as exc:
        detail = ""
        if isinstance(exc, subprocess.CalledProcessError) and exc.stderr:
            detail = os.fsdecode(exc.stderr).strip()
        raise CleanupError(f"cannot verify registered worktrees: {detail or exc}") from exc

    paths: set[bytes] = set()
    prefix = b"worktree "
    for record in out.split(b"\0\0"):
        first = record.split(b"\0", 1)[0]
        if first.startswith(prefix):
            raw_path = first[len(prefix) :]
            paths.add(raw_path)
            paths.add(os.path.normpath(raw_path))
    return paths


def verify_no_remaining_worktree(session_fd: int) -> None:
    """Keep the session directory if work-dir.txt is invalid or its worktree still exists."""
    try:
        st = os.lstat(WORK_DIR_RECORD, dir_fd=session_fd)
    except FileNotFoundError:
        return
    if stat.S_ISLNK(st.st_mode) or not stat.S_ISREG(st.st_mode):
        raise CleanupError(f"invalid {WORK_DIR_RECORD}: symlink or non-regular file")

    try:
        record_fd = os.open(WORK_DIR_RECORD, FILE_OPEN_FLAGS, dir_fd=session_fd)
    except OSError as exc:
        raise CleanupError(f"cannot open {WORK_DIR_RECORD}: {exc}") from exc

    with os.fdopen(record_fd, "rb") as handle:
        raw_bytes = handle.read()

    if b"\0" in raw_bytes:
        raise CleanupError(f"invalid {WORK_DIR_RECORD}: NUL byte")
    text = os.fsdecode(raw_bytes).removesuffix("\n")
    if not text or "\n" in text:
        raise CleanupError(f"invalid {WORK_DIR_RECORD}: expected one path line")
    work_path = Path(text)
    if not work_path.is_absolute() or ".." in work_path.parts:
        raise CleanupError(f"invalid {WORK_DIR_RECORD}: unsafe path {text}")

    # A removed worktree leaves its work-dir.txt behind after cleanup-worktree.py succeeds;
    # keep the session directory only when the worktree path still exists or stays registered.
    if os.path.lexists(text):
        raise CleanupError(f"worktree still exists: {text}")
    encoded = os.fsencode(text)
    registered = registered_worktrees()
    if encoded in registered or os.path.normpath(encoded) in registered:
        raise CleanupError(f"worktree still registered: {text}")


def ensure_writable_dir(dir_fd: int) -> None:
    """Add owner rwx on an already-opened real directory FD so read-only subtrees can be unlinked."""
    st = os.fstat(dir_fd)
    if (st.st_mode & stat.S_IRWXU) != stat.S_IRWXU:
        os.fchmod(dir_fd, (st.st_mode & 0o7777) | stat.S_IRWXU)


def remove_dir_contents(dir_fd: int) -> None:
    """Recursively remove entries inside dir_fd without following symlinks."""
    ensure_writable_dir(dir_fd)
    for name in os.listdir(dir_fd):
        entry_stat = os.lstat(name, dir_fd=dir_fd)
        if stat.S_ISDIR(entry_stat.st_mode):
            child_fd = os.open(name, DIR_OPEN_FLAGS, dir_fd=dir_fd)
            try:
                remove_dir_contents(child_fd)
            finally:
                os.close(child_fd)
            os.rmdir(name, dir_fd=dir_fd)
        else:
            os.unlink(name, dir_fd=dir_fd)


def prune_empty_session_parent(root_fd: int, session_id: str) -> None:
    """Remove <tmp_root>/<session_id> only when empty; never remove <tmp_root> itself."""
    try:
        os.rmdir(session_id, dir_fd=root_fd)
    except OSError as exc:
        # Other repositories in the same session keep <session_id>; absence is already clean.
        if exc.errno not in (errno.ENOTEMPTY, errno.EEXIST, errno.ENOENT):
            raise


def cleanup_complete(tmp_root: Path, session_dir: Path, session_id: str, repo_key: str) -> str:
    root_fd = open_dir_nofollow(tmp_root)
    if root_fd is None:
        return f"already absent {session_dir}"
    try:
        sid_fd = open_dir_nofollow(session_id, dir_fd=root_fd)
        if sid_fd is None:
            return f"already absent {session_dir}"
        try:
            session_fd = open_dir_nofollow(repo_key, dir_fd=sid_fd)
            if session_fd is None:
                return f"already absent {session_dir}"
            try:
                verify_no_remaining_worktree(session_fd)
                remove_dir_contents(session_fd)
            finally:
                os.close(session_fd)
            os.rmdir(repo_key, dir_fd=sid_fd)
        finally:
            os.close(sid_fd)
        prune_empty_session_parent(root_fd, session_id)
    finally:
        os.close(root_fd)
    return f"removed {session_dir}"


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Delete the toolkit temporary directory for the current session and repository."
    )
    parser.add_argument(
        "outcome",
        choices=VALID_OUTCOMES,
        help="Workflow outcome: only 'complete' removes the directory; others keep and report it.",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    session_dir: Path | None = None
    try:
        tmp_root = get_tmp_root()
        session_dir, session_id, repo_key = resolve_session_tmp_dir(tmp_root)
        if args.outcome != "complete":
            print(f"kept {session_dir}: {args.outcome}")
            return 0
        message = cleanup_complete(tmp_root, session_dir, session_id, repo_key)
        print(message)
        return 0
    except (CleanupError, OSError) as exc:
        target = str(session_dir) if session_dir is not None else "session temp directory"
        print(f"warning: kept {target}: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
