"""Synthetic worker sessions only."""
import io
import json
import os
from pathlib import Path
import subprocess
import sys

import pytest

from scripts.quality_benchmark import history, runner, sandbox, report
from scripts.quality_benchmark.contracts import AXES, read, write, ROOT

IMAGE = "sha256:"+"1"*64
REQUEST = dict(request="Return a constant", supplements=["Use Python"], issue_snapshot=None)
TEST = "import app\nassert app.value == 2"


def invoke(repo,*args,data=None):
    return subprocess.run([sys.executable,"-IB",str(ROOT/"components/scripts/implementation-history.py"),
                           *args],cwd=repo,input=json.dumps(data),text=True,capture_output=True)


def event(kind,**payload):
    return json.dumps(dict(type=kind,payload=payload))+"\n"


@pytest.fixture
def target(tmp_path,monkeypatch):
    repo = tmp_path/"repo"
    repo.mkdir()
    monkeypatch.chdir(repo)
    monkeypatch.setenv("XDG_STATE_HOME",str(tmp_path/"history"))
    monkeypatch.setenv("HOME",str(tmp_path))
    git = lambda *args: history.git(repo,*args)
    git("init","-b","main")
    git("config","user.email","fixture@localhost")
    git("config","user.name","fixture")
    (repo/"app.py").write_text("value = 0\n")
    (repo/".env").write_text("EXCLUDED")
    (repo/"obsolete.py").write_text("old")
    (repo/"settings.json").write_text('{"password":"DO_NOT_SEND"}')
    (repo/"application.yml").write_text('"api_key": "DO_NOT_SEND"')
    (repo/"unneeded.py").write_text("# DO_NOT_SEND")
    git("add","app.py",".env","obsolete.py","settings.json","application.yml","unneeded.py")
    git("commit","-m","base")
    base = git("rev-parse","HEAD")
    assert invoke(repo,"begin","--session","chosen","--entry","work-multi","--issue","1",
                  "--base",base,"--save-input",data=REQUEST).returncode==0
    sessions = tmp_path/"sessions"
    sessions.mkdir()
    log = sessions/"rollout-test-chosen.jsonl"
    log.write_text(event("session_meta",id="chosen")+event("turn_context",model="planner",effort="low"))
    def observe(args,offset):
        return json.loads(subprocess.check_output([sys.executable,"-I","-c",history.OBSERVE,
                          args.session,str(offset)],cwd=tmp_path))
    monkeypatch.setattr(history,"observe",observe)
    for _ in range(2):
        for command in ("before","after"):
            monkeypatch.setattr(sys,"argv",["recorder",command,"--session","chosen","--seconds","2"])
            history.main()
            with log.open("a") as stream:
                model = "fixture" if command=="before" else "review"
                stream.write(event("turn_context",model=model,effort="medium"))
    (repo/"app.py").write_text("value = 2  # BASELINE_ONLY\n")
    git("commit","-am","implementation")
    head = git("rev-parse","HEAD")
    merge = git("commit-tree","HEAD^{tree}","-p",base,"-m","squash")
    git("update-ref","refs/heads/main",merge,head)
    assert invoke(repo,"finish","--session","chosen","--head",head,"--merge",merge).returncode==0
    return repo


def test_history(target,tmp_path):
    run,data = history.latest(target)
    assert data==REQUEST and run["model"]=="fixture" and len(run["turns"])==2
    assert run["entry"]=="work-multi"
    assert (history.directory(target)/"index.json").stat().st_mode & 0o077 == 0
    assert invoke(target,"begin","--session","later","--issue","2","--base","HEAD").returncode==0
    assert invoke(target,"finish","--session","later","--head","HEAD","--merge","HEAD").returncode==0
    with pytest.raises(ValueError):
        history.latest(target)
    assert not (history.directory(target)/"later.input.json").exists()


def test_advanced_main(target):
    (target/"later").write_text("unrelated")
    history.git(target,"add","later")
    history.git(target,"commit","-m","later")
    with pytest.raises(ValueError,match="advanced"):
        history.latest(target)


@pytest.mark.parametrize("field",["changed","model","missing","wrong-tree","gap"])
def test_reject_incomplete(target,field):
    path = history.directory(target)/"index.json"
    index = read(path)
    run = index["runs"]["chosen"]
    if field=="changed":
        run["changed"]=True
    elif field=="model":
        run["turns"][0]["values"]=[["other","medium"]]
    elif field=="missing":
        run["turns"][0]["values"]=[["fixture",None]]
    elif field=="wrong-tree":
        run["tree"]="bad"
    else:
        index["completed"].append("missing")
    write(path,index)
    with pytest.raises((KeyError,ValueError)):
        history.latest(target)


def test_secret(target):
    data = dict(REQUEST,request="password: fixture")
    assert invoke(target,"begin","--session","unsafe","--base","HEAD","--issue","3",
                  "--save-input",data=data).returncode
    assert not (history.directory(target)/"unsafe.input.json").exists()


@pytest.mark.parametrize("code,hint", [("return 2","return(２)"),("X=3","X = 3"),
                                      ("return True","the answer is affirmative"),
                                      ("return 1","例: `RETURN ( １ );`"),
                                      ("return answer","例: return(answer);")])
