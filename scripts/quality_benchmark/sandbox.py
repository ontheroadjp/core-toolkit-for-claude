import re
import subprocess

from .contracts import child_env


def python(image: str, program: str, data: str) -> subprocess.CompletedProcess:
    if not re.fullmatch("sha256:[a-f0-9]{64}", image):
        raise ValueError("immutable local Docker image required")
    args = ["docker", "run", "--rm", "-i", "--pull=never", "--network=none",
            "--cap-drop=ALL", "--security-opt=no-new-privileges", "--read-only",
            "--pids-limit=16", "--cpus=1", "--memory=256m", "--user=65534:65534",
            "--workdir=/tmp", "--tmpfs=/tmp:rw,nosuid,nodev,noexec,size=8m,mode=1777",
            "--entrypoint=/usr/bin/timeout", image, "10", "/usr/bin/env", "-i",
            "PATH=/usr/local/bin:/usr/bin:/bin", "python3", "-I", "-B", "-S", "-c", program]
    return subprocess.run(args, input=data, capture_output=True, text=True, timeout=30,
                          env=child_env())
