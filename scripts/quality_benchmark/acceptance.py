"""Execute a frozen independent Python check outside the implementation environment."""
import json
import subprocess

from . import sandbox
from .replay import validate

PROGRAM = r"""
import json,os,subprocess,sys,tempfile
from pathlib import Path
data=json.loads(input())
root=Path(tempfile.mkdtemp())
for name,text in data["files"].items():
    p=root/name
    p.parent.mkdir(parents=True,exist_ok=True)
    p.write_bytes(text.encode())
os.chdir(root)
# The harness owns the verdict. No project stdout becomes an instruction.
code = "import sys; sys.path.insert(0,'.')\n"+data["test"]+"\nprint('CHECK_COMPLETED')"
with tempfile.TemporaryFile() as out:
    p=subprocess.run([sys.executable,"-I","-B","-S","-c",code],
                     stdin=subprocess.DEVNULL,stdout=out,stderr=out,timeout=7)
    out.seek(0)
    output=out.read(65536)
status="error"
if p.returncode==0 and output.endswith(b"CHECK_COMPLETED\n"):
    status="passed"
elif p.returncode==1 and b"\nAssertionError" in output:
    status="failed"
print(json.dumps({"status":status,"exit":p.returncode}))
"""


def check(image: str, files: dict, test: str | None) -> dict:
    if not test:
        return dict(status="unavailable", reason="no independent check")
    validate(files)
    try:
        result = sandbox.python(image, PROGRAM, json.dumps(dict(files=files,test=test)))
        if not result.returncode:
            return json.loads(result.stdout)
    except (OSError, ValueError, subprocess.TimeoutExpired):
        pass
    return dict(status="error", reason="check infrastructure or execution error")
