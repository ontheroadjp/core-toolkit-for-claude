"""Subscription-only Codex exec. Only the CLI accesses the read-only login."""
import json
import os
import re
import selectors
import subprocess
from collections.abc import Callable
from pathlib import Path

from .contracts import child_env

VERSION = "codex-cli 0.180.0"
STDIN_LIMIT = 48 * 1024
DISABLED = ("shell_tool", "apps", "plugins", "hooks", "multi_agent", "multi_agent_v2")
LOGIN = ['-c', 'forced_login_method="chatgpt"', '-c', 'model_provider="openai"',
         '-c', 'cli_auth_credentials_store="file"']

# Running in an empty tmpfs keeps project/user settings out of both invocations.
# No prompt is supplied until this same container has verified the login.
WORKER = r"""
import json, os, subprocess, sys, tempfile
from pathlib import Path

params = json.loads(input())
# Codex refuses to install its helper aliases under the system temporary directory.
home = Path(tempfile.mkdtemp(dir="/opt/bench"))
env = dict(HOME=str(home), CODEX_HOME=str(home), PATH=os.environ["PATH"],
           LANG="C.UTF-8", TMPDIR="/tmp")
os.chdir(tempfile.mkdtemp(dir="/tmp"))
def cli(args, data="", timeout=15):
    result = subprocess.run(["codex", *args], env=env, input=data, capture_output=True,
                            text=True, timeout=timeout)
    if result.returncode:
        sys.exit(2)
    return result

version = cli(["--version"])
if "Cannot create Codex helper binaries" in version.stderr:
    sys.exit(7)
if version.stdout.strip() != params["version"]:
    sys.exit(3)
flags = [arg for key in params["disabled"] for arg in ("--disable", key)]
flags.extend(["--disable", "unified_exec"])
states = {row.split()[0]:row.split()[-1] for row in
          cli(flags+["features","list"]).stdout.splitlines() if row.strip()}
if any(states.get(key)!="false" for key in params["disabled"]):
    sys.exit(4)
help_text = cli(["exec","--help"]).stdout
required = params["flags"] + ["--model", "--effort", "--output-schema"]
if any(option not in help_text for option in required if option.startswith("--")):
    sys.exit(5)
if not params["live"]:
    print("compatible")
    sys.exit(0)
(home/"auth.json").symlink_to("/run/benchmark-auth.json")
status = cli([*params["login"], "login", "status"])
if (status.stdout+status.stderr).strip() != "Logged in using ChatGPT":
    sys.exit(6)
(home/"schema.json").write_text(json.dumps(params["schema"]))
print("ready", flush=True)
prompt = json.loads(input())
result = cli(["exec", *flags, *params["login"], *params["flags"], "--model",params["model"],
              "--effort",params["effort"],"--output-schema",str(home/"schema.json"),"-"],
             prompt, 180)
events = [json.loads(line) for line in result.stdout.splitlines() if line]
thread, = [row["thread_id"] for row in events if row["type"]=="thread.started"]
if not thread or not thread.replace("-","").isalnum():
    sys.exit(8)
log, = (home/"sessions").glob("**/rollout-*-"+thread+".jsonl")
with log.open() as stream:
    meta = json.loads(next(stream))
    if meta["type"]!="session_meta" or meta["payload"]["id"]!=thread:
        sys.exit(8)
    turns = [row["payload"] for row in map(json.loads, stream) if row["type"]=="turn_context"]
if not turns or any(t.get("model")!=params["model"] or t.get("effort")!=params["effort"]
                    for t in turns):
    sys.exit(8)
print(result.stdout, end="")
"""


def options(model: str, effort: str) -> dict:
    if not re.fullmatch(r"[a-zA-Z0-9][\w.-]{0,99}", model) or effort not in ("minimal","low","medium","high","xhigh"):
        raise ValueError("explicit model and supported effort required")
    return dict(agent=VERSION, model=model, effort=effort, login="ChatGPT",
                max_exec={"run":8,"evaluate":1}, stdin_bytes_limit=STDIN_LIMIT, exec_timeout_seconds=180)


def structure(fields: dict) -> dict:
    return dict(type="object", properties=fields, required=list(fields), additionalProperties=False)


def schema(judge: bool) -> dict:
    from .contracts import AXES
    string = {"type":"string"}
    if not judge:
        operation = structure(dict(op=dict(type="string",enum=["list","read","write","delete","test"]),
                                   path=string, text=string))
        return structure(dict(plan=string, operations=dict(type="array",items=operation),
                              done=dict(type="boolean")))
    evidence = dict(reason=string, source=dict(type="string",enum=["X","Y"]),
                    file=string, line=dict(type="integer"))
    axis = structure(dict(evidence, source=dict(type="string",enum=["X","Y","base"]),
                          winner=dict(type="string",enum=["X","Y","tie","unknown"])))
    return structure(dict(axes=structure({name:axis for name in AXES}),
                          violations=dict(type="array",items=structure(evidence))))


