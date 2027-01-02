"""Validate a handoff and deliver it from the parent process (#832)."""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parent
SUBJECT = re.compile(r"(?:feat|fix|refactor|chore|style|test|docs)\(#([1-9]\d*)\): \S.*")
KEYWORD = re.compile(r"\b(?:clos(?:e[sd]?)|fix(?:es|ed)?|resolv(?:e[sd]?))\b", re.I | re.ASCII)
REFERENCE = re.compile(r"(?:(?:https?://[^/\s]+/)?([\w.-]+/[\w.-]+)(?:/issues/|#)|#)(\d+)", re.I)


def require(ok: object, check: str) -> None:
    if not ok:
        raise SystemExit("STOP: " + check)


def run(*args: str, data: str = "") -> str:
    result = subprocess.run(args, input=data, text=True, capture_output=True)
    # Do not echo URLs or credentials from transport errors.
    require(result.returncode == 0, " ".join(args[:2]) + " failed")
    return result.stdout


def git(*args: str) -> str:
    return run("git", *args).rstrip("\n")


def arguments() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices="task child parent work-host concept-maker standalone fix".split())
    for name in ("branch", "sha", "base-sha", "main-sha", "repo", "remote", "base", "head"):
        parser.add_argument("--" + name, required=True)
    parser.add_argument("--session", type=Path, required=True)
    parser.add_argument("--issue")
    parser.add_argument("--child", action="append", default=[])
    parser.add_argument("--accept-scope")
    a = parser.parse_args()
    a.managed = a.mode not in ("standalone", "concept-maker")
    require(bool(a.issue) == a.managed, "issue")
    require(not a.child or a.mode in ("parent", "fix"), "unexpected children")
    require(a.mode != "parent" or a.child, "missing children")
    a.ids = ([a.issue] if a.managed else []) + a.child
    require(len(set(a.ids)) == len(a.ids) and all(re.fullmatch("[1-9][0-9]*", i) for i in a.ids), "issue numbers")
    require(re.fullmatch(r"[\w.-]+/[\w.-]+", a.repo), "repository")
    require(re.fullmatch(r"[\w.-]+", a.remote) and not a.remote.startswith("-"), "remote")
    require(a.head == a.branch or re.fullmatch(r"[\w.-]+:" + re.escape(a.branch), a.head), "head")
    require(a.branch not in ("main", a.base) and not a.branch.startswith("-"), "branch")
    for sha in (a.sha, a.base_sha, a.main_sha):
        require(re.fullmatch("[0-9a-f]{40}", sha), "full SHA")
    return a


def local(a: argparse.Namespace) -> None:
    require(git("branch", "--show-current") == a.branch, "branch mismatch")
    require(git("rev-parse", "HEAD") == a.sha, "HEAD mismatch")
    require(git("rev-parse", "refs/heads/main") == a.main_sha, "local main moved")
    require(not run("bash", str(SCRIPTS / "worktree-status.sh")), "dirty working tree")


def commits(a: argparse.Namespace) -> None:
    git("merge-base", "--is-ancestor", a.base_sha, a.sha)
    revisions = git("rev-list", a.base_sha + ".." + a.sha).splitlines()
    require(revisions, "empty commit range")
    if a.mode == "parent":
        require(len(revisions) == len(a.child), "parent commit count")
    for index, revision in enumerate(reversed(revisions)):
        message = git("show", "-s", "--format=%B", revision)
        subject = message.partition("\n")[0]
        if a.managed:
            match = SUBJECT.fullmatch(subject)
            allowed = [a.child[index]] if a.mode == "parent" else a.ids
            require(match and match[1] in allowed, "commit subject " + revision)
        if a.mode == "concept-maker":
            require(re.fullmatch(r"docs: \S.*", subject), "concept commit")
        require(not re.search(r"(?im)^\s*co-authored-by\s*:", message), "Co-Authored-By")
        trailers = run("git", "interpret-trailers", "--parse", data=message + "\n")
        require(not re.search(r"\S+@\S+", trailers), "email trailer")


def scope(a: argparse.Namespace) -> None:
    paths = (a.session / "approved-scope.txt").read_text().splitlines()
    allowed = {p[5:] for p in paths if p.startswith("file:")}
    changed = git("diff", "--no-renames", "--name-only", "-z", a.base_sha, a.sha)
    outside = [p for p in changed.split("\0") if p and str(Path.cwd() / p) not in allowed]
    if outside:
        listing = json.dumps(outside)
        token = hashlib.sha256((a.base_sha + a.sha + listing).encode()).hexdigest()
        print("outside scope", listing, token)
        require(a.accept_scope == token, "scope review required")


def headings(body: str) -> None:
    template = (SCRIPTS.parent / "templates/pr.md").read_text()
    required = re.findall(r"^(##+) (.+)$", template, re.M)
    names = {name for _, name in required}
    found = []
    fence = ""
    for line in body.splitlines():
        if fence:
            if re.fullmatch(r" {0,3}" + fence[0] + "{" + str(len(fence)) + r",}\s*", line):
                fence = ""
        elif marker := re.match(r" {0,3}(\x60{3,}|~{3,})", line):
            fence = marker[1]
        elif match := re.fullmatch(r"(#+) (.+)", line):
            if match[2] in names:
                found.append(match.groups())
    require(required and required == found, "PR heading level, order or count")


