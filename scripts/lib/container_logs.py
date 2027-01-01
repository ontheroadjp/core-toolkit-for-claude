"""Read-only access to container worker transcripts in their Docker volumes (issue #690).

container-worker.sh keeps each agent's conversations in the same named volume as its login. Only
the ``.jsonl`` files of the transcript directory leave the volume; the login never does.
"""

from __future__ import annotations

import shutil
import subprocess
import tarfile
import threading
from collections import deque
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path
from typing import IO

OK = "ok"
DOCKER_UNAVAILABLE = "docker_unavailable"
VOLUME_MISSING = "volume_missing"
IMAGE_MISSING = "image_missing"
NO_TRANSCRIPTS = "no_transcripts"
READ_FAILED = "read_failed"

QUERY_TIMEOUT_SECONDS = 30
READ_TIMEOUT_SECONDS = 600
DRAIN_CHUNK_BYTES = 1024 * 1024
STDERR_TAIL_LINES = 5
STDERR_TAIL_CHARACTERS = 500
LOGS_DIR_MISSING_EXIT_CODE = 3
# GNU tar exits with 1 when a file changed while it was read, as the log of a running worker does.
TAR_OK_EXIT_CODES = (0, 1)
TAR_SCRIPT = f'cd /volume && [ -d "$1" ] || exit {LOGS_DIR_MISSING_EXIT_CODE}; exec tar -cf - -- "$1"'

# Gets each transcript while the archive is at its position, so it must read the member at once.
TranscriptHandler = Callable[[tarfile.TarFile, tarfile.TarInfo], None]


@dataclass(frozen=True)
class WorkerLogs:
    agent: str
    volume: str
    directory: str  # below the root of the volume

    @property
    def image_repository(self) -> str:
        return f"claude-code-kit-worker-{self.agent}"


@dataclass(frozen=True)
class ReadResult:
    status: str
    error: str | None = None  # the cause of READ_FAILED; the other statuses name their cause


def describe(error: Exception) -> str:
    return f"{type(error).__name__}: {error}"


def docker_lines(*arguments: str) -> list[str] | None:
    """Return the output lines of a Docker query, or None if Docker did not answer."""
    try:
        result = subprocess.run(
            ["docker", *arguments], capture_output=True, text=True, timeout=QUERY_TIMEOUT_SECONDS, check=False
        )
    except (OSError, subprocess.TimeoutExpired):
        return None
    return result.stdout.splitlines() if result.returncode == 0 else None


def read_command(logs: WorkerLogs, image: str) -> list[str]:
    return [
        "docker", "run", "--rm", "--pull", "never", "--network", "none", "--read-only",
        "--cap-drop", "ALL", "--security-opt", "no-new-privileges",
        # volume-nocopy: Docker would otherwise fill an empty volume with files of the image.
        "--mount", f"type=volume,src={logs.volume},dst=/volume,readonly,volume-nocopy",
        "--entrypoint", "sh", image, "-c", TAR_SCRIPT, "sh", logs.directory,
    ]  # fmt: skip


def handle_transcripts(archive: IO[bytes], handle: TranscriptHandler) -> int:
    count = 0
    with tarfile.open(fileobj=archive, mode="r|") as tar:
        for member in tar:
            if member.isfile() and member.name.endswith(".jsonl"):
                handle(tar, member)
                count += 1
    return count


def stream_transcripts(command: list[str], handle: TranscriptHandler) -> ReadResult:
    """Pass the transcripts in the tar output of command to handle.

    The archive is never stored: the logs are larger than what /tmp can be expected to hold (issue #797).
    """
    try:
        process = subprocess.Popen(
            command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE
        )
    except OSError as exc:
        return ReadResult(READ_FAILED, describe(exc))
    assert process.stdout is not None and process.stderr is not None

    timed_out = threading.Event()

    def stop() -> None:
        timed_out.set()
        process.kill()

    timer = threading.Timer(READ_TIMEOUT_SECONDS, stop)
    # Read beside stdout, because a full stderr pipe would block the command.
    stderr_tail: deque[bytes] = deque(maxlen=STDERR_TAIL_LINES)
    stderr_reader = threading.Thread(target=stderr_tail.extend, args=(process.stderr,), daemon=True)
    count = 0
    error: OSError | tarfile.TarError | None = None
    with process.stdout, process.stderr:
        timer.start()
        stderr_reader.start()
        try:
            try:
                count = handle_transcripts(process.stdout, handle)
            except (OSError, tarfile.TarError) as exc:
                error = exc
            # Closing the pipe early would make the command fail and hide its own exit code.
            while process.stdout.read(DRAIN_CHUNK_BYTES):
                pass
            exit_code = process.wait()
        finally:
            timer.cancel()
            process.kill()  # does nothing after a normal end
            process.wait()
            stderr_reader.join()

    if timed_out.is_set():
        return ReadResult(READ_FAILED, f"timed out after {READ_TIMEOUT_SECONDS} seconds")
    if isinstance(error, OSError):
        return ReadResult(READ_FAILED, describe(error))
    # Checked before TarError, because a command that fails also leaves a broken archive.
    if exit_code == LOGS_DIR_MISSING_EXIT_CODE:
        return ReadResult(NO_TRANSCRIPTS)
    if exit_code not in TAR_OK_EXIT_CODES:
        stderr = b"".join(stderr_tail).decode("utf-8", errors="replace").strip()[-STDERR_TAIL_CHARACTERS:]
        return ReadResult(READ_FAILED, f"docker run exited with {exit_code}: {stderr or 'no error output'}")
    if error is not None:
        return ReadResult(READ_FAILED, describe(error))
    return ReadResult(OK if count else NO_TRANSCRIPTS)


def read_worker_logs(logs: WorkerLogs, handle: TranscriptHandler) -> ReadResult:
    """Pass each transcript to handle. Unless the status is OK, the caller must discard what it got."""
    volumes = docker_lines("volume", "ls", "--format", "{{.Name}}")
    if volumes is None:
        return ReadResult(DOCKER_UNAVAILABLE)
    # `docker run` would silently create a missing volume.
    if logs.volume not in volumes:
        return ReadResult(VOLUME_MISSING)
    images = docker_lines("image", "ls", "--format", "{{.Repository}}:{{.Tag}}", logs.image_repository)
    if images is None:
        return ReadResult(DOCKER_UNAVAILABLE)
    # Any version works, because only sh and tar are used.
    image = next((name for name in images if not name.endswith(":<none>")), None)
    if image is None:
        return ReadResult(IMAGE_MISSING)
    return stream_transcripts(read_command(logs, image), handle)


def export_worker_logs(logs: WorkerLogs, destination: Path) -> ReadResult:
    """Copy the transcripts to destination, which must not exist yet.

    destination exists afterwards only if the status is OK, so a partial copy is never used.
    """

    def copy(tar: tarfile.TarFile, member: tarfile.TarInfo) -> None:
        destination.mkdir(mode=0o700, parents=True, exist_ok=True)
        tar.extract(member, destination, filter="data")

    result = read_worker_logs(logs, copy)
    if result.status != OK:
        shutil.rmtree(destination, ignore_errors=True)
    return result
