"""Read-only /work acceptance. Run in the target directory (#835)."""
from __future__ import annotations

import json
import re
import subprocess
import sys
from pathlib import Path

MAX_BATCH = 3
TASK = re.compile(r"^[ \t]*[-*+] \[ \][ \t]+(?:[\w.-]+/[\w.-]+)?(?:#|https?://\S+/issues/)[0-9]+", re.M)


def require(ok: object, reason: str) -> None:
    if not ok:
        raise ValueError(reason)


def run(*args: str) -> str:
    result = subprocess.run(args, capture_output=True, text=True)
    require(result.returncode == 0, f"{' '.join(args[:3])} failed ({result.returncode})")
    return result.stdout.rstrip("\n")


def git(*args: str) -> str:
    # Prevent status from refreshing the index or using a configured filesystem monitor.
    return run("git", "--no-optional-locks", "-c", "core.fsmonitor=false", *args)


def parse(args: list[str]) -> dict:
    numbers = []
    agent = None
    tokens = iter(args)
    for token in tokens:
        if token == "--agent":
            require(agent is None, "duplicate --agent")
            agent = next(tokens, None)
            require(agent in ("claude", "codex", "agy"), "expected --agent claude|codex|agy")
        else:
            require(re.fullmatch(r"#[1-9][0-9]*", token), f"invalid option or issue: {token}")
            number = int(token[1:])
            require(number not in numbers, f"duplicate {token}")
            numbers.append(number)
    require(len(numbers) <= MAX_BATCH, "at most three issues")
    return dict(numbers=numbers, worker_agent=agent or "claude", worker_agent_explicit=agent is not None)


def repository() -> dict:
    root = git("rev-parse", "--show-toplevel")
    require((Path(root) / "docs/.ai/repo.profile.json").is_file(), "missing profile, run /init-docs")
    directory, common = git("rev-parse", "--path-format=absolute", "--git-dir", "--git-common-dir").splitlines()
    url = json.loads(run("gh", "repo", "view", "--json", "url"))["url"]
    require(re.fullmatch(r"https://[^/]+/[\w.-]+/[\w.-]+", url), "invalid repository URL")
    run("gh", "auth", "status", "--hostname", url.split("/")[2])
    return dict(root=root, url=url, linked=directory != common, branch=git("branch", "--show-current"),
                status=git("status", "--porcelain=v1"))


