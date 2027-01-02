#!/usr/bin/env python3
"""Summarize container worker runs and count --no-container runs (issues #678, #709).

Prints JSON. Read-only: nothing is stored, and the report never contains prompts, commands or
command output.

- worker_runs: from the run log to which container-worker.sh appends one line per start, resume
  and review. Runs from before that log existed are not counted. worker_log.status "missing" means
  that nothing was measured, which differs from zero runs.
- no_container: user requests such as `/work --no-container`, which bypass container-worker.sh, from
  the native logs of the parent agents (Claude Code, Codex CLI and Antigravity CLI).
  after_worker_failure is the part that followed a failed run in the same session; it is null for
  Antigravity CLI, whose logs do not name the session ID that the run log holds.

--since compares UTC dates. Requests without a readable time are counted as undated when it is given.
"""

from __future__ import annotations

import argparse
import hashlib
import os
import re
import statistics
import sys
from collections import Counter
from collections.abc import Callable, Iterable, Iterator
from dataclasses import dataclass
from datetime import UTC, date, datetime
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from aggregate_native_logs import AGENT_CLAUDE, AGENT_CODEX, Session, iter_json_lines, parse_ts  # noqa: E402
from lib.analyze_common import emit_json  # noqa: E402

AGENT_AGY = "agy"

# The format that container-worker.sh writes.
RUN_LOG_SCHEMA = 1
METRICS = ("turns", "input_tokens", "cache_read_tokens", "cache_write_tokens", "output_tokens", "peak_context_tokens")
RUN_LOG_VARIABLE = "CLAUDE_CODE_KIT_WORKER_LOG"
SUBCOMMANDS = ("start", "resume", "review")
WORKER_AGENTS = (AGENT_CLAUDE, AGENT_CODEX, AGENT_AGY)
OK = "ok"
ENVIRONMENT_ERROR = "environment_error"  # the script ended before a worker ran
OUTCOMES = (OK, "failed", "timeout", "interrupted", ENVIRONMENT_ERROR)
REASONS = (
    *("image", "docker_unavailable", "approval", "conflict", "other"),  # of an environment error
    *("container_start", "agent_error", "no_result"),  # of a failed worker
)
UNRESOLVED = "(unresolved)"  # the run ended before its agent or repository was known

