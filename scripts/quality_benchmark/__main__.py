"""Manual commands. Only run and evaluate have a route to Codex."""
import argparse
import json
import os
from pathlib import Path
import sys

from . import codex_backend, history, report, runner


def main() -> None:
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__,allow_abbrev=False)
    parser.add_argument("action",choices=["prepare","preflight","run","check","evaluate","report"])
    parser.add_argument("--out",type=Path,required=True)
    parser.add_argument("--approve")
    parser.add_argument("--reviewed-guidance",help="digest of instructions reviewed for B")
    parser.add_argument("--repo",type=Path)
    parser.add_argument("--image")
    parser.add_argument("--ref")
    parser.add_argument("--language",choices=["py","sh","js","ts","react","nextjs"],default="")
    parser.add_argument("--test",type=Path)
    parser.add_argument("--source",action="append",help="reviewed base source path, repeat as needed")
    parser.add_argument("--allow-local",action="store_true")
    restore = parser.add_mutually_exclusive_group()
    restore.add_argument("--restore-stdin",action="store_true")
    restore.add_argument("--restore-events",action="store_true")
    args = parser.parse_args()
    out = args.out.resolve()
    if args.action=="prepare":
        if not (args.repo and args.image and args.ref and args.allow_local):
            parser.error("prepare requires --repo --image --ref and permission --allow-local")
        data = json.load(sys.stdin) if args.restore_stdin else None
        if args.restore_events:
            data = history.restored(sys.stdin)
        runner.freeze(out,args.repo.resolve(),args.ref,args.image,args.language,
                      args.test.read_text() if args.test else None,data,sources=set(args.source or []))
    m = runner.manifest(out)
    if args.action=="preflight":
        codex_backend.offline_check(m["cfg"])
    if args.action in ("prepare","preflight"):
        print("Target",m["history"]["issue"],m["history"]["main"],"Toolkit",m["toolkit"]["sha"])
        print(m["cfg"],"common check",bool(m["test"]),"excluded",m["excluded"])
        kit = m["toolkit"]
        runner.guard_guidance(kit,runner.judge.diff(m["base"],m["A"]))
        for row in kit["excerpts"]:
            print(row["path"],row["line"],json.dumps(row["text"],ensure_ascii=False))
        print("Review SHA and excerpts before authorizing B. If uncertain, stop.")
        print("Guidance",runner.digest(kit))
        print("B approval",runner.ticket(m,"run"))
    elif args.action=="run":
        if not (out/"B.json").exists():
            runner.guard_guidance(m["toolkit"],runner.judge.diff(m["base"],m["A"]))
            if args.reviewed_guidance!=runner.digest(m["toolkit"]):
                parser.error("review the pinned SHA and complete excerpts in preflight first")
        runner.run(out,m,args.approve)
    elif args.action=="check":
        evidence = runner.machine(out,m)
        print(evidence["checks"],"review approval",runner.ticket(m,"evaluate",evidence))
    elif args.action=="evaluate":
        runner.evaluate(out,m,args.approve)
    else:
        report.generate(out,m)


if __name__=="__main__":
    try:
        main()
    except (KeyError,ValueError,OSError,TypeError) as error:
        sys.exit(f"Stopped ({type(error).__name__}). Check completeness, integrity and approval.")
