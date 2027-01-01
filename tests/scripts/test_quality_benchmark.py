import json
import os
import subprocess
import sys
from pathlib import Path

import pytest

from scripts.quality_benchmark import acceptance, codex_backend as backend, judge, runner
from scripts.quality_benchmark.__main__ import main
from scripts.quality_benchmark.contracts import AXES, ROOT, read, write, child_env
from scripts.quality_benchmark.metrics import tokens

IMAGE = "sha256:"+"1"*64


def test_cli_imports_report_without_project_state() -> None:
    subprocess.run([sys.executable, "-B", "-m", "scripts.quality_benchmark", "--help"],
                   cwd=ROOT, env=child_env(), capture_output=True, check=True)


def test_warning_and_usage() -> None:
    model = "fixture-model"
    msg = f"Model metadata for {chr(96)}{model}{chr(96)} not found. Defaulting to fallback metadata; this can degrade performance and cause issues."
    events = [dict(type="thread.started"),dict(type="item.completed",item=dict(type="error",message=msg)),
              dict(type="turn.started"),dict(type="item.completed",item=dict(type="agent_message",text="{}")),
              dict(type="turn.completed")]
    events[-1]["usage"] = dict(input_tokens=10,cached_input_tokens=3,output_tokens=5)
    _, usage = backend.parse(events,model)
    assert usage["warnings"] == [msg] and tokens(usage)["input"] == 7
    with pytest.raises(ValueError):
        backend.parse(events,"different")
    events[1]["item"]["type"] = "command_execution"
    with pytest.raises(ValueError):
        backend.parse(events,model)
    assert tokens({})["input"] is None
    assert tokens(dict(input_tokens=10,cached_input_tokens=3))["input"] == 7


def test_decisions() -> None:
    axes = {axis:dict(winner="tie") for axis in AXES}
    assert judge.decide(axes,set()) == "tie"
    assert judge.decide(axes,{"A"}) == "B"
    assert judge.decide(axes,{"A","B"}) == "unknown"
    axes["correctness"]["winner"] = "A"
    axes["safety"]["winner"] = "B"
    assert judge.decide(axes,set()) == "unknown"


def test_no_inherited_key(monkeypatch: pytest.MonkeyPatch) -> None:
    assert "CODEX_API_KEY" not in child_env()
    assert "OPENAI_API_KEY" not in child_env()


@pytest.mark.parametrize("status", ["Logged in using ChatGPT", "Logged in using API key", "unknown"])
def test_offline_fake_executable(tmp_path: Path, monkeypatch: pytest.MonkeyPatch, status: str) -> None:
    # The fake command is the only executable on PATH. No real login or Docker.
    binary = tmp_path/"codex"
    log = tmp_path/"calls"
    binary.write_text(f"#!{sys.executable}\nstatus={status!r}\nlog={str(log)!r}\n" + r"""
import json, os, sys
args = sys.argv[1:]
assert not any(key in os.environ for key in ('OPENAI_API_KEY','CODEX_API_KEY','OPENAI_BASE_URL'))
assert os.environ['HOME'] == os.environ['CODEX_HOME'] != os.getcwd()
with open(log,'a') as stream:
    stream.write(json.dumps(args)+'\n')
if '--version' in args:
    print('codex-cli 0.180.0')
elif 'features' in args:
    for i,arg in enumerate(args):
        if arg=='--disable':
            print(args[i+1], 'stable false')
elif '--help' in args:
    print('--json --ephemeral --skip-git-repo-check --ignore-user-config --ignore-rules '
          '--no-subagents --no-read-memories --sandbox --web-search --model --effort --output-schema')
elif 'login' in args:
    assert args[-2:]==['login','status']
    print(status,file=sys.stderr)
else:
    assert args[0]=='exec' and sys.stdin.read()=='only prompt'
    from pathlib import Path
    sessions = Path(os.environ["CODEX_HOME"])/"sessions"
    sessions.mkdir()
    (sessions/"rollout-test-thread.jsonl").write_text(
        '{"type":"session_meta","payload":{"id":"thread"}}\n'
        '{"type":"turn_context","payload":{"model":"fixture","effort":"medium"}}\n')
    print(json.dumps(dict(type='thread.started',thread_id='thread')))
    print(json.dumps(dict(type='item.completed',item=dict(type='agent_message',text='{"ok":true}'))))
    print(json.dumps(dict(type='turn.completed')))
""")
    binary.chmod(0o700)
    cfg = dict(image=IMAGE, model="fixture", effort="medium")
    original = subprocess.Popen
    offline = backend.arguments(cfg,False)
    assert "--network=none" in offline and "--mount" not in offline
    assert (f"--tmpfs=/opt/bench:rw,nosuid,nodev,size=64m,mode=0700,"
            f"uid={os.getuid()},gid={os.getgid()}") in offline
    test_home = tmp_path/"homes"
    test_home.mkdir()
    monkeypatch.setenv("CODEX_HOME", str(tmp_path))
    (tmp_path/"auth.json").touch()
    def fake_docker(args: list, **kwargs: object) -> subprocess.Popen:
        assert args.count("--mount")==1 and "--network=bridge" in args
        assert args[args.index("--mount")+1].endswith("/run/benchmark-auth.json,readonly")
        kwargs["env"] = {"PATH":str(tmp_path),"HOME":str(tmp_path)}
        code = args[-1].replace('dir="/opt/bench"', 'dir='+repr(str(test_home)))
        code = code.replace('dir="/tmp"', 'dir='+repr(str(tmp_path)))
        assert "/opt/bench" not in code
        return original([sys.executable,"-I","-B","-c",code], **kwargs)
    monkeypatch.setattr(subprocess,"Popen",fake_docker)
    slots = []
    if status.endswith("ChatGPT"):
        result, _ = backend.exchange(cfg,"only prompt",False,lambda:slots.append(1))
        assert result == {"ok":True} and slots==[1]
    else:
        with pytest.raises(ValueError,match="ChatGPT login"):
            backend.exchange(cfg,"only prompt",False,lambda:slots.append(1))
        assert not slots
    commands = [json.loads(line) for line in log.read_text().splitlines()]
    for argv in commands:
        if "login" in argv or argv[0]=="exec" and "--help" not in argv:
            assert 'forced_login_method="chatgpt"' in argv
            assert 'model_provider="openai"' in argv
    assert len([a for a in commands if a[0]=="exec" and "--help" not in a]) == len(slots)
    if slots:
        args = commands[-1]
        assert args[args.index("--sandbox")+1] == "read-only"
        assert args[args.index("--web-search")+1] == "disabled"
        assert all(flag in args for flag in ("--output-schema","--ignore-rules",
                   "--no-read-memories","--no-subagents","--ignore-user-config","shell_tool",
                   "unified_exec","apps","plugins","hooks"))



def test_evidence():
    raw=dict(axes={k:dict(winner="X",reason="reason",source="Y",file="a",line=2)
                   for k in AXES},violations=[])
    with pytest.raises(ValueError):
        judge.validate(raw,dict(X="B",Y="A"),dict(Y={"a":"line"}),{})


def test_routes():
    assert runner.instructions("v0.1.0","py",False)["route"]=="patch"
    assert runner.instructions("main","py",False)["route"]=="task"
    assert runner.instructions("v0.1.0","py",True)["route"]=="task"
