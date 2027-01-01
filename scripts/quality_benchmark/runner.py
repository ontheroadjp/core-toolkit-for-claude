"""Freeze one target, replay only B and optionally adjudicate saved evidence."""
from pathlib import Path
import json
import re
import secrets
import subprocess
import time

from . import acceptance, codex_backend, history, judge, metrics, replay
from .contracts import ROOT, child_env, digest, read, write

PACKAGE = ROOT/"scripts/quality_benchmark"

def git(*args: str) -> str:
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True, env=child_env())


SELECTION = ("Both revisions: coding-general and language principles in full without "
             "fenced examples; Phase 1 Step 3 implementation/verification sentences; "
             "when present, Feature implementation/verification and the core rules for "
             "domain modeling, boundary validation, typing, behavioral tests and proof. "
             "Exclude approval, Git, delivery and local operations.")


def select(name: str, source: str) -> list:
    selected = []
    section = ""
    fenced = False
    for number, raw in enumerate(source.splitlines(), 1):
        line = raw.strip()
        if line.startswith("```"):
            fenced = not fenced
            continue
        if fenced or not line or line == "---":
            continue
        if line.startswith("#"):
            section = line.lstrip("# ").strip()
        if "coding-" in name:
            if not selected and not line.startswith("## 原則"):
                continue
        elif name.startswith("principles/"):
            if line.startswith("## "):
                break
        elif name.startswith("playbooks/"):
            if not section.startswith(("実装", "検証", "完了の証拠")) or line.startswith("#"):
                continue
        else:
            if not section.startswith("Step 3:") or line.startswith("#"):
                continue
            if line.startswith("3.1 "):
                line = line.rstrip("。").split("。")[-1]
            line = line.replace("（ユーザー確認不要）", "")
            if not re.search("修正|変更を実施|テスト|検証|設計判断|原則", line):
                continue
        if "coding-" not in name and re.search(
                r"承認|ブランチ|commit|コミット|配送|git |push|PR |CI |Step 3\.0|レビュー|hooks/|\.py\)|docs-sync|判断を仰ぐ", line, re.I):
            continue
        selected.append(dict(path=name, line=number, text=line, hash=digest(line)))
    if not selected:
        raise ValueError(f"no applicable guidance in {name}")
    return selected


def instructions(ref: str, language: str, issue: bool) -> dict:
    sha = git("rev-parse", "--verify", "--end-of-options", ref+"^{commit}").strip()
    paths = set(git("ls-tree", "-r", "--name-only", sha, "--",
                    "commands", "components/commands").splitlines())
    prefix = "components/" if "components/commands/task.md" in paths else ""
    patch = not issue and prefix+"commands/patch.md" in paths
    selections = ["commands/coding-general.md", *([f"commands/coding-{language}.md"] if language else []),
                  "commands/patch.md" if patch else "commands/task.md"]
    if not patch:
        selections.append("playbooks/feature.md")
        selections.extend(f"principles/{key}.md" for key in (
            "model-the-domain", "boundary-discipline", "type-system-discipline",
            "test-behavior-not-implementation", "prove-it-works"))
    excerpts = []
    for name in selections:
        path = prefix+name
        if not name.startswith("commands/") and not git("ls-tree", sha, "--", path):
            continue
        for excerpt in select(name, git("show", sha+":"+path)):
            excerpts.append(dict(excerpt, path=path))
    return dict(ref=ref, sha=sha, route="patch" if patch else "task",
                selection=SELECTION, excerpts=excerpts, hash=digest(excerpts))



def guard_guidance(kit: dict, language: str, issue: bool, delta: str) -> None:
    import unicodedata

    def normalize(text: str) -> str:
        return re.sub(r"[\W_]", "", unicodedata.normalize("NFKC",text).casefold())

    guidance = history.safe("\n".join(x["text"] for x in kit["excerpts"]))
    normalized = normalize(guidance)
    for line in delta.splitlines():
        if not line.startswith("+") or line.startswith("+++ b/"):
            continue
        code = line[1:].split("#",1)[0].split("//",1)[0].strip()
        if code and (not normalize(code) or normalize(code) in normalized):
            raise ValueError("possible answer in toolkit")
    # A ref may move or change unrelated files. Never accept arbitrary prose from it.
    for trusted in ("b3d7d3b3d442ff0bebe9f078ac8a9dc99b9026fc",
                    "69d61ebd71ab828b7e8e1ea48830ae0fde9116db"):
        reference = instructions(trusted,language,issue)
        if (kit["route"]==reference["route"] and
                [(e["path"],e["text"]) for e in kit["excerpts"]] ==
                [(e["path"],e["text"]) for e in reference["excerpts"]]):
            return
    raise ValueError("unverified toolkit guidance")