def test_untrusted_guidance(code: str,hint: str) -> None:
    kit=runner.instructions("v0.1.0","py",False)
    kit["excerpts"][0]["text"] += hint
    with pytest.raises(ValueError):
        runner.guard_guidance(kit,"+"+code)


def test_changed_compatible_guidance(target,tmp_path,monkeypatch,capsys):
    from scripts.quality_benchmark.__main__ import main

    kit=tmp_path/"kit"
    commands=kit/"commands"
    commands.mkdir(parents=True)
    history.git(kit,"init","-b","third")
    (commands/"coding-general.md").write_text("## 原則\nPrefer explicit return and pass statements.\n")
    (commands/"task.md").write_text("## Step 3: 実装\n境界をテストする。\n")
    history.git(kit,"add","commands")
    history.git(kit,"-c","user.name=fixture","-c","user.email=fixture@localhost","commit","-m","third")
    monkeypatch.setattr(runner,"ROOT",kit)
    out=tmp_path/"experiment"
    monkeypatch.setattr(sys,"argv",["bench","prepare","--repo",str(target),"--out",str(out),
        "--ref","third","--image",IMAGE,"--allow-local","--source","app.py"])
    main()
    shown=capsys.readouterr().out
    m=runner.manifest(out)
    guidance=m["toolkit"]
    assert history.commit(kit,"third") in shown and runner.digest(guidance) in shown
    assert all(row["text"] in shown for row in guidance["excerpts"])
    runner.guard_guidance(guidance,"+def run():\n+    pass\n+    return\n+    )\n+}")
    args=["bench","run","--out",str(out),"--approve",runner.ticket(m,"run")]
    calls=[]
    monkeypatch.setattr(runner,"run",lambda *a:calls.append(a))
    for extra in ([],["--reviewed-guidance","stale"]):
        monkeypatch.setattr(sys,"argv",args+extra)
        with pytest.raises(SystemExit):
            main()
    assert not calls
    monkeypatch.setattr(sys,"argv",args+["--reviewed-guidance",runner.digest(guidance)])
    main()
    assert len(calls)==1


def test_config_rejected(target,tmp_path):
    with pytest.raises(ValueError):
        history.safe('{"password": "fixture"}')
    with pytest.raises(ValueError):
        runner.freeze(tmp_path/"out",target,"main",IMAGE,"py",None,sources={"app.py","settings.json"})
    assert not (tmp_path/"out").exists()


@pytest.mark.skipif(not os.getenv("BENCH_TEST_IMAGE"),reason="opt-in Docker")
def test_volume_observation(target):
    import uuid
    import re

    image=os.environ["BENCH_TEST_IMAGE"]
    assert re.fullmatch("sha256:[a-f0-9]{64}",image)
    volume="benchmark-fixture-"+uuid.uuid4().hex
    subprocess.run(["docker","volume","create",volume],check=True)
    try:
        head=history.git(target,"rev-parse","HEAD")
        base=history.git(target,"rev-parse","HEAD^")
        for session in ("success","empty","missing"):
            common=["--session",session]
            args=[*common,"--image",image,"--volume",volume]
            assert invoke(target,"begin",*common,"--issue","2","--base",base,
                          "--save-input",data=REQUEST).returncode==0
            def append(text: str) -> None:
                subprocess.run(["docker","run","--rm","-i","--pull=never","--network=none",
                                "--read-only","--user=0","--cap-drop=ALL","--mount",
                                f"type=volume,src={volume},dst=/logs","--entrypoint=python3",image,
                                "-I","-c","import pathlib,sys; p=pathlib.Path('/logs/sessions'); "
                                "p.mkdir(exist_ok=True); "
                                "open(p/('rollout-test-'+sys.argv[1]+'.jsonl'),'a').write(sys.stdin.read())",
                                session],input=text,text=True,check=True)
            if session=="missing":
                assert invoke(target,"before",*args).returncode!=0
            else:
                append(event("session_meta",id=session))
                for prior in ("planner","reviewer"):
                    append(event("turn_context",model=prior,effort="low"))
                    assert invoke(target,"before",*args).returncode==0
                    if session=="success":
                        append(event("turn_context",model="fixture",effort="high"))
                    assert invoke(target,"after",*args,"--seconds","1").returncode==0
            assert invoke(target,"finish",*common,"--head",head,"--merge",head).returncode==0
            if session=="success":
                run,_=history.latest(target)
                assert (run["model"],run["effort"],len(run["turns"]))==("fixture","high",2)
            else:
                with pytest.raises(ValueError):
                    history.latest(target)
    finally:
        subprocess.run(["docker","volume","rm",volume],check=True)


def test_restore(target):
    events = event("event_msg",type="user_message",message=REQUEST["request"])
    events += event("event_msg",type="user_message",message="Use Python")
    data = history.restored(io.StringIO(events))
    assert history.latest(target,data)[1]==REQUEST
    with pytest.raises(ValueError):
        history.latest(target,dict(data,supplements=["later correction"]))
    with pytest.raises(ValueError):
        history.restored(io.StringIO(events+event("event_msg",type="agent_message")))


