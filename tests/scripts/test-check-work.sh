#!/usr/bin/env bash
set -euo pipefail

python3 -IB - "$(pwd)/components/scripts/check-work.py" <<'PY'
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

tmp = tempfile.TemporaryDirectory()
base = Path(tmp.name)
repo = base / "repo"
repo.mkdir()
os.chdir(repo)
os.environ["PATH"] = str(base) + os.pathsep + os.environ["PATH"]
gh = base / "gh"
gh.write_text("""#!/usr/bin/env python3
import json, os, sys
args = sys.argv[1:]
with open("../calls", "a") as log:
    print(json.dumps(args), file=log)
if args == ["repo", "view", "--json", "url"]:
    print('{"url":"https://github.com/o/r"}')
elif args[:2] == ["auth", "status"]:
    sys.exit(int(os.getenv("NO_AUTH", "0")))
elif args[:2] == ["api", "graphql"] and args[5].strip().startswith("query=query"):
    issue = json.loads(os.environ["ISSUES"]).get(args[-1].split("=")[1])
    if "after=more" in args:
        issue["subIssues"] = issue["next"]
    print(json.dumps({"data":{"repository":{"issue":issue}}}))
elif args == ["api","--hostname","github.com","--method","GET","repos/o/r/pulls?state=open&per_page=100","--paginate","--slurp"]:
    print(json.dumps([[], [{"title":"fix #1","head":{"ref":"fix"},"html_url":"pr","body":None}]]))
else:
    sys.exit(99)
""")
gh.chmod(0o755)


def git(*args):
    subprocess.run(["git", *args], check=True)


def snapshot():
    return {p: p.read_bytes() for p in repo.rglob("*") if p.is_file()}


def check(ok, *args):
    before = snapshot()
    result = subprocess.run([sys.executable, "-IB", sys.argv[1], *args], capture_output=True, text=True)
    assert before == snapshot(), args
    data = json.loads(result.stdout)
    assert result.returncode == int(not ok), (args, data)
    assert data["result"] == ("continue" if ok else "stop")
    assert bool(data["reasons"]) != ok
    return data


for bad in ["#0", "#01", "1", "#1 #1", "#1 #2 #3 #4", "--agent", "--agent x",
            "--no-container", "--no-worktree", "--agent codex --agent agy"]:
    assert "git" not in str(check(False, *bad.split())["reasons"])
assert not (base / "calls").exists()
check(False)
git("init", "-q")
assert "/init-docs" in str(check(False)["reasons"])
profile = Path("docs/.ai/repo.profile.json")
profile.parent.mkdir(parents=True)
profile.write_text("{}")
git("add", "docs")
git("-c", "user.name=fixture", "-c", "user.email=test-fixture.invalid", "commit", "-qm", "initial")
os.environ["NO_AUTH"] = "1"
assert "auth" in str(check(False)["reasons"])
del os.environ["NO_AUTH"]
data = check(True)
assert data["route"] == "without_issue" and not data["repository"]["linked"]
assert data["worker_agent"] == "claude" and not data["worker_agent_explicit"]
for agent in ["claude", "codex", "agy"]:
    data = check(True, "--agent", agent)
    assert data["worker_agent"] == agent and data["worker_agent_explicit"]
url = "https://github.com/o/r/issues/"
def node(n, state="OPEN"):
    return dict(number=n, title=str(n), url=url+str(n), state=state)


def connection(nodes):
    return dict(nodes=nodes, totalCount=len(nodes), pageInfo=dict(hasNextPage=False))


def issue(n, labels=(), blockers=(), children=(), body="", state="OPEN"):
    return dict(**node(n, state), body=body, parent=None,
                labels=connection([dict(name=s) for s in labels]),
                blocking=connection([]), blockedBy=connection([node(b) for b in blockers]),
                subIssues=connection([node(c) for c in children]))


def batch(ok, args, *issues):
    os.environ["ISSUES"] = json.dumps({i["number"]: i for i in issues})
    return check(ok, *args.split())


git("branch", "parent/1-work")
git("worktree", "add", "-q", "../linked", "parent/1-work")
os.chdir(base / "linked")
assert check(True)["repository"]["linked"]
os.chdir(repo)
a, b = issue(1), issue(2, blockers=[1])
data = batch(True, "#1 --agent agy #2 #3", a, b, issue(3))
assert data["route"] == "normal" and data["issues"][1]["blockedBy"]["nodes"] == [node(1)]
assert all(data["candidates"]["1"].values()) and not any(data["candidates"]["2"].values())
assert "wrong order" in str(batch(False, "#2 #1", a, b))
assert "outside" in str(batch(False, "#2", b))
assert str(batch(False, "#1 #2", issue(1, blockers=[2]), b)["reasons"]).count("cycle") == 2
assert "cycle" in str(batch(False, "#1", issue(1, blockers=[1])))
b["blockedBy"]["nodes"][0]["url"] = "https://github.com/o/other/issues/1"
batch(False, "#1 #2", a, b)
b["blockedBy"]["nodes"][0]["state"] = "CLOSED"
batch(True, "#2", b)
assert batch(True, "#1", issue(1, ["agenda"]))["route"] == "mtg"
assert batch(True, "#1", issue(1, ["agenda-x"]))["route"] == "normal"
errors = str(batch(False, "#1 #2 #3", issue(1, ["agenda"], state="CLOSED"),
                   issue(2, children=[5], body="- [ ] #6"))["reasons"])
for reason in ["#1: CLOSED", "/mtg #1", "#2: open", "#2: unfinished", "#3: missing"]:
    assert reason in errors, errors
for field in ["labels", "blockedBy", "blocking", "subIssues"]:
    broken = issue(1)
    broken[field]["totalCount"] = 2
    assert "incomplete" in str(batch(False, "#1", broken)["reasons"])

parent = issue(9, ["agenda"], children=[2, 3, 1, 4, 5, 6])
parent["subIssues"]["nodes"][-1]["state"] = "CLOSED"
parent["next"] = connection(parent["subIssues"]["nodes"][2:])
parent["next"]["totalCount"] = 6
parent["subIssues"]["nodes"] = parent["subIssues"]["nodes"][:2]
parent["subIssues"]["pageInfo"] = dict(hasNextPage=True, endCursor="more")
pending = issue(5, ["pending", "agenda"], children=[8])
data = batch(True, "#9", parent, a, issue(2, blockers=[1]), issue(3), issue(4), pending)
assert data["route"] == "parent"
summary = data["summary"]
assert summary["order"] == [3, 1, 2, 4] and summary["closed"] == 1
assert summary["eligible"] == 4 and summary["excluded"][0]["number"] == 5
batch(False, "#9", issue(9, children=[5]), pending)
errors = batch(False, "#9", parent, issue(1, blockers=[2]), issue(2, blockers=[1]),
               issue(3, ["agenda"], children=[7]), issue(4, blockers=[5]), pending)
assert errors["summary"]["order"] == []
for reason in ["cycle", "pending", "/mtg #3", "#3: open"]:
    assert reason in str(errors["reasons"])
for line in (base / "calls").read_text().splitlines():
    call = json.loads(line)
    if call[:2] == ["api", "graphql"]:
        assert call[5].startswith("query=query") and "mutation" not in call[5]
    else:
        assert call[:2] in [["repo", "view"], ["auth", "status"]] or call[3:5] == ["--method", "GET"]
print("PASS: read-only work preflight")
PY