def freeze(out: Path, repo: Path, ref: str, image: str, language: str, test: str | None,
           restore: dict | None = None, *, sources: set[str]) -> None:
    record, request = history.latest(repo, restore)
    cfg = dict(image=image, **codex_backend.options(record["model"], record["effort"]))
    codex_backend.arguments(cfg, False)
    base, omitted = replay.snapshot(repo,record["base"],sources)
    if not sources or set(base)!=sources:
        raise ValueError("explicit reviewed source paths required")
    added = history.git(repo,"diff","--no-renames","--diff-filter=A","--name-only",
                        record["base"],record["main"]).splitlines()
    actual, other = replay.snapshot(repo,record["main"],sources.union(added))
    if omitted != other or actual == base:
        raise ValueError("incomplete or empty baseline")
    for change in history.git(repo,"diff","--raw","--no-renames",record["base"],record["main"]).splitlines():
        if "100755" in change.split("\t")[0]:
            raise ValueError("executable change outside text contract")
    kit = instructions(ref,language,request["issue_snapshot"] is not None)
    delta = judge.diff(base,actual)
    guard_guidance(kit,language,request["issue_snapshot"] is not None,delta)
    if test:
        compile(history.safe(test),"<common>","exec")
    frozen = dict(schema=3, location=str(out), history=record, request=request, toolkit=kit,
                  base=base, A=actual, excluded=len(omitted), cfg=cfg, test=test)
    if any(out.is_relative_to(p) for p in (ROOT,repo,history.directory(repo))):
        raise ValueError("external output required")
    out.mkdir(mode=0o700,parents=True)
    seal(out/"manifest.json",frozen)
    write(out/"A.diff",delta)


def seal(path: Path, data: dict) -> None:
    write(path,dict(data=data,sha256=digest(data)))


def verified(path: Path) -> dict:
    obj = read(path)
    if digest(obj["data"]) != obj["sha256"]:
        raise ValueError("changed artifact")
    return obj["data"]


def manifest(out: Path) -> dict:
    m = verified(out/"manifest.json")
    if m["location"] != str(out) or m["schema"] != 3:
        raise ValueError("wrong experiment")
    return m


def ticket(m: dict, phase: str, evidence: dict | None = None) -> str:
    return digest([phase,m,evidence])


def ask(out: Path, m: dict, label: str, payload: dict, approval: str | None, evidence: dict | None = None) -> dict:
    phase = "evaluate" if label=="judge" else "run"
    expected = ticket(m,phase,evidence)
    prompt = json.dumps(payload,ensure_ascii=False)
    key = digest([expected,label,prompt])
    path = out/(label+".json")
    marker = out/(label+".reserved")
    if path.exists():
        saved = verified(path)
        if saved["key"] != key or marker.read_text()!=key:
            raise ValueError("input or reservation mismatch")
        return saved
    if marker.exists():
        raise ValueError("uncertain launch; never resend")
    if approval != expected:
        raise ValueError("separate approval required for "+phase+" "+expected)
    codex_backend.offline_check(m["cfg"])

    def reserve() -> None:
        with marker.open("x") as stream:
            stream.write(key)
            stream.flush()
            import os
            os.fsync(stream.fileno())

    start = time.monotonic()
    answer, usage = codex_backend.exchange(m["cfg"],prompt,phase=="evaluate",reserve)
    if (usage["observed_model"],usage["observed_effort"]) != (m["cfg"]["model"],m["cfg"]["effort"]):
        raise ValueError("effective settings mismatch")
    history.safe(json.dumps(answer,ensure_ascii=False))
    saved = dict(key=key,answer=answer,usage=usage,seconds=time.monotonic()-start)
    seal(path,saved)
    return saved


