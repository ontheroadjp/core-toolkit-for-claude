"""Parent-side review preparation, verification and delivery (#833)."""
from __future__ import annotations

import argparse
import fcntl
import json
import re
import shutil
import subprocess
import sys
import tempfile
from dataclasses import asdict, dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
KEYS = "1_completion 2_scope 3_tests 4_docs 5_conventions 6_security_privacy".split()
SHA = r"[0-9a-f]{40}"
MARKER = "<!-- review-merge:result:v1 -->\n```text\n"
HISTORY = re.compile(re.escape(MARKER) + r"reviewer_backend: [^\n]+\nreviewed_head_sha: ("
                     + SHA + r")\nverdict: (?:approve|changes_requested)\ncriteria:\n")
LIMIT = 3
RETRIES = 3


def require(ok: object, reason: str) -> None:
    if not ok:
        raise ValueError(reason)


def run(*args: str) -> str:
    result = subprocess.run(args, capture_output=True, text=True)
    require(result.returncode == 0, "failed: " + " ".join(args[:3]))
    return result.stdout


def comments(url: str) -> dict[str, str]:
    rows = json.loads(run("gh", "pr", "view", url, "--json", "comments"))["comments"]
    require(isinstance(rows, list), "missing comments")
    own = {}
    for row in sorted(rows, key=lambda c: c["createdAt"]):
        require(type(row["viewerDidAuthor"]) is bool and isinstance(row["id"], str)
                and row["id"] and isinstance(row["body"], str)
                and isinstance(row["createdAt"], str) and row["createdAt"], "invalid comment")
        if row["viewerDidAuthor"]:
            own[row["id"]] = row["body"].replace("\r", "")
    return own


@dataclass
class Delivery:
    url: str
    mode: str
    stage: str = "new"
    rounds: int = 0
    misses: int = 0
    head: str = ""
    before: list[str] = field(default_factory=list)
    backend: str = ""
    result: str = ""
    attempts: int = 0

    def current(self) -> bool:
        head = run("gh", "pr", "view", self.url, "--json", "headRefOid",
                   "--jq", ".headRefOid").strip()
        require(re.fullmatch(SHA, head), "invalid current head")
        return head == self.head

    def save(self, path: Path) -> None:
        tmp = path.with_suffix(".tmp")
        tmp.write_text(json.dumps(asdict(self)))
        tmp.replace(path)


def history(folder: Path, d: Delivery, own: dict[str, str], rebut: bool) -> str:
    for body in reversed(list(own.values())):
        match = HISTORY.match(body)
        if match:
            break
    else:
        return "initial + rebuttals" if rebut else "initial"
    (folder / "previous-review.md").write_text(body)
    old = match[1]
    if old == d.head:
        return "rebuttals" if rebut else "rerun"
    try:
        run("git", "fetch", "origin", d.head)
        run("git", "merge-base", "--is-ancestor", old, d.head)
        patch = run("git", "diff", old, d.head)
    except ValueError as exc:
        return f"full review ({exc})"
    (folder / "fix-diff.patch").write_text(patch)
    return "fix + rebuttals" if rebut else "fix"


def rules(folder: Path) -> str:
    coding = folder / "coding"
    coding.mkdir()
    missing = []
    for name in "general sh py js ts react nextjs".split():
        file = f"coding-{name}.md"
        try:
            content = (ROOT / "commands" / file).read_bytes()
        except OSError:
            missing.append(file)
        else:
            (coding / file).write_bytes(content)
    index = folder / "principles/INDEX.md"
    if (ROOT / "principles/INDEX.md").is_file():
        shutil.copytree(ROOT / "principles", index.parent)
    return (f"{coding}/ available: {sorted(p.name for p in coding.iterdir())}, "
            f"unavailable: {missing}\n{index}: {'available' if index.exists() else '未導入'}")


