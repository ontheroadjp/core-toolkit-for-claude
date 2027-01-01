"""Host-only implementation ledger, shared by linked worktrees."""
from typing import TextIO
import argparse
import fcntl
import json
import os
import re
import subprocess
import sys
from pathlib import Path

from .contracts import ROOT, child_env, digest, read, write


def git(repo: Path, *args: str) -> str:
    return subprocess.check_output(["git", "--no-replace-objects", *args], cwd=repo,
                                   env=child_env(), text=True).rstrip("\n")


def commit(repo: Path, ref: str) -> str:
    return git(repo, "rev-parse", "--verify", "--end-of-options", ref+"^{commit}")


def directory(repo: Path) -> Path:
    common = Path(git(repo, "rev-parse", "--path-format=absolute", "--git-common-dir")).resolve()
    state = Path(os.environ.get("XDG_STATE_HOME") or Path.home()/".local/state").resolve()
    root = state/"claude-code-kit"/"implementation-history"/digest(str(common))
    for base in (common, ROOT, Path(git(repo, "rev-parse", "--show-toplevel"))):
        if root.resolve().is_relative_to(base.resolve()):
            raise ValueError("history must be outside repository")
    return root


def safe(text: str) -> str:
    if not isinstance(text, str) or "\0" in text or re.search(
        r"(?i)-----BEGIN .*PRIVATE KEY|(?:sk-|gh[pousr]_|github_pat_|AKIA)[\w-]{8,}|"
        r"bearer\s+\S+|(?:token|secret|password|passwd|api[_-]?key|authorization|"
        r"credential|private[_-]?key|access[_-]?key|passphrase)[\"']?\s*[:=]|"
        r"://[^/\s]+:[^/\s]+@|(?m:^[A-Z_]{3,}=)", text
    ):
        raise ValueError("unsafe input")
    return text


def original(data: dict) -> dict:
    if set(data) != {"request", "supplements", "issue_snapshot"} or not isinstance(
            data["supplements"], list) or not safe(data["request"]).strip():
        raise ValueError("invalid original input")
    for text in data["supplements"]:
        safe(text)
    if data["issue_snapshot"] is not None:
        safe(data["issue_snapshot"])
    return data


def restored(stream: TextIO) -> dict:
    """Consume only explicitly exported, ordered user events. Never scan session files."""
    rows = [json.loads(line) for line in stream]
    if not rows or rows[0].get("type") != "event_msg":
        raise ValueError("missing request event")
    texts = []
    for row in rows:
        payload = row["payload"]
        if row["type"] != "event_msg" or payload["type"] != "user_message":
            raise ValueError("expected only user messages")
        texts.append(safe(payload["message"]))
    return original(dict(request=texts[0], supplements=texts[1:], issue_snapshot=None))


# Run inside a networkless container. Emit only the offset or observed settings.
OBSERVE = r"""
import json,sys
from pathlib import Path
session, offset = sys.argv[1:]
path, = Path("sessions").glob("**/rollout-*-"+session+".jsonl")
with path.open("rb") as f:
    meta = json.loads(f.readline())
    if meta["type"]!="session_meta" or meta["payload"]["id"]!=session:
        sys.exit(2)
    if offset=="start":
        print(path.stat().st_size)
    else:
        f.seek(int(offset))
        values = []
        for line in f:
            row=json.loads(line)
            if row["type"]=="turn_context":
                p=row["payload"]
                values.append([p.get("model"),p.get("effort")])
        print(json.dumps(values))
"""


def observe(args: argparse.Namespace, offset: int | str) -> int | list:
    command = ["docker", "run", "--rm", "--network=none", "--read-only", "--pull=never",
               "--cap-drop=ALL", "--security-opt=no-new-privileges", "--workdir=/logs",
               "--mount", f"type=volume,src={args.volume},dst=/logs,readonly",
               "--entrypoint=python3", args.image, "-I", "-c", OBSERVE, args.session, str(offset)]
    return json.loads(subprocess.check_output(command, env=child_env(), timeout=25,
                                              stderr=subprocess.DEVNULL))