def run(out: Path, m: dict, approval: str | None) -> dict:
    if (out/"B.json").exists():
        return candidate(out,m)
    payload = dict(request=m["request"],instructions="\n".join(
        x["text"] for x in m["toolkit"]["excerpts"]),files=sorted(m["base"]),steps=[],
        protocol="Use supplied implementation guidance only. No delivery, network or native tools. "
        "Up to 8 rounds. Return plan, operations (max 20) and done. Each operation has op, "
        "relative path and text. list directory (empty for root); read file (text=character "
        "offset or empty); write full text; delete file; test path runs a Python assertion "
        "script from your tree after edits. Empty strings for unused fields. Inspect and verify before done.")
    files = m["base"]
    events = []
    for number in range(1,9):
        saved = ask(out,m,f"step-{number}",payload,approval)
        answer = saved["answer"]
        started = time.monotonic()
        ops = answer["operations"]
        files, notes = replay.operate(m["cfg"]["image"],files,ops)
        tests = [op["path"] for op in ops if op["op"]=="test"]
        if len(tests)>1:
            raise ValueError("one local check per step")
        local = acceptance.check(m["cfg"]["image"],files,files.get(tests[0])) if tests else None
        events.append(dict(step=number,tools=len(ops),test=local,seconds=saved["seconds"],
                           tool_seconds=time.monotonic()-started,**metrics.tokens(saved["usage"])))
        write(out/"events.jsonl","".join(json.dumps(e)+"\n" for e in events))
        if answer["done"] is True:
            if files == m["base"]:
                raise ValueError("no implementation")
            result = dict(manifest=digest(m),files=files,events=events)
            seal(out/"B.json",result)
            return result
        payload["steps"].append(dict(answer=answer,notes=notes,test=local))
    raise ValueError("eight launches exhausted")


def candidate(out: Path, m: dict) -> dict:
    result = verified(out/"B.json")
    if result["manifest"]!=digest(m):
        raise ValueError("wrong candidate")
    replay.validate(result["files"])
    return result


def machine(out: Path, m: dict) -> dict:
    result = candidate(out,m)
    trees = dict(A=m["A"],B=result["files"])
    checks = {s:acceptance.check(m["cfg"]["image"],t,m["test"]) for s,t in trees.items()}
    for side, tree in trees.items():
        write(out/(side+".diff"),judge.diff(m["base"],tree))
    evidence = dict(candidate=digest(result),checks=checks)
    seal(out/"checks.json",evidence)
    return evidence


def evidence_for(out: Path, m: dict) -> dict:
    evidence = verified(out/"checks.json")
    if evidence["candidate"]!=digest(candidate(out,m)):
        raise ValueError("stale checks")
    return evidence


def evaluate(out: Path, m: dict, approval: str | None) -> None:
    evidence = evidence_for(out,m)
    if approval!=ticket(m,"evaluate",evidence) and not (out/"judge.json").exists():
        raise ValueError("independent review approval required")
    path = out/"order.json"
    if not path.exists():
        if (out/"judge.reserved").exists():
            raise ValueError("lost mapping")
        seal(path,dict(zip("XY",secrets.choice(("AB","BA")))))
    order = verified(path)
    if set(order)!={"X","Y"} or set(order.values())!={"A","B"}:
        raise ValueError("invalid mapping")
    sides = dict(A=m["A"],B=candidate(out,m)["files"])
    trees = {alias:sides[side] for alias,side in order.items()}
    names = {name for tree in trees.values() for name in set(tree)|set(m["base"])
             if tree.get(name)!=m["base"].get(name)}
    payload = dict(rubric=judge.RUBRIC,request=m["request"],
                   base={k:m["base"][k] for k in sorted(names) if k in m["base"]},
                   changes={k:judge.diff(m["base"],v) for k,v in trees.items()},
                   checks={alias:evidence["checks"][side] for alias,side in order.items()})
    judge.anonymous(json.dumps(payload,ensure_ascii=False))
    saved = ask(out,m,"judge",payload,approval,evidence)
    result = judge.validate(saved["answer"],order,dict(trees,base=payload["base"]),evidence["checks"])
    seal(out/"assessment.json",dict(evidence=digest(evidence),result=result,
                                  usage=saved["usage"],seconds=saved["seconds"]))