def prepare(base: Path, d: Delivery, agent: str) -> None:
    fallback = d.mode == "standalone" and d.stage == "ready" and d.backend == "agy" and agent == "sub-agent"
    require(fallback or d.stage in ("new", "retry", "posted", "malformed"), "round already active or stopped")
    require(d.rounds < LIMIT, "review limit reached")
    view = json.loads((base / "pr-view.full.json").read_text())
    info = json.loads((base / "context.json").read_text())
    require(set(info) == {"issue", "approved_plan", "rebuttals"}
            and all(isinstance(v, str) and v.strip() for v in info.values()), "invalid context")
    require(isinstance(view["body"], str) and isinstance(view["title"], str)
            and view["url"] == d.url and str(view["number"]) == d.url.split("/")[-1]
            and view["state"] == "OPEN" and view["isDraft"] is False
            and view["isCrossRepository"] is False and view["baseRefName"] == "main",
            "wrong PR or not ready")
    d.head = view["headRefOid"]
    require(re.fullmatch(SHA, d.head), "invalid head")
    require(agent in ("claude", "codex", "agy", "sub-agent"), "invalid reviewer")
    d.backend = agent
    d.result = ""
    d.attempts = 0
    body = view["body"]
    view["body"] = re.sub(r"^## (?:Playbook and principles|Plan Second Opinion)[ \t\r]*$"
                          r".*?(?=^## |\Z)", "", body, flags=re.M | re.S)
    # Keep only the public PR projection even if the caller requested extra fields.
    folder = Path(tempfile.mkdtemp(prefix="review-", dir=base))
    (folder / "pr-view.json").write_text(json.dumps(
        {key: view[key] for key in ("url", "number", "title", "body", "headRefOid",
                                    "baseRefName", "headRefName")}, ensure_ascii=False))
    own = comments(d.url)
    d.before = list(own)
    kind = history(folder, d, own, info["rebuttals"] != "none")
    (folder / "pr-diff.patch").write_text(run("gh", "pr", "diff", d.url))
    checks = subprocess.run(["gh", "pr", "checks", d.url], text=True, capture_output=True)
    # Failed or pending checks are evidence for review, not a merge decision.
    require(checks.returncode in (0, 1, 8) and checks.stdout.strip(), "cannot read PR checks")
    (folder / "pr-checks.txt").write_text(checks.stdout)
    scope = rules(folder)
    access = ("ファイルを読む・検索するコマンドだけを使い、書き込み・通信・テストの実行をしない"
              if agent == "codex" else "ファイル読み取りツールだけを使い、コマンドを実行しない")
    prompt = (
        f"{access}。読めないものがあっても、最後に必ず判定フォーマットを出力する。\n"
        f"対象 repo のコードと docs、次の資料だけを読む。<REVIEW_DIR> = {folder}\n"
        f"{sorted(p.name for p in folder.iterdir())}\n{scope}\n"
        f"PR #{view['number']} {d.url} head {d.head} review: {kind}\n"
        f"{json.dumps(info, ensure_ascii=False)}\n"
        "承認済みプランが none の場合は PR タイトル・本文を観点1・2の基準にする。\n"
    )
    if view["body"] != body:
        prompt += "集計用の節を除いた。\n"
    require(d.current(), "head changed while preparing")
    template = (ROOT / "templates/review-prompt.md").read_bytes()
    for section in ("レビュー観点", "blocking の適格基準", "再レビューの範囲", "判定フォーマット"):
        require(template.count(("### " + section + "\n").encode()) == 1, "incomplete review template")
    (base / "review-prompt.md").write_bytes(prompt.encode() + template)
    for name in ("verdict.txt", "review-result.md"):
        (base / name).unlink(missing_ok=True)
    d.stage = "ready"
    print(f"review_dir={folder}")


def parse(text: str, d: Delivery, security: list[int]) -> str:
    lines = iter(text.strip().splitlines())

    def take(label: str, pattern: str = r"\S.*") -> str:
        line = next(lines, "").strip()
        match = re.fullmatch(re.escape(label) + r":\s*(" + pattern + ")", line)
        require(match, "missing or invalid " + label)
        return match[1]

    verdict = take("verdict", "approve|changes_requested")
    reviewed = take("reviewed_head_sha", SHA)
    require(reviewed == d.head, "head mismatch")
    require(next(lines, "").strip() == "criteria:", "missing criteria")
    criteria = {key: take(key, r"(?:ok|ng)\s+\S.*") for key in KEYS}
    require("coding-general.md" in criteria[KEYS[4]], "missing coding-general.md status")
    findings = []
    header = next(lines, "").strip()
    if header not in ("", "findings: none"):
        require(header == "findings:", "invalid findings")
        for line in lines:
            match = re.fullmatch(r"- severity: (blocking|non-blocking)", line.strip())
            require(match, "invalid severity")
            key = take("criterion")
            require(key in KEYS, "invalid criterion")
            require(key != KEYS[-1] or match[1] == "blocking", "security must block")
            findings.append((match[1], key, take("file", r".+:[1-9]\d*"), take("issue"), take("suggestion")))
        require(findings, "empty findings")
    else:
        require(not list(lines), "unexpected trailing lines")
    for key, value in criteria.items():
        if value.startswith("ng"):
            require(any(f[1] == key for f in findings), "missing finding for " + key)
    blocking = any(f[0] == "blocking" for f in findings)
    require(blocking == (verdict == "changes_requested"), "verdict contradicts severity")
    if security:
        verdict = "changes_requested"
        criteria[KEYS[-1]] = "ng sensitive data in excluded PR section"
        findings.extend(("blocking", KEYS[-1], f"PR-body:{line}", "Sensitive data", "Remove value")
                        for line in security)
    backend = d.backend
    if backend == "sub-agent":
        backend += " (work-host)" if d.mode == "work-host" else " (fallback)"
    result = (MARKER + f"reviewer_backend: {backend}\nreviewed_head_sha: {reviewed}\n"
              f"verdict: {verdict}\ncriteria:\n")
    result += "".join(f"  {key}: {value}\n" for key, value in criteria.items())
    result += "findings:\n" if findings else "findings: none\n"
    for severity, key, file, issue, suggestion in findings:
        result += (f"  - severity: {severity}\n    criterion: {key}\n    file: {file}\n"
                   f"    issue: {issue}\n    suggestion: {suggestion}\n")
    return result + "```\n"