def fetch(url: str, number: int) -> dict:
    host, owner, name = url.split("/")[2:]
    # Request counts too: GitHub can return a successful but partial connection.
    query = """
    query($owner:String!, $name:String!, $number:Int!) {
      repository(owner:$owner,name:$name) {
        issue(number:$number) {
          number title state body url parent {number title url}
          labels(first:100) {totalCount nodes {name}}
          blockedBy(first:100) {totalCount nodes {number state url}}
          blocking(first:100) {totalCount nodes {number state url}}
          subIssues(first:100) {totalCount pageInfo {hasNextPage endCursor} nodes {number title state url}}
        }
      }
    }""".strip()
    response = json.loads(run("gh", "api", "graphql", "--hostname", host, "-f", "query=" + query,
                              "-f", "owner=" + owner, "-f", "name=" + name, "-F", f"number={number}"))
    require("errors" not in response, "GitHub query errors")
    issue = response["data"]["repository"]["issue"]
    require(issue is not None, "missing issue")
    require(issue["number"] == number and issue["url"] == f"{url}/issues/{number}", "issue mismatch")
    require(issue["state"] in ("OPEN", "CLOSED"), "invalid state")
    require(isinstance(issue["title"], str) and isinstance(issue["body"], str), "invalid title/body")
    if issue["parent"] is not None:
        require(isinstance(issue["parent"]["number"], int) and issue["parent"]["url"], "invalid parent")
    # A parent may have more children than one GraphQL page.
    sub = issue["subIssues"]
    cursors = set()
    while sub["pageInfo"]["hasNextPage"] is True:
        cursor = sub["pageInfo"]["endCursor"]
        require(isinstance(cursor, str) and cursor and cursor not in cursors, "invalid child cursor")
        cursors.add(cursor)
        next_query = """query($owner:String!, $name:String!, $number:Int!, $after:String!) {
          repository(owner:$owner,name:$name) { issue(number:$number) {
            subIssues(first:100,after:$after) {
              totalCount pageInfo {hasNextPage endCursor} nodes {number title state url}
            }
          } }
        }"""
        page = json.loads(run("gh", "api", "graphql", "--hostname", host, "-f", "query=" + next_query,
                              "-f", "owner=" + owner, "-f", "name=" + name, "-f", "after=" + cursor,
                              "-F", f"number={number}"))
        require("errors" not in page, "child page query failed")
        part = page["data"]["repository"]["issue"]["subIssues"]
        require(part["totalCount"] == sub["totalCount"] and isinstance(part["nodes"], list)
                and part["nodes"], "inconsistent child page")
        sub["nodes"] += part["nodes"]
        sub["pageInfo"] = part["pageInfo"]
    require(sub["pageInfo"]["hasNextPage"] is False, "invalid child pagination")
    for field in ("labels", "blockedBy", "blocking", "subIssues"):
        connection = issue[field]
        nodes = connection["nodes"]
        require(isinstance(nodes, list) and len(nodes) == connection["totalCount"], f"incomplete {field}")
        if field == "labels":
            require(all(isinstance(n["name"], str) for n in nodes), "invalid labels")
            issue[field] = nodes
            continue
        for node in nodes:
            n = node["number"]
            require(type(n) is int and n > 0 and node["state"] in ("OPEN", "CLOSED")
                    and re.fullmatch(rf"https://[^/]+/[^/]+/[^/]+/issues/{n}", node["url"]), f"invalid {field}")
            if field == "subIssues":
                require(isinstance(node["title"], str), "invalid child title")
        require(len({n["url"] for n in nodes}) == len(nodes), f"duplicate {field}")
    return issue


def collect(url: str, numbers: list[int], reasons: list[str]) -> list[dict]:
    issues = []
    for number in numbers:
        try:
            issues.append(fetch(url, number))
        except (ValueError, KeyError, TypeError, OSError) as error:
            reasons.append(f"#{number}: missing or unavailable issue data ({error})")
    return issues


def labeled(issue: dict, label: str) -> bool:
    return any(n["name"] == label for n in issue["labels"])


def children(issue: dict) -> list[dict]:
    return [n for n in issue["subIssues"]["nodes"] if n["state"] == "OPEN"]


def reaches(graph: dict[str, list[str]], start: str, target: str) -> bool:
    todo = [start]
    seen = set()
    while todo:
        current = todo.pop()
        if current == target:
            return True
        if current not in seen:
            seen.add(current)
            todo.extend(graph.get(current, []))
    return False


def validate(issues: list[dict], reasons: list[str], route: str, pending: set[str]) -> list[dict]:
    graph = {i["url"]: [b["url"] for b in i["blockedBy"]["nodes"] if b["state"] == "OPEN"]
             for i in issues}
    earlier = set()
    for issue in issues:
        tag = f"#{issue['number']}"
        url = issue["url"]
        if issue["state"] == "CLOSED":
            reasons.append(f"{tag}: CLOSED")
        if route not in ("mtg", "parent") and labeled(issue, "agenda"):
            reasons.append(f"{tag}: agenda, use /mtg {tag}")
        if route != "parent":
            if children(issue):
                reasons.append(f"{tag}: open sub-issues")
            if TASK.search(issue["body"]):
                reasons.append(f"{tag}: unfinished task list child")
        for blocker in graph[url]:
            if blocker not in graph:
                why = "pending" if blocker in pending else "outside accepted issues"
            elif reaches(graph, blocker, url):
                why = "cycle"
            elif route != "children" and blocker not in earlier:
                why = "wrong order"
            else:
                continue
            reasons.append(f"{tag}: blocker {blocker} ({why})")
        earlier.add(url)
    if route != "children":
        return issues
    # Choose the earliest ready sibling each time to preserve GitHub order on ties.
    ordered = []
    remaining = {i["url"]: i for i in issues}
    while remaining:
        ready = next((u for u in remaining if remaining.keys().isdisjoint(graph[u])), None)
        if ready is None:
            return []  # Cycle already reported above.
        ordered.append(remaining.pop(ready))
    return ordered