def test_limit(target,tmp_path,monkeypatch):
    out=tmp_path/"out"
    runner.freeze(out,target,"main",IMAGE,"py",None,sources={"app.py"})
    m=runner.manifest(out)
    calls=[]
    def more(*args):
        answer,usage=fake_exchange(calls)(*args)
        return dict(answer,done=False,operations=[]),usage
    monkeypatch.setattr(runner.codex_backend,"exchange",more)
    monkeypatch.setattr(runner.codex_backend,"offline_check",lambda cfg:None)
    monkeypatch.setattr(sandbox,"python",local)
    for _ in range(2):
        with pytest.raises(ValueError,match="eight"):
            runner.run(out,m,runner.ticket(m,"run"))
    assert calls==[False]*8


def test_shared_identity(target, tmp_path, monkeypatch):
    expected = history.directory(target)
    original = history.git
    def linked(repo,*args):
        if "--git-common-dir" in args:
            return str(target/".git")
        return str(repo)
    monkeypatch.setattr(history,"git",linked)
    assert history.directory(tmp_path/"linked")==expected
    monkeypatch.setattr(history,"git",original)
    (target/"link").symlink_to("app.py")
    history.git(target,"add","link")
    tree=history.git(target,"write-tree")
    with pytest.raises(ValueError,match="symlink"):
        runner.replay.snapshot(target,tree)


def fake_exchange(calls):
    def fake(cfg,prompt,judge,reserve):
        reserve()
        calls.append(judge)
        if judge:
            assert "fixture" not in prompt and "supplements" in prompt
            answer=dict(axes={k:dict(winner="tie",reason="same value",source="X",file="app.py",
                                     line=1) for k in AXES},violations=[])
        else:
            assert "BASELINE_ONLY" not in prompt and "EXCLUDED" not in prompt
            assert "DO_NOT_SEND" not in prompt and "settings.json" not in prompt
            steps=json.loads(prompt)["steps"]
            ops=[("read","app.py","")] if not steps else [
                ("write","app.py","value = 2\n"),("delete","obsolete.py",""),("write","new","new")]
            answer=dict(plan="implement",operations=[dict(op=o,path=p,text=t) for o,p,t in ops],
                        done=bool(steps))
        return answer,dict(observed_model="fixture",observed_effort="medium")
    return fake


def local(image,program,data):
    return subprocess.run([sys.executable,"-I","-B","-S","-c",program],
                          input=data,text=True,capture_output=True,timeout=12)


@pytest.mark.parametrize("docker",[False,pytest.param(True,marks=pytest.mark.skipif(
    not os.getenv("BENCH_TEST_IMAGE"),reason="opt-in Docker"))])
def test_full_flow(target,tmp_path,monkeypatch,docker):
    if not docker:
        monkeypatch.setattr(sandbox,"python",local)
    calls=[]
    monkeypatch.setattr(runner.codex_backend,"exchange",fake_exchange(calls))
    monkeypatch.setattr(runner.codex_backend,"offline_check",lambda cfg:None)
    out=tmp_path/"out"
    runner.freeze(out,target,"v0.1.0",os.environ["BENCH_TEST_IMAGE"] if docker else IMAGE,"py",TEST,
                  sources={"app.py","obsolete.py"})
    assert "DO_NOT_SEND" not in (out/"manifest.json").read_text()
    m=runner.manifest(out)
    with pytest.raises(ValueError,match="approval"):
        runner.run(out,m,None)
    assert not calls
    permit=runner.ticket(m,"run")
    result=runner.run(out,m,permit)
    assert "obsolete.py" not in result["files"] and result["files"]["new"]=="new"
    runner.run(out,m,None)
    for _ in range(2):
        checks=runner.machine(out,m)
        assert all(row["status"]=="passed" for row in checks["checks"].values())
    report.generate(out,m)
    assert read(out/"summary.json")["assessment"] is None
    with pytest.raises(ValueError):
        runner.evaluate(out,m,permit)
    assert calls==[False,False]
    runner.evaluate(out,m,runner.ticket(m,"evaluate",checks))
    runner.evaluate(out,m,None)
    report.generate(out,m)
    assert calls==[False,False,True]
    assert "Decision: tie" in (out/"report.md").read_text()
    for name in ("order","checks","B"):
        p=out/(name+".json")
        write(p,dict(read(p),data={}))
        with pytest.raises(ValueError):
            report.generate(out,m)


def test_uncertain(target,tmp_path,monkeypatch):
    out=tmp_path/"out"
    runner.freeze(out,target,"main",IMAGE,"py",None,sources={"app.py"})
    m=runner.manifest(out)
    monkeypatch.setattr(runner.codex_backend,"offline_check",lambda cfg:None)
    def lost(cfg,prompt,judge,reserve):
        reserve()
        raise TimeoutError
    monkeypatch.setattr(runner.codex_backend,"exchange",lost)
    with pytest.raises(TimeoutError):
        runner.run(out,m,runner.ticket(m,"run"))
    with pytest.raises(ValueError,match="uncertain"):
        runner.run(out,m,runner.ticket(m,"run"))
