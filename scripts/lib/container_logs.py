"""Read-only export of container worker transcripts from their Docker volumes (issue #690).

container-worker.sh keeps each agent's conversations in the same named volume as its login. Only
the ``.jsonl`` files of the transcript directory leave the volume; the login never does.
"""

from __future__ import annotations

import shutil
import subprocess
import tarfile
import tempfile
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
LOGS_DIR_MISSING_EXIT_CODE = 3
# GNU tar exits with 1 when a file changed while it was read, as the log of a running worker does.
TAR_OK_EXIT_CODES = (0, 1)
TAR_SCRIPT = f'cd /volume && [ -d "$1" ] || exit {LOGS_DIR_MISSING_EXIT_CODE}; exec tar -cf - -- "$1"'


@dataclass(frozen=True)
class WorkerLogs:
    agent: str
    volume: str
    directory: str  # below the root of the volume

    @property
    def image_repository(self) -> str:
        return f"claude-code-kit-worker-{self.agent}"


def docker_lines(*arguments: str) -> list[str] | None:
    """Return the output lines of a Docker query, or None if Docker did not answer."""
    try:
        result = subprocess.run(
            ["docker", *arguments], capture_output=True, text=True, timeout=QUERY_TIMEOUT_SECONDS, check=False
        )
    except (OSError, subprocess.TimeoutExpired):
        return None
    return result.stdout.splitlines() if result.returncode == 0 else None


def read_volume(logs: WorkerLogs, image: str, archive: IO[bytes]) -> int | None:
    """Write the transcript directory to archive as tar. Return the exit code, None on a timeout."""
    command = [
        "docker", "run", "--rm", "--pull", "never", "--network", "none", "--read-only",
        "--cap-drop", "ALL", "--security-opt", "no-new-privileges",
        # volume-nocopy: Docker would otherwise fill an empty volume with files of the image.
        "--mount", f"type=volume,src={logs.volume},dst=/volume,readonly,volume-nocopy",
        "--entrypoint", "sh", image, "-c", TAR_SCRIPT, "sh", logs.directory,
    ]  # fmt: skip
    try:
        return subprocess.run(
            command,
            stdin=subprocess.DEVNULL,
            stdout=archive,
            stderr=subprocess.DEVNULL,
            timeout=READ_TIMEOUT_SECONDS,
            check=False,
        ).returncode
    except (OSError, subprocess.TimeoutExpired):
        return None


def extract_transcripts(archive: IO[bytes], destination: Path) -> int:
    count = 0
    with tarfile.open(fileobj=archive, mode="r:") as tar:
        for member in tar:
            if member.isfile() and member.name.endswith(".jsonl"):
                tar.extract(member, destination, filter="data")
                count += 1
    return count


def export_worker_logs(logs: WorkerLogs, destination: Path) -> str:
    """Copy the transcripts to destination, which must not exist yet, and return a status.

    destination exists afterwards only if the status is OK, so a partial copy is never used.
    """
    volumes = docker_lines("volume", "ls", "--format", "{{.Name}}")
    if volumes is None:
        return DOCKER_UNAVAILABLE
    # `docker run` would silently create a missing volume.
    if logs.volume not in volumes:
        return VOLUME_MISSING
    images = docker_lines("image", "ls", "--format", "{{.Repository}}:{{.Tag}}", logs.image_repository)
    if images is None:
        return DOCKER_UNAVAILABLE
    # Any version works, because only sh and tar are used.
    image = next((name for name in images if not name.endswith(":<none>")), None)
    if image is None:
        return IMAGE_MISSING

    with tempfile.TemporaryFile() as archive:
        exit_code = read_volume(logs, image, archive)
        if exit_code == LOGS_DIR_MISSING_EXIT_CODE:
            return NO_TRANSCRIPTS
        if exit_code not in TAR_OK_EXIT_CODES:
            return READ_FAILED
        archive.seek(0)
        try:
            destination.mkdir(mode=0o700, parents=True)
            count = extract_transcripts(archive, destination)
        except (OSError, tarfile.TarError):
            shutil.rmtree(destination, ignore_errors=True)
            return READ_FAILED
    if count == 0:
        shutil.rmtree(destination, ignore_errors=True)
        return NO_TRANSCRIPTS
    return OK
