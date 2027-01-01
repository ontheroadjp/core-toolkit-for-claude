import os
import pytest

from scripts.quality_benchmark import sandbox, acceptance, codex_backend, replay


@pytest.mark.parametrize("name",["../a","/root","x/.git/log","dir/.env","a/config.json","logs/x"])
def test_paths(name):
    with pytest.raises(ValueError):
        replay.validate({name:"x"})


@pytest.mark.skipif(not os.getenv("BENCH_TEST_IMAGE"),reason="opt-in Docker")
def test_docker():
    image=os.environ["BENCH_TEST_IMAGE"]
    codex_backend.offline_check(dict(image=image,model="fixture",effort="medium"))
    probe=sandbox.python(image,r"""
import os,socket
from pathlib import Path
assert not any(k in os.environ for k in ["CODEX_HOME","OPENAI_API_KEY","GH_TOKEN"])
assert not any(Path(p).exists() for p in ["/run/benchmark-auth.json","/var/run/docker.sock",
                                        "/tmp/.git","/repo","/work"])
assert {name for _,name in socket.if_nameindex()}=={"lo"}
assert os.getuid()!=0
print("isolated")
""","")
    assert probe.stdout.strip()=="isolated" and not probe.returncode
    for code,status in [("assert False","failed"),("import bad_fixture","error"),
                        ("assert True","passed"),("import os; os._exit(0)","error")]:
        assert acceptance.check(image,{},code)["status"]==status