def candidates(url: str, numbers: list[int]) -> dict:
    branches = git("for-each-ref", "--format=%(refname:short)", "refs/heads", "refs/remotes").splitlines()
    trees = git("worktree", "list", "--porcelain", "-z").split("\0\0")
    host, owner, name = url.split("/")[2:]
    pages = json.loads(run("gh", "api", "--hostname", host, "--method", "GET",
                           f"repos/{owner}/{name}/pulls?state=open&per_page=100", "--paginate", "--slurp"))
    require(isinstance(pages, list) and pages and all(isinstance(p, list) for p in pages), "invalid PR pages")
    prs = []
    for page in pages:
        for pr in page:
            fields = [pr["head"]["ref"], pr["title"], pr["html_url"]]
            require(all(isinstance(s, str) and s for s in fields), "invalid PR")
            prs.append((fields, " ".join(fields[:2] + [pr["body"] or ""])))
    result = {}
    for n in numbers:
        match = re.compile(rf"(?<!\d){n}(?!\d)").search
        result[n] = dict(branches=list(filter(match, branches)),
                         worktrees=[t.split("\0") for t in trees if match(Path(t.split("\0")[0]).name)
                                    or any(match(v) for v in t.split("\0") if v.startswith("branch "))],
                         prs=[fields for fields, content in prs if match(content)])
    return result


def accept_children(url: str, parent: dict, reasons: list[str], targets: list[int]) -> dict:
    opened = children(parent)
    total = parent["subIssues"]["totalCount"]
    local = []
    for child in opened:
        n = child["number"]
        if child["url"] != f"{url}/issues/{n}":
            reasons.append(f"{child['url']}: child outside repository")
        else:
            local.append(n)
    active, excluded = [], []
    for item in collect(url, local, reasons):
        if item["state"] != "OPEN":
            reasons.append(f"#{item['number']}: child state changed")
        elif labeled(item, "pending"):
            excluded.append(dict(number=item["number"], title=item["title"], reason="pending", url=item["url"]))
        else:
            active.append(item)
            targets.append(item["number"])
    if not active:
        reasons.append(f"#{parent['number']}: no eligible children")
    ordered = validate(active, reasons, "children", {i["url"] for i in excluded})
    return dict(total=total, closed=total-len(opened), open=len(opened), eligible=len(active),
                excluded_count=len(excluded), excluded=excluded, children=ordered or active,
                order=[i["number"] for i in ordered])


def inspect_issues(facts: dict, reasons: list[str]) -> None:
    url = facts["repository"]["url"]
    numbers = facts["numbers"]
    issues = collect(url, numbers, reasons)
    facts["issues"] = issues
    route = "normal"
    if len(numbers) == 1 and issues:
        if children(issues[0]):
            route = "parent"
        elif labeled(issues[0], "agenda"):
            route = "mtg"
    facts["route"] = route
    validate(issues, reasons, route, set())
    targets = numbers.copy()
    if route == "parent":
        facts["summary"] = accept_children(url, issues[0], reasons, targets)
    facts["candidates"] = candidates(url, targets)


def main() -> int:
    facts = {}
    reasons = []
    try:
        facts.update(parse(sys.argv[1:]))
        facts["repository"] = repository()
        facts["route"] = "without_issue"
        if facts["numbers"]:
            inspect_issues(facts, reasons)
    except (OSError, ValueError, KeyError, TypeError, IndexError) as error:
        reasons.append(str(error) or type(error).__name__)
    print(json.dumps(dict(facts, result="stop" if reasons else "continue", reasons=reasons), ensure_ascii=False))
    return int(bool(reasons))


if __name__ == "__main__":
    sys.exit(main())