def validate(base: Path, d: Delivery, security: list[int]) -> None:
    require(d.stage == "ready" and d.rounds < LIMIT, "no pending review")
    require(all(n > 0 for n in security), "invalid PR body line")
    raw = (base / "verdict.txt").read_text()
    reported = re.search(r"(?m)^[ \t]*reviewed_head_sha:[ \t]*(" + SHA + r")[ \t]*$", raw)
    if not d.current() or (reported and reported[1] != d.head):
        d.misses += 1
        d.stage = "stopped" if d.mode == "work-host" or d.misses >= LIMIT else "retry"
        print("reason=head mismatch")
        return
    d.rounds += 1
    d.misses = 0
    try:
        d.result = parse(raw, d, security)
    except ValueError as exc:
        d.stage = "malformed"
        print(f"reason={exc}")
        return
    (base / "review-result.md").write_text(d.result)
    d.stage = "validated"



def post(base: Path, d: Delivery, path: Path) -> None:
    require(d.stage in ("validated", "posted") and d.result and HISTORY.match(d.result)
            and HISTORY.match(d.result)[1] == d.head
            and (base / "review-result.md").read_text() == d.result,
            "expected unchanged validated comment")
    if d.stage == "posted":
        return
    while d.attempts <= RETRIES:
        if d.attempts:
            # Same text can legitimately recur on the same head. Only new IDs count.
            try:
                own = comments(d.url)
            except (ValueError, OSError, KeyError, TypeError):
                d.attempts += 1
                d.save(path)
                print("reason=cannot confirm delivery")
                continue
            if any(i not in d.before and body.rstrip() == d.result.rstrip()
                   for i, body in own.items()):
                d.stage = "posted"
                return
        require(d.current(), "head changed before post")
        if d.mode != "standalone":
            require(run("bash", str(ROOT / "scripts/check-delivery-snapshot.sh")).strip() == "OK",
                    "delivery snapshot mismatch")
        d.attempts += 1
        d.save(path)
        response = subprocess.run(["gh", "pr", "comment", d.url, "--body-file", "-"],
                                  input=d.result, capture_output=True, text=True)
        if response.returncode == 0:
            d.stage = "posted"
            return
    raise ValueError("comment delivery unconfirmed")



def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["prepare", "validate", "post"])
    parser.add_argument("session", type=Path)
    parser.add_argument("mode", choices=["standalone", "task-manager", "work-host"])
    parser.add_argument("url")
    parser.add_argument("--agent")
    parser.add_argument("--security-line", type=int, action="append", default=[])
    args = parser.parse_args()
    require(re.fullmatch(r"https://github\.com/[\w.-]+/[\w.-]+/pull/[1-9]\d*", args.url),
            "expected verified PR URL")
    base = args.session.resolve() / ("review-" + args.url.split("/")[-1])
    base.mkdir(exist_ok=True)
    path = base / "state.json"
    with (base / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        d = Delivery(args.url, args.mode)
        if path.exists():
            data = json.loads(path.read_text())
            require(data.keys() == asdict(d).keys(), "incomplete state")
            d = Delivery(**data)
            require(d.url == args.url and d.mode == args.mode and type(d.rounds) is int
                    and 0 <= d.rounds <= LIMIT and type(d.misses) is int
                    and 0 <= d.misses <= LIMIT and type(d.attempts) is int
                    and 0 <= d.attempts <= RETRIES + 1 and isinstance(d.before, list)
                    and all(isinstance(i, str) and i for i in d.before)
                    and re.fullmatch(SHA, d.head), "invalid delivery state")
            require(d.backend in ("agy", "codex", "claude", "sub-agent")
                    and (d.rounds > 0 or d.stage in ("ready", "retry", "stopped"))
                    and (d.stage not in ("posted", "validated") or d.result)
                    and (d.stage != "retry" or 0 < d.misses < LIMIT), "inconsistent state")
        if args.action == "prepare":
            prepare(base, d, "sub-agent" if d.mode == "work-host" else args.agent)
        elif args.action == "validate":
            validate(base, d, args.security_line)
        else:
            post(base, d, path)
        d.save(path)
        print(f"status={d.stage} round={d.rounds + int(d.stage in ('ready', 'retry'))} "
              f"remaining={LIMIT - d.rounds} next={int(d.rounds < LIMIT and d.stage in ('posted','malformed'))}")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, KeyError, TypeError, AttributeError) as error:
        sys.exit("stopped: " + (str(error) if type(error) is ValueError else type(error).__name__))