def arguments(cfg: dict, live: bool) -> list[str]:
    image = cfg["image"]
    if not re.fullmatch("sha256:[0-9a-f]{64}", image):
        raise ValueError("immutable local image required")
    args = ["docker","run","--rm","-i","--pull=never","--read-only","--cap-drop=ALL",
            "--security-opt=no-new-privileges","--pids-limit=128","--memory=1g","--cpus=2",
            "--user",f"{os.getuid()}:{os.getgid()}","--workdir=/tmp",
            "--tmpfs=/tmp:rw,nosuid,nodev,size=128m,mode=1777",
            f"--tmpfs=/opt/bench:rw,nosuid,nodev,size=64m,mode=0700,uid={os.getuid()},gid={os.getgid()}"]
    if live:
        home = Path(os.environ.get("CODEX_HOME") or Path.home()/".codex")
        auth = home/"auth.json"
        if not auth.is_absolute() or "," in str(auth) or auth.is_symlink() or not auth.is_file():
            raise ValueError("regular local file-backed ChatGPT login required")
        args += ["--network=bridge","--mount",
                 f"type=bind,src={auth},dst=/run/benchmark-auth.json,readonly"]
    else:
        args += ["--network=none"]
    return [*args,"--entrypoint=/usr/bin/timeout",image,"245","python3","-I","-c",WORKER]


def params(cfg: dict, live: bool, judge: bool = False) -> str:
    options(cfg["model"],cfg["effort"])
    return json.dumps(dict(version=VERSION, disabled=DISABLED, live=live, login=LOGIN,
        model=cfg["model"], effort=cfg["effort"], schema=schema(judge),
        flags=["--json","--skip-git-repo-check","--ignore-user-config",
               "--ignore-rules","--no-subagents","--no-read-memories","--sandbox","read-only",
               "--web-search","disabled"]))+"\n"


def offline_check(cfg: dict) -> None:
    proc = subprocess.run(arguments(cfg,False), input=params(cfg,False), env=child_env(),
                          text=True, capture_output=True, timeout=65)
    if proc.returncode == 7:
        raise ValueError("Codex helper binaries unavailable: check CODEX_HOME outside /tmp")
    if proc.returncode or proc.stdout.strip() != "compatible":
        raise ValueError("incompatible offline Codex image")


def parse(events: list, model: str) -> tuple[dict, dict]:
    messages, warnings, completed = [], [], []
    fallback = (f"Model metadata for {chr(96)}{model}{chr(96)} not found. Defaulting to fallback "
                "metadata; this can degrade performance and cause issues.")
    for event in events:
        kind = event["type"]
        if kind == "turn.completed":
            completed.append(event.get("usage") or {})
        elif kind in ("item.started","item.completed"):
            item = event["item"]
            if (kind=="item.completed" and item["type"]=="error"
                    and item.get("message")==fallback and not warnings):
                warnings.append(fallback)
            elif item["type"] not in ("reasoning","agent_message"):
                raise ValueError("unexpected native action or error")
            elif kind=="item.completed" and item["type"]=="agent_message":
                messages.append(item["text"])
        elif kind not in ("thread.started","turn.started"):
            raise ValueError("unexpected CLI event")
    if len(messages)!=1 or len(completed)!=1:
        raise ValueError("expected one completed answer")
    usage = {k:completed[0].get(k) for k in ("input_tokens","cached_input_tokens","output_tokens")}
    if any(v is not None and (type(v) is not int or v<0) for v in usage.values()):
        raise ValueError("invalid token count")
    if (usage["input_tokens"] is not None and usage["cached_input_tokens"] is not None
            and usage["cached_input_tokens"] > usage["input_tokens"]):
        raise ValueError("invalid cached input")
    answer = json.loads(messages[0])
    if not isinstance(answer,dict):
        raise ValueError("expected JSON object")
    return answer, dict(usage,warnings=warnings)


def exchange(cfg: dict, prompt: str, judge: bool, reserve: Callable[[], None]) -> tuple[dict,dict]:
    if len(prompt.encode()) > STDIN_LIMIT:
        raise ValueError("CLI stdin limit exceeded")
    with subprocess.Popen(arguments(cfg,True), stdin=subprocess.PIPE,stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL,env=child_env(),text=True) as proc:
        try:
            proc.stdin.write(params(cfg,True,judge))
            proc.stdin.flush()
            with selectors.DefaultSelector() as selector:
                selector.register(proc.stdout,selectors.EVENT_READ)
                if not selector.select(65) or proc.stdout.readline().strip() != "ready":
                    raise ValueError("ChatGPT login or CLI checks failed before launch")
            reserve()
            output, _ = proc.communicate(json.dumps(prompt)+"\n",timeout=190)
            if proc.returncode:
                raise ValueError("Codex failed; check login freshness outside benchmark; no resend")
            answer, usage = parse([json.loads(line) for line in output.splitlines() if line],cfg["model"])
            return answer, dict(usage, observed_model=cfg["model"], observed_effort=cfg["effort"])
        finally:
            if proc.poll() is None:
                proc.kill()
