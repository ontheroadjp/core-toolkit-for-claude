"""Regenerate reports without model access."""
from pathlib import Path

from .contracts import digest, write
from .runner import candidate, evidence_for, verified


def cell(value: object) -> str:
    if value is None:
        return "—"
    if isinstance(value,float):
        return f"{value:.2f}"
    return str(value).replace("|",r"\|").replace("\n"," ").replace("<","&lt;")


def total(rows: list[dict], key: str) -> int | float | None:
    if not rows or any(r.get(key) is None for r in rows):
        return None
    return sum(row[key] for row in rows)


def generate(out: Path, m: dict) -> None:
    evidence = evidence_for(out,m)
    rows = candidate(out,m)["events"]
    a = m["history"]
    assessment = None
    if (out/"assessment.json").exists():
        assessment = verified(out/"assessment.json")
        if assessment["evidence"]!=digest(evidence):
            raise ValueError("checks changed since review")
        if verified(out/"order.json")!=assessment["result"]["order"]:
            raise ValueError("changed order")
    quality = assessment["result"] if assessment else None
    fields = ("seconds","tool_seconds","tools","input","cache_read","cache_write","output",
              "reviews","corrections","errors","stops","retries","compactions")
    efficiency = dict(A=dict({k:total(a["turns"],k) for k in fields},execs=len(a["turns"])),
                      B=dict({k:total(rows,k) for k in fields},execs=len(rows),reviews=0,retries=0))
    write(out/"summary.json",dict(checks=evidence["checks"],assessment=assessment,
                                  efficiency=efficiency,manifest=digest(m)))
    lines = [f"# Implementation #{a['issue']}",f"Base {a['base']} · head {a['head']}",
             f"Squash {a['merge']} · pinned main {a['main']}",
             f"A toolkit {a['toolkit']} · B {m['toolkit']['sha']} ({m['toolkit']['route']})",
             f"Observed {a['model']} / {a['effort']} · excluded files {m['excluded']}",
             "Original input verified by digest. See manifest for assets and selection.",
             "## Quality","Common Python assertions" if m["test"] else "No common check",
             "|Side|Common check|","|---|---|"]
    for side,c in evidence["checks"].items():
        lines.append(f"|{side}|{cell(c['status'])} {cell(c.get('reason',''))}|")
    if quality:
        lines.extend([f"X = {quality['order']['X']}, Y = {quality['order']['Y']}",
                      "Decision: "+quality["winner"],"|Axis|Decision|Evidence|Reason|","|---|---|---|---|"])
        for name,item in list(quality["axes"].items())+[("Violation",v) for v in quality["violations"]]:
            loc = f"{item['source']} {cell(item['file'])}:{item['line']}"
            lines.append(f"|{name}|{item.get('winner','DQ')}|{loc}|{cell(item['reason'])}|")
        lines.append("Disqualified: "+(", ".join(quality["disqualified"]) or "none"))
    else:
        lines.append("No AI review. No axis votes or winner.")
    lines.extend(["## Efficiency","A writable resumes vs B isolated calls including startup. "
                  "Seconds cover different work. — means unavailable.",
                  "|Metric|A|B|","|---|---|---|"])
    for name in efficiency["A"]:
        lines.append(f"|{name}|{cell(efficiency['A'][name])}|{cell(efficiency['B'][name])}|")
    lines.append("## Follow-up")
    if quality:
        for name,v in quality["axes"].items():
            if v["winner"] in ("A","B"):
                lines.append(f"- {name} at {cell(v['file'])}:{v['line']} — {cell(v['reason'])}. "
                             "Check whether the cited behavior depends on the selected instructions "
                             "by adding a focused regression case before changing those instructions.")
    if evidence["checks"]["A"]!=evidence["checks"]["B"]:
        lines.append("Check outcomes differ. Isolate the failing assertion and compare its inputs "
                     "against the original request before attributing the gap to guidance.")
    lines.append("One sample. No PR, delivery, parallel planning or external services in B. "
                 "Native tool restrictions, incomplete anonymity, project test integrity, "
                 "omitted files and provider updates limit inference. Costs unknown.")
    write(out/"report.md","\n".join(lines)+"\n")