def closing(a: argparse.Namespace, body: str) -> None:
    # Scan prose too: a sentence in reviewer notes closed an unrelated issue.
    seen = set()
    for keyword in KEYWORD.finditer(body):
        rest = body[keyword.end():]
        while True:
            rest = re.sub(r"^[\s:,*_>\x60\[(]+", "", rest)
            ref = REFERENCE.match(rest)
            if not ref:
                require(not re.match(r"#(?!#)|https?://", rest, re.I), "ambiguous closing reference")
                break
            require(not ref[1] or ref[1].lower() == a.repo.lower(), "closing repository")
            require(ref[2] in (a.child or a.ids), "closing issue #" + ref[2])
            seen.add(ref[2])
            rest = re.sub(r"^[\s,;&]*(?:and\b)?", "", rest[ref.end():], flags=re.I)
    require(set(a.child) <= seen, "missing child closing keyword")


def content(a: argparse.Namespace) -> tuple[str, str]:
    title = (a.session / "pr-title.txt").read_text().removesuffix("\n")
    body = (a.session / "pr-body.md").read_text()
    require(title.strip() and "\n" not in title and body.strip(), "PR title/body")
    if a.managed:
        match = SUBJECT.fullmatch(title)
        require(match and match[1] == a.issue, "PR title")
        headings(body)
    if a.mode == "concept-maker":
        require(re.fullmatch(r"docs: \S.*", title), "concept title")
    closing(a, body)
    return title, body


def snapshot(a: argparse.Namespace) -> None:
    local(a)
    if a.managed:
        result = subprocess.run(["bash", SCRIPTS / "check-delivery-snapshot.sh"],
                                stdout=subprocess.PIPE, text=True)
        require(result.returncode == 0 and result.stdout.strip() == "OK", "delivery snapshot")


def remote_sha(a: argparse.Namespace) -> str:
    ref = "refs/heads/" + a.branch
    output = git("ls-remote", "--refs", a.remote, ref)
    if not output:
        return ""
    require(re.fullmatch(r"[0-9a-f]{40}\t" + re.escape(ref), output), "remote ref")
    return output.split()[0]


def lookup(a: argparse.Namespace, sha: str) -> tuple[int, str] | None:
    fields = "number,url,state,isDraft,baseRefName,headRefName,headRefOid,headRepositoryOwner"
    rows = json.loads(run("gh", "pr", "list", "--repo", a.repo, "--state", "all",
                          "--head", a.branch, "--limit", "2", "--json", fields))
    require(isinstance(rows, list) and len(rows) <= 1, "ambiguous PR list")
    if not rows:
        return None
    pr = rows[0]
    owner = a.head.split(":")[0] if ":" in a.head else a.repo.split("/")[0]
    require(pr["state"] == "OPEN" and pr["isDraft"] is False and
            pr["baseRefName"] == a.base and pr["headRefName"] == a.branch and
            pr["headRepositoryOwner"]["login"].lower() == owner.lower() and
            pr["headRefOid"] == sha and isinstance(pr["number"], int) and
            pr["url"].lower().endswith(f"/{a.repo.lower()}/pull/{pr['number']}"), "existing PR mismatch")
    return pr["number"], pr["url"]


def deliver(a: argparse.Namespace, title: str, body: str) -> None:
    require(git("config", "--bool", "--default=false", "--get", f"remote.{a.remote}.mirror") == "false", "mirror")
    require(git("remote", "get-url", "--push", "--all", a.remote).splitlines() ==
            [git("remote", "get-url", a.remote)], "push destination")
    remote = remote_sha(a)
    fixing = a.mode == "fix"
    if fixing:
        require(remote, "missing fix branch")
        git("merge-base", "--is-ancestor", remote, a.sha)
    else:
        require(remote in ("", a.sha), "remote HEAD mismatch")
    pr = lookup(a, remote)
    require(not fixing or pr, "missing fix PR")
    require(not pr or remote, "missing remote branch")
    if pr and not fixing:
        snapshot(a)
    if remote != a.sha:
        snapshot(a)
        git("push", "--no-follow-tags", "--recurse-submodules=no", "-u", a.remote,
            "HEAD:refs/heads/" + a.branch)
        print("push completed", flush=True)
    require(remote_sha(a) == a.sha, "remote HEAD after push")
    if not pr:
        snapshot(a)
        run("gh", "pr", "create", "--repo", a.repo, "--base", a.base, "--head", a.head,
            "--title", title, "--body-file", "-", data=body)
        print("PR created", flush=True)
    result = lookup(a, a.sha)
    require(result and (not pr or result == pr), "PR verification")
    if result:
        number, url = result
        print(url, flush=True)
        if a.managed and not fixing:
            status = subprocess.call(["bash", SCRIPTS / "pending-log.sh", "link",
                                      f"#{a.issue} / PR #{number}"])
            require(status == 0, "pending-log link")


def main() -> None:
    a = arguments()
    local(a)
    commits(a)
    title, body = ("", "") if a.mode == "fix" else content(a)
    if a.managed:
        scope(a)
        snapshot(a)
        path = run("bash", str(SCRIPTS.parent / "hooks/lib/session-paths.sh"), "delivery-snapshot").strip()
        values = dict(line.split("=", 1) for line in Path(path).read_text().splitlines())
        require((values["repo"], values["remote"], values["base_branch"]) ==
                (a.repo, a.remote, a.base), "snapshot destination")
        if a.mode != "fix":
            status = subprocess.call(["bash", SCRIPTS / "pending-log.sh", "check", a.repo,
                                      *("#" + i for i in a.ids)])
            if status:
                print("STOP: pending-log check", status, file=sys.stderr)
                raise SystemExit(status)
    if a.mode != "child":
        deliver(a, title, body)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as error:
        sys.exit(f"STOP: invalid delivery input or response ({error})")