def record(args: argparse.Namespace) -> None:
    repo = Path.cwd()
    root = directory(repo)
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    index = root/"index.json"
    with (root/"lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        state = read(index) if index.exists() else dict(schema=1, runs={}, completed=[])
        runs = state["runs"]
        key = args.session
        if not re.fullmatch(r"[a-zA-Z0-9_-]{1,100}", key):
            raise ValueError("invalid session")
        if args.action == "begin":
            if key in runs or not args.issue or not args.base:
                raise ValueError("duplicate or incomplete run")
            runs[key] = dict(session=key, issue=args.issue, entry=args.entry, agent=args.agent,
                             base=commit(repo, args.base), toolkit=commit(ROOT, "HEAD"),
                             turns=[], state="active", changed=args.changed, input=None)
            write(index, state)
            if args.save_input or args.fingerprint_input:
                data = original(json.load(sys.stdin))
                if args.save_input:
                    write(root/(key+".input.json"), data)
                runs[key]["input"] = digest(data)
        elif args.action in ("before", "after") and key not in runs:
            return
        else:
            run = runs[key]
            if run["state"] != "active":
                raise ValueError("sealed run")
            if args.action == "before":
                if "offset" in run:
                    raise ValueError("unfinished turn")
                run["offset"] = None
                write(index, state)
                run["offset"] = observe(args, "start")
            elif args.action == "after":
                values = observe(args, run.pop("offset"))
                run["turns"].append(dict(values=values, seconds=args.seconds))
            elif args.action == "abort":
                run["state"] = "aborted"
            elif args.action == "finish":
                head = commit(repo, args.head)
                merge = commit(repo, args.merge)
                run.update(state="completed", head=head, merge=merge,
                           tree=git(repo, "rev-parse", head+"^{tree}"),
                           changed=args.changed or run["changed"], sequence=len(state["completed"])+1)
                state["completed"].append(key)
        write(index, state)


def latest(repo: Path, restore: dict | None = None) -> tuple[dict, dict]:
    root = directory(repo)
    index = read(root/"index.json")
    if not index["completed"] or any(r["state"]=="active" for r in index["runs"].values()):
        raise ValueError("missing or unresolved completion")
    key = index["completed"][-1]
    run = index["runs"][key]
    if (run["state"] != "completed" or run["sequence"] != len(index["completed"])
            or key != run["session"] or run["changed"] or run["agent"] != "codex"
            or "offset" in run or not run["turns"] or not run["input"]):
        raise ValueError("latest implementation is not reproducible")
    settings = set()
    for turn in run["turns"]:
        if not turn["values"]:
            raise ValueError("missing implementation turn")
        settings.update(tuple(pair) for pair in turn["values"])
    (model, effort), = settings
    if not model or not effort:
        raise ValueError("unknown effective model or effort")
    data = original(read(root/(key+".input.json")) if restore is None else restore)
    if digest(data) != run["input"]:
        raise ValueError("input mismatch")
    main = commit(repo, "refs/heads/main")
    merge, base = run["merge"], run["base"]
    if (git(repo, "rev-list", "--parents", "-1", merge).split() != [merge, base]
            or git(repo, "rev-parse", merge+"^{tree}") != run["tree"]
            or git(repo, "merge-base", base, run["head"]) != base
            or git(repo, "rev-parse", run["head"]+"^{tree}") != run["tree"]):
        raise ValueError("cannot verify squash merge")
    # No classification of unrecorded later commits by subject or timestamp.
    if main != merge:
        raise ValueError("main advanced; latest implementation cannot be proven")
    return dict(run, main=main, model=model, effort=effort), data


def main() -> None:
    os.umask(0o077)
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=["begin","before","after","finish","abort"])
    parser.add_argument("--session", required=True)
    for name in ("base","volume","image","head","merge"):
        parser.add_argument("--"+name)
    parser.add_argument("--agent", required=False, default="codex")
    parser.add_argument("--entry", choices=["work","work-multi"], default="work")
    parser.add_argument("--issue", type=int)
    parser.add_argument("--seconds", type=int)
    parser.add_argument("--changed", action="store_true")
    consent = parser.add_mutually_exclusive_group()
    consent.add_argument("--save-input", action="store_true")
    consent.add_argument("--fingerprint-input", action="store_true")
    record(parser.parse_args())