HOST_REQUEST = re.compile(r"\s*[/$](?:work|work-multi|work-multi-auto|review-merge)(?=\s)([^\n]*)")
NO_CONTAINER = "--no-container"
CLAUDE_COMMAND_NAME = re.compile(r"<command-name>(.*?)</command-name>", re.DOTALL)
CLAUDE_COMMAND_ARGS = re.compile(r"<command-args>(.*?)</command-args>", re.DOTALL)
AGY_REQUEST = re.compile(r"\s*<USER_REQUEST>(.*?)</USER_REQUEST>", re.DOTALL)
CODEX_THREAD_ID = re.compile(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$")
SESSION_HASH_LENGTH = 16  # session_id_hash_key in components/hooks/lib/session-id.sh


# --- Run log. ---


@dataclass(frozen=True)
class Run:
    started_at: datetime
    duration_sec: int
    repo: str | None
    subcommand: str
    worker_agent: str | None
    outcome: str
    reason: str | None
    parent_session: str | None
    branch: str | None
    worker_session_id: str | None
    metrics: dict[str, int | None]
    compacted: bool | None

    @property
    def failed(self) -> bool:
        return self.outcome != OK


@dataclass(frozen=True)
class RunLog:
    status: str  # ok | missing | unreadable
    runs: list[Run]
    bad_lines: int = 0
    invalid_records: int = 0


def parse_run(data: dict[str, object]) -> Run | None:
    """Return the validated run, or None if the record does not have the format of this version."""

    def optional_text(key: str) -> str | None:
        value = data.get(key)
        return value if isinstance(value, str) and value else None

    started_at, duration = parse_ts(data.get("ts")), data.get("duration_sec")
    subcommand, outcome = data.get("subcommand"), data.get("status")
    agent, reason = data.get("worker_agent"), data.get("error_reason")
    if (
        data.get("schema") != RUN_LOG_SCHEMA
        or started_at is None
        or not isinstance(duration, int)
        or duration < 0
        or subcommand not in SUBCOMMANDS
        or outcome not in OUTCOMES
        or agent not in (None, *WORKER_AGENTS)
        or reason not in (None, *REASONS)
    ):
        return None
    compacted = data.get("compacted")
    return Run(
        started_at,
        duration,
        optional_text("repo"),
        str(subcommand),
        optional_text("worker_agent"),
        str(outcome),
        optional_text("error_reason"),
        optional_text("parent_session"),
        optional_text("branch"),
        optional_text("worker_session_id"),
        {k: v if type(v := data.get(k)) is int and v >= 0 else None for k in METRICS},
        compacted if isinstance(compacted, bool) else None,
    )


def read_run_log(path: Path) -> RunLog:
    if not path.exists():
        return RunLog("missing", [])
    lines = Session("", "")
    parsed = [parse_run(data) for data in iter_json_lines(path, lines)]
    runs = [run for run in parsed if run is not None]
    return RunLog("unreadable" if lines.unreadable else "ok", runs, lines.bad_lines, len(parsed) - len(runs))


def summarize(runs: Iterable[Run]) -> dict[str, object]:
    runs = list(runs)
    outcomes = Counter(run.outcome for run in runs)
    reasons = Counter(run.reason for run in runs)
    # A run that never reached the worker would make the worker look fast.
    durations = [run.duration_sec for run in runs if run.outcome != ENVIRONMENT_ERROR]
    return {
        "runs": len(runs),
        "failures": sum(run.failed for run in runs),
        "status": {name: outcomes[name] for name in OUTCOMES},
        "error_reasons": {name: reasons[name] for name in REASONS},
        "duration_sec": {
            "median": statistics.median(durations) if durations else None,
            "max": max(durations, default=None),
        },
    }


def summarize_by(runs: list[Run], key: Callable[[Run], str | None]) -> dict[str, object]:
    groups: dict[str, list[Run]] = {}
    for run in runs:
        groups.setdefault(key(run) or UNRESOLVED, []).append(run)
    return {name: summarize(groups[name]) for name in sorted(groups)}


# --- Log adapters: everything that differs between the agents' log formats is in this section. ---


@dataclass(frozen=True)
class UserInput:
    text: str
    timestamp: datetime | None


def text_of(value: object) -> str:
    """Join the text of a message, which is a string or a list of content blocks."""
    if isinstance(value, str):
        return value
    if isinstance(value, list):
        return "\n".join(text_of(item) for item in value)
    if isinstance(value, dict):
        return text_of(value.get("text"))
    return ""


def claude_user_text(content: object) -> str:
    text = text_of(content)
    if text.lstrip().startswith("<command-"):
        name, args = CLAUDE_COMMAND_NAME.search(text), CLAUDE_COMMAND_ARGS.search(text)
        return f"{name[1].strip()} {args[1].strip() if args else ''}" if name else ""
    return text


def claude_inputs(rows: Iterator[dict[str, object]]) -> Iterator[UserInput]:
    for data in rows:
        message = data.get("message")
        if data.get("type") == "user" and isinstance(message, dict) and not data.get("isMeta"):
            yield UserInput(claude_user_text(message.get("content")), parse_ts(data.get("timestamp")))


def codex_inputs(rows: Iterator[dict[str, object]]) -> Iterator[UserInput]:
    for data in rows:
        payload = data.get("payload")
        # The same input is also logged as a response_item; only this one is counted.
        if data.get("type") == "event_msg" and isinstance(payload, dict) and payload.get("type") == "user_message":
            yield UserInput(text_of(payload.get("message")), parse_ts(data.get("timestamp")))


def agy_inputs(rows: Iterator[dict[str, object]]) -> Iterator[UserInput]:
    for data in rows:
        if data.get("type") == "USER_INPUT":
            content = text_of(data.get("content"))
            request = AGY_REQUEST.match(content)
            yield UserInput(request[1] if request else content, parse_ts(data.get("created_at")))


def agy_transcripts(root: Path) -> list[Path]:
    paths = []
    for logs in sorted(root.glob("*/.system_generated/logs")):
        # transcript.jsonl shortens long texts, so the full version is preferred.
        candidates = [logs / name for name in ("transcript_full.jsonl", "transcript.jsonl")]
        paths.extend([path for path in candidates if path.is_file()][:1])
    return paths


def codex_parent_session(path: Path) -> str | None:
    """Return the ID that session-id.sh derives from the thread ID, which ends the file name."""
    thread = CODEX_THREAD_ID.search(path.stem)
    return f"codex-{hashlib.sha256(thread[0].encode()).hexdigest()[:SESSION_HASH_LENGTH]}" if thread else None


# --- End of the log adapters. ---


def is_host_request(text: str) -> bool:
    request = HOST_REQUEST.match(text)
    return request is not None and NO_CONTAINER in request[1].split()


@dataclass(frozen=True)
class ParentLogs:
    files: list[Path]
    read_inputs: Callable[[Iterator[dict[str, object]]], Iterator[UserInput]]
    parent_session: Callable[[Path], str | None] | None  # None = cannot be linked to the run log


def count_host_requests(logs: ParentLogs, runs: list[Run], since: date | None) -> dict[str, object]:
    failures = [run for run in runs if run.failed and run.parent_session]
    counts: Counter[str] = Counter()
    for path in logs.files:
        session = Session("", "")
        parent = logs.parent_session(path) if logs.parent_session else None
        for user_input in logs.read_inputs(iter_json_lines(path, session)):
            if not is_host_request(user_input.text):
                continue
            asked_at = user_input.timestamp
            if since is not None and asked_at is None:
                counts["undated"] += 1
                continue
            if since is not None and asked_at is not None and utc_day(asked_at) < since:
                continue
            counts["total"] += 1
            counts["after_failure"] += asked_at is not None and any(
                run.parent_session == parent and run.started_at < asked_at for run in failures
            )
        counts["bad_lines"] += session.bad_lines
        counts["unreadable"] += session.unreadable
    return {
        "sessions": len(logs.files),
        "total": counts["total"],
        "after_worker_failure": counts["after_failure"] if logs.parent_session else None,
        "undated": counts["undated"],
        "bad_lines": counts["bad_lines"],
        "unreadable_files": counts["unreadable"],
    }


def utc_day(value: datetime) -> date:
    return value.astimezone(UTC).date()


def format_time(value: datetime) -> str:
    return value.astimezone(UTC).strftime("%Y-%m-%dT%H:%M:%SZ")


def default_worker_log() -> Path:
    """Follow the same rules as container-worker.sh, where an empty variable counts as unset."""
    if path := os.environ.get(RUN_LOG_VARIABLE):
        return Path(path)
    state_home = os.environ.get("CLAUDE_CODE_KIT_STATE_HOME")
    if not state_home:
        base = os.environ.get("XDG_STATE_HOME") or Path.home() / ".local" / "state"
        state_home = str(Path(base) / "claude-code-kit")
    return Path(state_home) / "container-worker" / "runs.jsonl"


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument(
        "--since", type=date.fromisoformat, metavar="YYYY-MM-DD", help="only runs and requests from this UTC day"
    )
    parser.add_argument("--worker-log", type=Path, default=default_worker_log())
    parser.add_argument("--claude-dir", type=Path, default=Path.home() / ".claude" / "projects")
    parser.add_argument("--codex-dir", type=Path, default=Path.home() / ".codex" / "sessions")
    parser.add_argument("--agy-dir", type=Path, default=Path.home() / ".gemini" / "antigravity-cli" / "brain")
    return parser


def usage_report(runs: list[Run]) -> dict[str, object]:
    ordered = sorted(runs, key=lambda r: r.started_at)
    rows = [dict(timestamp=format_time(r.started_at), repo=r.repo, branch=r.branch,
                 worker_agent=r.worker_agent, worker_session_id=r.worker_session_id,
                 subcommand=r.subcommand, compacted=r.compacted, **r.metrics) for r in ordered]

    def grouped(*keys: str) -> list[dict[str, object]]:
        groups: dict[tuple[object, ...], list[Run]] = {}
        for row, item in zip(rows, ordered):
            key = tuple(row[k] for k in keys)
            if key[-1] is not None:
                groups.setdefault(key, []).append(item)
        result = []
        for key, items in groups.items():
            summary: dict[str, object] = dict(zip(keys, key))
            observed = [r.compacted for r in items if r.compacted is not None]
            summary.update(runs=len(items), compacted_runs=sum(observed) if observed else None,
                           compaction_observed_runs=len(observed),
                           peak_progression=[r.metrics["peak_context_tokens"] for r in items])
            for name in METRICS:
                values = [v for r in items if (v := r.metrics[name]) is not None]
                summary[name + "_observed_runs"] = len(values)
                summary[name] = (max(values) if name == "peak_context_tokens" else sum(values)) if values else None
            result.append(summary)
        return result

    return dict(runs=rows, by_session=grouped("repo", "worker_agent", "worker_session_id"),
                by_branch=grouped("repo", "branch"), by_subcommand=grouped("subcommand"))


def run(args: argparse.Namespace) -> dict[str, object]:
    log = read_run_log(args.worker_log)
    selected = [run for run in log.runs if args.since is None or utc_day(run.started_at) >= args.since]
    parents = {
        AGENT_CLAUDE: ParentLogs(sorted(args.claude_dir.glob("*/*.jsonl")), claude_inputs, lambda path: path.stem),
        AGENT_CODEX: ParentLogs(
            sorted(args.codex_dir.glob("**/rollout-*.jsonl")), codex_inputs, codex_parent_session
        ),
        AGENT_AGY: ParentLogs(agy_transcripts(args.agy_dir), agy_inputs, None),
    }
    return {
        "since": args.since.isoformat() if args.since else None,
        "worker_log": {
            "status": log.status,
            "first_run": format_time(min(run.started_at for run in log.runs)) if log.runs else None,
            "bad_lines": log.bad_lines,
            "invalid_records": log.invalid_records,
        },
        "usage": usage_report(selected),
        "worker_runs": {
            "total": summarize(selected),
            "by_worker_agent": summarize_by(selected, lambda run: run.worker_agent),
            "by_repo": summarize_by(selected, lambda run: run.repo),
            "by_subcommand": summarize_by(selected, lambda run: run.subcommand),
        },
        "failures": [
            {
                "timestamp": format_time(run.started_at),
                "repo": run.repo,
                "subcommand": run.subcommand,
                "worker_agent": run.worker_agent,
                "outcome": run.outcome,
                "reason": run.reason,
                "duration_sec": run.duration_sec,
            }
            for run in selected
            if run.failed
        ],
        # A failure before --since can still explain a later request, so all runs are passed.
        "no_container": {agent: count_host_requests(logs, log.runs, args.since) for agent, logs in parents.items()},
    }


def main() -> int:
    emit_json(run(build_parser().parse_args()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
