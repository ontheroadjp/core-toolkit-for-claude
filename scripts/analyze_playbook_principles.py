#!/usr/bin/env python3
"""Measure how playbooks and principles perform, from merged PRs and the AI logs (issue #651).

Reads the "Playbook and principles" section of PR bodies (format: components/templates/pr.md)
through the GitHub CLI, plus logs/log_ai_mistakes.md and logs/log_workflow_stops.md, and prints
JSON. Nothing is stored: PR history is the durable record, so every run recomputes from it.

Without --repo, the logs are the local files. With --repo, each repository's own logs are read
from its default branch, and entries are linked only to PRs of the same repository (issue #708).

- changed_decisions: number of PRs whose record says the principle changed a decision.
- playbooks: a PR counts once for each playbook it used, and so do its rework, mistakes, and stops,
  so these columns can add up to more than the number of PRs. A null reason in `uses` means that the
  PR was recorded in the older format, which named one playbook without a reason (issue #747).
- rework: a PR with at least one commit made after the PR was opened (review or CI fixes).
- mistakes / stops: log entries whose issue_pr resolves to exactly one PR in the period.
  null means that no log file exists, so nothing was measured; it does not mean zero.
- followup_candidates: a fix, test, or playbook/principle PR merged within --window-hours after
  another PR that changed the same files (issue #678). A candidate for an audit, not a verdict.

The numbers are correlations over few PRs; they do not prove that a playbook or principle works.
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from datetime import date, datetime, timedelta
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from lib.analyze_common import emit_json, repo_root  # noqa: E402

DEFAULT_PR_LIMIT = 1000
MIN_OPEN_MISTAKES = 2
DEFAULT_WINDOW_HOURS = 72
MAX_PARALLEL_REQUESTS = 8
CORRECTIVE_TITLE = re.compile(r"(fix|test)(?:\([^)]*\))?!?:")
RULE_FILE = re.compile(r"(?:^|/)(?:principles|playbooks)/")
NONE = "none"
SECTION_HEADING = "## Playbook and principles"
PLAYBOOKS_LABEL = "Playbooks:"
PRINCIPLES_LABEL = "Principles that changed a decision:"
# Merged PR bodies are never rewritten, so the older format has to stay readable (issue #747).
LEGACY_PLAYBOOK_LINE = re.compile(r"Playbook: `([a-z0-9-]+)`")
RECORD_ITEM = re.compile(r"- `([a-z0-9-]+)`: (\S.*)")
HTML_COMMENT = re.compile(r"<!--.*?-->", re.DOTALL)
TITLE_ISSUE = re.compile(r"[a-z]+\(#(\d+)\)!?:")
LOG_ENTRIES_HEADING = "## エントリ"
LOG_ENTRY_HEADING = re.compile(r"(\d{4}-\d{2}-\d{2})-\d+ .+")
MISTAKES_FILE = "log_ai_mistakes.md"
STOPS_FILE = "log_workflow_stops.md"
MISTAKE_KIND = "category"
STOP_KIND = "stop_type"
# `owner/name#12` points to another repository, so its number must not match a local one.
REFERENCE = re.compile(r"(?<![A-Za-z0-9_.-])#(\d+)")
# GraphQL returns null for a file that does not exist, while REST answers 404 for several causes.
LOGS_QUERY = f"""
query($owner: String!, $name: String!) {{
  repository(owner: $owner, name: $name) {{
    mistakes: object(expression: "HEAD:logs/{MISTAKES_FILE}") {{ ...content }}
    stops: object(expression: "HEAD:logs/{STOPS_FILE}") {{ ...content }}
  }}
}}
fragment content on Blob {{ text isTruncated }}
"""


class AnalysisError(Exception):
    """The input is unavailable or incomplete, so no trustworthy numbers can be printed."""


@dataclass(frozen=True)
class Record:
    playbooks: dict[str, str | None]  # playbook name -> why it applied; {NONE: None} = no playbook was used
    changes: dict[str, str]  # principle name -> the decision it changed


@dataclass(frozen=True)
class InvalidRecord:
    reason: str


@dataclass(frozen=True)
class PullRequest:
    repo: str | None
    number: int
    title: str
    issue: int | None
    created_at: datetime
    merged_at: datetime
    record: Record | InvalidRecord | None  # None = no section, which differs from "none"

    @property
    def merged_on(self) -> date:
        return self.merged_at.date()

    @property
    def ref(self) -> str | int:
        return f"{self.repo}#{self.number}" if self.repo else self.number


@dataclass(frozen=True)
class LogEntry:
    repo: str | None
    heading: str
    day: date
    kind: str
    status: str
    issue_pr: str

    @property
    def ref(self) -> str:
        return log_ref(self.repo, self.heading)


@dataclass(frozen=True)
class Log:
    entries: list[LogEntry]
    malformed: list[str]


@dataclass(frozen=True)
class RepositoryLogs:
    mistakes: Log | None  # None = the file does not exist, which differs from an empty log
    stops: Log | None


def log_ref(repo: str | None, heading: str) -> str:
    # Headings are numbered per repository, so they can collide across repositories.
    return f"{repo}: {heading}" if repo else heading


def parse_items(items: list[str], kind: str) -> dict[str, str]:
    if items == [f"- {NONE}"]:
        return {}
    if not items:
        raise ValueError(f"no {kind} line and no '- {NONE}'")
    parsed: dict[str, str] = {}
    for item in items:
        match = RECORD_ITEM.fullmatch(item)
        if match is None or match[1] == NONE:
            raise ValueError(f"a {kind} line is malformed")
        if match[1] in parsed:
            raise ValueError(f"a {kind} appears more than once")
        parsed[match[1]] = match[2]
    return parsed


def parse_playbooks(lines: list[str]) -> dict[str, str | None]:
    """Read the lines above the principles label, in the current or the older format."""
    if len(lines) == 1 and (legacy := LEGACY_PLAYBOOK_LINE.fullmatch(lines[0])):
        return {legacy[1]: None}
    if lines[:1] != [PLAYBOOKS_LABEL]:
        raise ValueError("the playbooks label is missing or malformed")
    return {**parse_items(lines[1:], "playbook")} or {NONE: None}


def parse_record(body: str) -> Record | InvalidRecord | None:
    sections: list[list[str]] = []
    inside = False
    for line in HTML_COMMENT.sub("", body).splitlines():
        if line.startswith("## "):
            inside = line.rstrip() == SECTION_HEADING
            if inside:
                sections.append([])
        elif inside and line.strip():
            sections[-1].append(line.rstrip())
    if not sections:
        return None
    if len(sections) > 1:
        return InvalidRecord("the section appears more than once")
    lines = sections[0]
    if PRINCIPLES_LABEL not in lines:
        return InvalidRecord("the principles label is missing or malformed")
    split = lines.index(PRINCIPLES_LABEL)
    try:
        return Record(parse_playbooks(lines[:split]), parse_items(lines[split + 1 :], "principle"))
    except ValueError as exc:
        return InvalidRecord(str(exc))


def parse_timestamp(value: str) -> datetime:
    timestamp = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if timestamp.tzinfo is None:
        raise ValueError("expected a timestamp with timezone")
    return timestamp


def run_gh(*args: str) -> str:
    try:
        result = subprocess.run(["gh", *args], cwd=repo_root(), capture_output=True, text=True, check=False)
    except FileNotFoundError as exc:
        raise AnalysisError("the GitHub CLI (gh) is not installed") from exc
    if result.returncode != 0:
        raise AnalysisError(f"gh {' '.join(args[:2])} failed: {result.stderr.strip()}")
    return result.stdout


def fetch_pull_requests(limit: int, repo: str | None) -> list[PullRequest]:
    # `commits` is fetched per PR instead: requesting it for a whole list can exceed GitHub's query size limit.
    fields = "number,title,body,createdAt,mergedAt"
    target = ["--repo", repo] if repo else []
    output = run_gh("pr", "list", "--state", "merged", "--base", "main", "--limit", str(limit), "--json", fields, *target)
    try:
        rows = json.loads(output)
        if not isinstance(rows, list):
            raise ValueError("expected a PR array")
        prs = []
        for row in rows:
            if type(row["number"]) is not int or row["number"] <= 0:
                raise ValueError("expected a positive PR number")
            issue = TITLE_ISSUE.match(row["title"])
            prs.append(
                PullRequest(
                    repo=repo,
                    number=row["number"],
                    title=row["title"],
                    issue=int(issue[1]) if issue else None,
                    created_at=parse_timestamp(row["createdAt"]),
                    merged_at=parse_timestamp(row["mergedAt"]),
                    record=parse_record(row["body"]),
                )
            )
    except (ValueError, KeyError, TypeError, AttributeError) as exc:
        raise AnalysisError(f"unexpected output from gh pr list: {exc!r}") from exc
    if len(prs) >= limit:
        raise AnalysisError(f"the PR list reached --limit {limit}; raise it, or the counts would be incomplete")
    return prs


def has_rework(pr: PullRequest) -> bool:
    target = ["--repo", pr.repo] if pr.repo else []
    output = run_gh("pr", "view", str(pr.number), "--json", "commits", *target)
    try:
        commits = json.loads(output)["commits"]
        if not isinstance(commits, list):
            raise ValueError("expected a commit array")
        dates = [parse_timestamp(commit["committedDate"]) for commit in commits]
    except (ValueError, KeyError, TypeError, AttributeError) as exc:
        raise AnalysisError(f"unexpected output from gh pr view {pr.number}: {exc!r}") from exc
    return any(committed > pr.created_at for committed in dates)


def fetch_changed_files(pr: PullRequest) -> frozenset[str]:
    # The REST endpoint is paginated; `gh pr view --json files` can stop at the first page.
    # gh fills in {owner}/{repo} for the current repository.
    path = f"repos/{pr.repo or '{owner}/{repo}'}/pulls/{pr.number}/files?per_page=100"
    output = run_gh("api", "--paginate", path, "--jq", ".[].filename | @json")
    try:
        names = [json.loads(line) for line in output.splitlines()]
        if not all(isinstance(name, str) for name in names):
            raise ValueError("expected file names")
    except ValueError as exc:
        raise AnalysisError(f"unexpected output from gh api for the files of PR {pr.number}: {exc!r}") from exc
    return frozenset(names)


def is_projection_doc(path: str) -> bool:
    # /docs-sync updates these in almost every PR, so sharing only them is weak evidence (#678).
    return path == "README.md" or path.startswith("docs/")


def followup_kind(pr: PullRequest, files: frozenset[str]) -> str | None:
    title = CORRECTIVE_TITLE.match(pr.title)
    if title:
        return title[1]
    changed = [path for path in files if not is_projection_doc(path)]
    return "rule" if changed and all(RULE_FILE.search(path) for path in changed) else None


def followup_candidates(
    followups: list[PullRequest], prs: list[PullRequest], window: timedelta
) -> list[dict[str, object]]:
    """One row per follow-up PR. All PRs must belong to one repository."""
    chains = []
    for pr in sorted(followups, key=lambda item: (item.merged_at, item.number), reverse=True):
        others = [other for other in prs if timedelta(0) < pr.merged_at - other.merged_at <= window]
        if others:
            chains.append((pr, sorted(others, key=lambda item: (item.merged_at, item.number), reverse=True)))
    needed = {pr.number: pr for followup, others in chains for pr in (followup, *others)}
    with ThreadPoolExecutor(MAX_PARALLEL_REQUESTS) as pool:
        files = dict(zip(needed, pool.map(fetch_changed_files, needed.values())))

    rows: list[dict[str, object]] = []
    for pr, others in chains:
        kind = followup_kind(pr, files[pr.number])
        if kind is None:
            continue
        origins: list[dict[str, object]] = []
        docs_only: list[str | int] = []
        for other in others:
            shared = files[pr.number] & files[other.number]
            specific = sorted(path for path in shared if not is_projection_doc(path))
            if specific:
                hours = round((pr.merged_at - other.merged_at) / timedelta(hours=1), 1)
                origins.append({"pr": other.ref, "title": other.title, "hours": hours, "shared_files": specific})
            elif shared:
                docs_only.append(other.ref)
        if origins or docs_only:
            rows.append(
                {"pr": pr.ref, "title": pr.title, "kind": kind, "origins": origins, "docs_only_origins": docs_only}
            )
    return rows


def read_log(path: Path, kind_key: str) -> Log:
    try:
        text = path.read_text(encoding="utf-8")
    except OSError as exc:
        raise AnalysisError(f"cannot read {path.name}: {exc.strerror}") from exc
    return parse_log(text, path.name, kind_key, None)


def read_local_logs(directory: Path) -> RepositoryLogs:
    return RepositoryLogs(
        read_log(directory / MISTAKES_FILE, MISTAKE_KIND), read_log(directory / STOPS_FILE, STOP_KIND)
    )


def fetch_logs(repo: str) -> RepositoryLogs:
    owner, name = repo.split("/")
    output = run_gh("api", "graphql", "-f", f"query={LOGS_QUERY}", "-f", f"owner={owner}", "-f", f"name={name}")
    try:
        files = json.loads(output)["data"]["repository"]
        mistakes = blob_text(files["mistakes"], MISTAKES_FILE)
        stops = blob_text(files["stops"], STOPS_FILE)
    except (ValueError, KeyError, TypeError) as exc:
        raise AnalysisError(f"unexpected output from gh api graphql for the logs: {exc!r}") from exc
    return RepositoryLogs(
        None if mistakes is None else parse_log(mistakes, MISTAKES_FILE, MISTAKE_KIND, repo),
        None if stops is None else parse_log(stops, STOPS_FILE, STOP_KIND, repo),
    )


def blob_text(blob: dict[str, object] | None, name: str) -> str | None:
    if blob is None:
        return None
    text = blob["text"]
    if not isinstance(text, str) or blob["isTruncated"] is not False:
        raise ValueError(f"{name} is not complete text")
    return text


def parse_log(text: str, name: str, kind_key: str, repo: str | None) -> Log:
    # The text before this heading documents the format and contains a sample entry.
    _, found, body = text.partition(f"\n{LOG_ENTRIES_HEADING}\n")
    if not found:
        raise AnalysisError(f"{name} has no '{LOG_ENTRIES_HEADING}' heading")
    entries: list[LogEntry] = []
    malformed: list[str] = []
    for block in re.split(r"^### ", body, flags=re.MULTILINE)[1:]:
        heading, *lines = block.splitlines()
        fields = {key: value.strip() for key, sep, value in (line.partition(":") for line in lines) if sep}
        match = LOG_ENTRY_HEADING.fullmatch(heading)
        try:
            if match is None:
                raise ValueError("unexpected heading")
            entry = LogEntry(
                repo, heading, date.fromisoformat(match[1]), fields[kind_key], fields["status"], fields["issue_pr"]
            )
        except (ValueError, KeyError):
            malformed.append(log_ref(repo, heading))
            continue
        entries.append(entry)
    return Log(entries, malformed)


def combine_logs(logs: list[Log | None]) -> Log | None:
    present = [log for log in logs if log is not None]
    if not present:
        return None
    return Log([entry for log in present for entry in log.entries], [name for log in present for name in log.malformed])


def find_pull_request(entry: LogEntry, prs: list[PullRequest]) -> PullRequest | None:
    own = [pr for pr in prs if pr.repo == entry.repo]
    numbers = {int(n) for n in re.findall(r"PR #(\d+)", entry.issue_pr)}
    if numbers:
        found = [pr for pr in own if pr.number in numbers]
    else:
        issues = {int(n) for n in REFERENCE.findall(entry.issue_pr)}
        found = [pr for pr in own if pr.issue in issues]
    # One issue can have several PRs; guessing between them would credit the wrong playbook.
    return found[0] if len(found) == 1 else None


def summarize_log(
    log: Log | None, prs: list[PullRequest]
) -> tuple[dict[str, object], dict[str, int]] | tuple[None, None]:
    if log is None:
        return None, None
    by_playbook: dict[str, int] = defaultdict(int)
    by_kind: dict[str, list[dict[str, str]]] = defaultdict(list)
    unlinked = without_record = 0
    for entry in log.entries:
        by_kind[entry.kind].append({"entry": entry.ref, "status": entry.status})
        pr = find_pull_request(entry, prs)
        if pr is None:
            unlinked += 1
        elif isinstance(pr.record, Record):
            for playbook in pr.record.playbooks:
                by_playbook[playbook] += 1
        else:
            without_record += 1
    summary: dict[str, object] = {
        "entries": len(log.entries),
        "malformed": log.malformed,
        "unlinked": unlinked,
        "linked_to_pr_without_valid_record": without_record,
        "by_kind": {
            kind: {"count": len(items), "entries": items}
            for kind, items in sorted(by_kind.items(), key=lambda pair: (-len(pair[1]), pair[0]))
        },
    }
    return summary, by_playbook


def mechanize_candidates(mistakes: Log | None) -> list[dict[str, object]] | None:
    if mistakes is None:
        return None
    groups: dict[str, list[str]] = defaultdict(list)
    for entry in mistakes.entries:
        if entry.status == "open":
            groups[entry.kind].append(entry.ref)
    return [
        {"category": category, "count": len(entries), "entries": entries}
        for category, entries in sorted(groups.items(), key=lambda pair: (-len(pair[1]), pair[0]))
        if len(entries) >= MIN_OPEN_MISTAKES
    ]


def summarize(
    prs: list[PullRequest],
    rework: set[str | int],
    playbook_names: set[str],
    principle_names: set[str],
    logs: RepositoryLogs,
) -> dict[str, object]:
    mistake_summary, mistake_counts = summarize_log(logs.mistakes, prs)
    stop_summary, stop_counts = summarize_log(logs.stops, prs)
    recorded = [(pr.ref, pr.record) for pr in prs if isinstance(pr.record, Record)]

    principles = []
    for name in principle_names:
        changes = [
            {"pr": number, "decision": record.changes[name]} for number, record in recorded if name in record.changes
        ]
        principles.append({"name": name, "changed_decisions": len(changes), "changes": changes})
    principles.sort(key=lambda row: (-len(row["changes"]), row["name"]))

    playbooks = []
    for name in sorted(playbook_names | {used for _, record in recorded for used in record.playbooks}):
        uses = [{"pr": number, "reason": record.playbooks[name]} for number, record in recorded if name in record.playbooks]
        numbers = [number for number, record in recorded if name in record.playbooks]
        reworked = [number for number in numbers if number in rework]
        playbooks.append(
            {
                "name": name,
                "prs": len(numbers),
                "rework_prs": reworked,
                "rework_rate": round(len(reworked) / len(numbers), 3) if numbers else None,
                "mistakes": None if mistake_counts is None else mistake_counts.get(name, 0),
                "stops": None if stop_counts is None else stop_counts.get(name, 0),
                "uses": uses,
            }
        )

    # Removing or renaming an asset must not invalidate old records, so unknown names are listed, not rejected.
    unknown = [
        {"pr": number, "name": name}
        for number, record in recorded
        for name in [
            *(name for name in record.playbooks if name not in playbook_names and name != NONE),
            *(name for name in record.changes if name not in principle_names),
        ]
    ]
    return {
        "prs": {
            "merged": len(prs),
            "recorded": len(recorded),
            "without_record": sum(pr.record is None for pr in prs),
            "invalid_records": [
                {"pr": pr.ref, "reason": pr.record.reason} for pr in prs if isinstance(pr.record, InvalidRecord)
            ],
            "unknown_names": unknown,
        },
        "principles": principles,
        "playbooks": playbooks,
        "mistakes": mistake_summary,
        "stops": stop_summary,
        "mechanize_candidates": mechanize_candidates(logs.mistakes),
    }


def asset_names(directory: Path) -> set[str]:
    names = {path.stem for path in directory.glob("*.md")} - {"INDEX"}
    if not names:
        raise AnalysisError(f"no files found in {directory.name}/")
    return names


def since_date(log: Log | None, since: date | None) -> Log | None:
    if log is None or since is None:
        return log
    return Log([entry for entry in log.entries if entry.day >= since], log.malformed)


def repositories(values: list[str]) -> list[str]:
    unique: dict[str, str] = {}
    for value in values:
        if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_.-]+", value):
            raise AnalysisError(f"invalid --repo {value!r}: expected owner/name")
        unique.setdefault(value.lower(), value)
    return list(unique.values())


def positive_hours(value: str) -> timedelta:
    try:
        hours = int(value)
        if hours <= 0:
            raise ValueError
        return timedelta(hours=hours)
    except (ValueError, OverflowError) as exc:
        raise argparse.ArgumentTypeError(f"expected a positive number of hours: {value!r}") from exc


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter, exit_on_error=False
    )
    parser.add_argument(
        "--since", type=date.fromisoformat, metavar="YYYY-MM-DD", help="only PRs merged and entries logged from this day"
    )
    parser.add_argument("--repo", action="append", default=[], metavar="OWNER/NAME", help="repeat for multiple repositories")
    parser.add_argument("--limit", type=int, default=DEFAULT_PR_LIMIT, help="maximum number of PRs per repository")
    parser.add_argument(
        "--window-hours",
        type=positive_hours,
        default=timedelta(hours=DEFAULT_WINDOW_HOURS),
        metavar="HOURS",
        help=f"longest time between two merges of a follow-up chain (default: {DEFAULT_WINDOW_HOURS})",
    )
    parser.add_argument(
        "--logs-dir", type=Path, help="local logs of the current repository (default: logs/); not allowed with --repo"
    )
    return parser


def run(args: argparse.Namespace) -> dict[str, object]:
    repos = repositories(args.repo)
    if repos and args.logs_dir:
        raise AnalysisError("--logs-dir cannot be used with --repo, which reads each repository's own logs")
    components = repo_root() / "components"
    playbooks = asset_names(components / "playbooks")
    principles = asset_names(components / "principles")
    prs: list[PullRequest] = []
    rework: set[str | int] = set()
    followups: list[dict[str, object]] = []
    logs: dict[str | None, RepositoryLogs] = {}
    by_repo = {}
    for repo in repos or [None]:
        try:
            found = fetch_logs(repo) if repo else read_local_logs(args.logs_dir or repo_root() / "logs")
            logs[repo] = RepositoryLogs(since_date(found.mistakes, args.since), since_date(found.stops, args.since))
            rows = fetch_pull_requests(args.limit, repo)
            selected = [pr for pr in rows if args.since is None or pr.merged_on >= args.since]
            rework.update(pr.ref for pr in selected if isinstance(pr.record, Record) and has_rework(pr))
            # The original PR may be older than --since; only the follow-up has to be in the period.
            repo_followups = followup_candidates(selected, rows, args.window_hours)
        except (AnalysisError, OSError, UnicodeError) as exc:
            raise AnalysisError(f"{repo or 'current repository'}: {exc}") from exc
        prs.extend(selected)
        followups.extend(repo_followups)
        if repo:
            by_repo[repo] = {
                **summarize(selected, rework, playbooks, principles, logs[repo]),
                "followup_candidates": repo_followups,
            }

    combined = RepositoryLogs(
        combine_logs([item.mistakes for item in logs.values()]), combine_logs([item.stops for item in logs.values()])
    )
    # The combined counts leave these repositories out, so the reader has to know which ones.
    missing_logs = {
        "mistakes": [repo for repo, item in logs.items() if item.mistakes is None],
        "stops": [repo for repo, item in logs.items() if item.stops is None],
    }
    return {
        "since": args.since.isoformat() if args.since else None,
        **summarize(prs, rework, playbooks, principles, combined),
        **({"missing_logs": missing_logs, "by_repo": by_repo} if repos else {}),
        "followup_candidates": followups,
    }


def main() -> int:
    try:
        report = run(build_parser().parse_args())
    except argparse.ArgumentError as exc:
        if exc.argument_name == "--repo":
            print(f"error: {exc}; expected owner/name", file=sys.stderr)
            return 1
        build_parser().error(str(exc))
    except AnalysisError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1
    emit_json(report)
    return 0


if __name__ == "__main__":
    sys.exit(main())
