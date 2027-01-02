#!/usr/bin/env python3
"""Aggregate native agent logs (Claude Code transcripts, Codex sessions) by ISO week.

Reads ``~/.claude/projects/*/*.jsonl`` and ``~/.codex/sessions/**/rollout-*.jsonl``
(read-only) and the same logs in the Docker volumes of the container workers, and
appends one summary row per ``(week, source, agent, model, repo)`` to
``logs/native-weekly/summary.jsonl``. ``source`` is ``host`` or ``container``. The
summary is append-only and idempotent: a key that already exists is never rewritten.
Native logs are retained only briefly, so ``--check`` detects weeks that are missing
from the summary for any source and agent, and ``--backfill`` fills them while the
native logs still exist.

Worker volumes that cannot be read never stop the host aggregation; ``container_logs``
in the report names the reason, and ``container_log_errors`` the cause of ``read_failed``.

Metric support:
- tokens, cache ratio, sessions, turns: Claude Code and Codex.
- duplicate_reads, steps_to_first_read: Claude Code only. Codex session files have
  no structured file-read events (reads are buried in shell commands), so these
  fields are null for Codex rather than guessed.
"""

from __future__ import annotations

import argparse
import json
import statistics
import sys
import tarfile
from collections.abc import Iterable, Iterator
from dataclasses import dataclass, field
from datetime import UTC, date, datetime, timedelta
from pathlib import Path, PurePosixPath

sys.path.insert(0, str(Path(__file__).resolve().parent))

from lib.analyze_common import emit_json, repo_root  # noqa: E402
from lib.container_logs import OK, ReadResult, WorkerLogs, export_worker_logs, read_worker_logs  # noqa: E402

# Embedded per output row so the append-only summary stays parseable across future schema changes.
# 2: added `source`; rows without it are from the host (issue #690).
SCHEMA_VERSION = 3
AGENT_CLAUDE = "claude"
AGENT_CODEX = "codex"
SOURCE_HOST = "host"
SOURCE_CONTAINER = "container"
INVALID_MODELS = {"", "unknown", "<synthetic>"}
WORKTREE_MARKER = "/.claude/worktrees/"
CLAUDE_LOGS_DIR = "projects"
CODEX_LOGS_DIR = "sessions"
# Defined by container-worker.sh.
CLAUDE_VOLUME = "claude-code-kit-worker-config"
CODEX_VOLUME = "claude-code-kit-worker-config-codex"

WeekKey = tuple[int, int]
GroupKey = tuple[WeekKey, str, str, str, str]  # week, source, agent, model, repo
RowKey = tuple[str, str, str, str, str]
# Each source and agent can be unreadable on its own, so what is missing is tracked per unit.
Unit = tuple[str, str, str]  # week label, source, agent


@dataclass
class Turn:
    ts: datetime
    model: str
    cwd: str
    input: int
    cache_read: int
    cache_write: int
    output: int
    reads: list[str] | None  # None = not supported by this agent
    tool_calls: int
    context: int | None = None


@dataclass
class Session:
    agent: str
    session_id: str
    turns: list[Turn] = field(default_factory=list)
    bad_lines: int = 0
    unreadable: bool = False
    source: str = SOURCE_HOST
    boundaries: set[datetime] = field(default_factory=set)


def context_size(usage: dict[str, object], *keys: str) -> int | None:
    total = 0
    for key in keys:
        value = usage.get(key)
        if type(value) is not int or value < 0:
            return None
        total += value
    return total


def record_boundary(session: Session, data: dict[str, object]) -> None:
    ts = parse_ts(data.get("timestamp"))
    if ts is None:
        session.bad_lines += 1
    else:
        session.boundaries.add(ts)


def week_label(week: WeekKey) -> str:
    return f"{week[0]}-W{week[1]:02d}"


def parse_week_label(label: str) -> WeekKey:
    try:
        year_part, week_part = label.split("-W")
        week = (int(year_part), int(week_part))
        date.fromisocalendar(week[0], week[1], 1)
    except ValueError as exc:
        raise SystemExit(f"invalid --week value: {label!r} (expected YYYY-Www)") from exc
    return week


def week_of(ts: datetime) -> WeekKey:
    iso = ts.astimezone(UTC).isocalendar()
    return (iso.year, iso.week)


def week_start(week: WeekKey) -> date:
    return date.fromisocalendar(week[0], week[1], 1)


def week_end(week: WeekKey) -> date:
    return week_start(week) + timedelta(days=6)


def last_completed_week(today: date) -> WeekKey:
    iso = (today - timedelta(days=today.isoweekday())).isocalendar()
    return (iso.year, iso.week)


def weeks_between(first: WeekKey, last: WeekKey) -> list[WeekKey]:
    weeks: list[WeekKey] = []
    current = week_start(first)
    while current <= week_start(last):
        iso = current.isocalendar()
        weeks.append((iso.year, iso.week))
        current += timedelta(days=7)
    return weeks


def parse_ts(value: object) -> datetime | None:
    if not isinstance(value, str):
        return None
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None
    return parsed if parsed.tzinfo else parsed.replace(tzinfo=UTC)


def as_int(value: object) -> int:
    return value if isinstance(value, int) and not isinstance(value, bool) else 0


def repo_name(cwd: str) -> str:
    if WORKTREE_MARKER in cwd:
        cwd = cwd.split(WORKTREE_MARKER, 1)[0]
    return Path(cwd.rstrip("/")).name


def parse_json_lines(lines: Iterable[str], session: Session) -> Iterator[dict[str, object]]:
    for line in lines:
        if not line.strip():
            continue
        try:
            data = json.loads(line)
        except json.JSONDecodeError:
            session.bad_lines += 1
            continue
        if isinstance(data, dict):
            yield data
        else:
            session.bad_lines += 1


def iter_json_lines(path: Path, session: Session) -> Iterator[dict[str, object]]:
    try:
        with path.open(encoding="utf-8", errors="replace") as handle:
            yield from parse_json_lines(handle, session)
    except OSError:
        session.unreadable = True


def read_claude_turns(session: Session, rows: Iterable[dict[str, object]]) -> None:
    # Claude Code emits one JSONL line per content block of an assistant message, repeating
    # identical `usage` across blocks; merge turns by message.id and deduplicate tool calls
    # by tool_use.id to avoid double-counting.
    by_message: dict[str, Turn] = {}
    seen_tool_ids: set[str] = set()
    for data in rows:
        if data.get("type") == "system" and data.get("subtype") == "compact_boundary":
            record_boundary(session, data)
        if data.get("type") != "assistant":
            continue
        message = data.get("message")
        ts = parse_ts(data.get("timestamp"))
        if not isinstance(message, dict) or ts is None:
            continue
        usage = message.get("usage")
        message_id = message.get("id")
        if not isinstance(usage, dict) or not isinstance(message_id, str):
            continue
        model = message.get("model")
        cwd = data.get("cwd")
        turn = by_message.get(message_id)
        if turn is None:
            turn = Turn(
                ts=ts,
                model=model if isinstance(model, str) else "",
                cwd=cwd if isinstance(cwd, str) else "",
                input=as_int(usage.get("input_tokens")),
                context=context_size(usage, "input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"),
                cache_read=as_int(usage.get("cache_read_input_tokens")),
                cache_write=as_int(usage.get("cache_creation_input_tokens")),
                output=as_int(usage.get("output_tokens")),
                reads=[],
                tool_calls=0,
            )
            by_message[message_id] = turn
            session.turns.append(turn)
        content = message.get("content")
        if not isinstance(content, list):
            continue
        for block in content:
            if not isinstance(block, dict) or block.get("type") != "tool_use":
                continue
            tool_id = block.get("id")
            if isinstance(tool_id, str):
                if tool_id in seen_tool_ids:
                    continue
                seen_tool_ids.add(tool_id)
            turn.tool_calls += 1
            tool_input = block.get("input")
            if block.get("name") == "Read" and isinstance(tool_input, dict):
                file_path = tool_input.get("file_path")
                if isinstance(file_path, str) and turn.reads is not None:
                    turn.reads.append(file_path)
    session.turns.sort(key=lambda t: t.ts)


def read_codex_turns(session: Session, rows: Iterable[dict[str, object]]) -> None:
    cwd = ""
    model = ""
    last_total = -1
    for data in rows:
        if data.get("type") == "compacted":
            record_boundary(session, data)
        payload = data.get("payload")
        if not isinstance(payload, dict):
            continue
        kind = data.get("type")
        if kind == "session_meta":
            meta_cwd = payload.get("cwd")
            if isinstance(meta_cwd, str) and not cwd:
                cwd = meta_cwd
            meta_id = payload.get("id")
            if isinstance(meta_id, str):
                session.session_id = meta_id
        elif kind == "turn_context":
            ctx_model = payload.get("model")
            if isinstance(ctx_model, str):
                model = ctx_model
            ctx_cwd = payload.get("cwd")
            if isinstance(ctx_cwd, str) and not cwd:
                cwd = ctx_cwd
        elif kind == "event_msg" and payload.get("type") == "token_count":
            info = payload.get("info")
            ts = parse_ts(data.get("timestamp"))
            if not isinstance(info, dict) or ts is None:
                continue
            total = info.get("total_token_usage")
            last = info.get("last_token_usage")
            if not isinstance(total, dict) or not isinstance(last, dict):
                continue
            # token_count is re-emitted with an unchanged cumulative total; count a turn once.
            total_tokens = as_int(total.get("total_tokens"))
            if total_tokens == last_total:
                continue
            last_total = total_tokens
            # Sum `last_token_usage` (not `total_token_usage`, which is cumulative across the
            # session) and subtract `cached_input_tokens` because OpenAI's `input_tokens`
            # includes cached tokens (unlike Claude's).
            cached = as_int(last.get("cached_input_tokens"))
            session.turns.append(
                Turn(
                    ts=ts,
                    model=model,
                    cwd=cwd,
                    input=max(as_int(last.get("input_tokens")) - cached, 0),
                    context=context_size(last, "input_tokens"),
                    cache_read=cached,
                    cache_write=as_int(last.get("cache_write_input_tokens")),
                    output=as_int(last.get("output_tokens")),
                    reads=None,
                    tool_calls=0,
                )
            )
    # session_meta may appear after the first turn_context; backfill the session cwd.
    for turn in session.turns:
        if not turn.cwd:
            turn.cwd = cwd


def discover_host_sessions(claude_dir: Path, codex_dir: Path) -> Iterator[Session]:
    if claude_dir.is_dir():
        for path in sorted(claude_dir.glob("*/*.jsonl")):
            session = Session(AGENT_CLAUDE, path.stem)
            read_claude_turns(session, iter_json_lines(path, session))
            yield session
    if codex_dir.is_dir():
        for path in sorted(codex_dir.glob("**/rollout-*.jsonl")):
            session = Session(AGENT_CODEX, path.stem)
            read_codex_turns(session, iter_json_lines(path, session))
            yield session


def is_session_log(agent: str, path: PurePosixPath) -> bool:
    """Select the same files as discover_host_sessions. path starts with the transcript directory."""
    if agent == AGENT_CLAUDE:
        return len(path.parts) == 3  # deeper files belong to subagents
    return path.name.startswith("rollout-")


def read_container_sessions(logs: WorkerLogs) -> tuple[list[Session], ReadResult]:
    found: dict[str, Session] = {}
    read_turns = read_claude_turns if logs.agent == AGENT_CLAUDE else read_codex_turns

    def parse(tar: tarfile.TarFile, member: tarfile.TarInfo) -> None:
        path = PurePosixPath(member.name)
        content = tar.extractfile(member)
        if content is None or not is_session_log(logs.agent, path):
            return
        session = Session(logs.agent, path.stem, source=SOURCE_CONTAINER)
        # Not a TextIOWrapper: it needs seekable(), which a streamed archive does not have.
        lines = (line.decode("utf-8", errors="replace") for line in content)
        read_turns(session, parse_json_lines(lines, session))
        found[member.name] = session

    result = read_worker_logs(logs, parse)
    # An incomplete week would never be corrected, because the summary is append-only.
    if result.status != OK:
        return [], result
    # tar lists files in directory order, which is not stable.
    return [found[name] for name in sorted(found)], result


def turn_identity(turn: Turn) -> tuple[datetime, str, int, int, int, int]:
    return (turn.ts, turn.model, turn.input, turn.cache_read, turn.cache_write, turn.output)


def merge_sessions(sessions: Iterable[Session]) -> list[Session]:
    """Combine files of the same session so that turns copied between them count once.

    One of the files can hold turns that the other lacks, so no file is dropped as a whole. Equal
    turns within one file are real turns and are kept.
    """
    merged: dict[tuple[str, str, str], Session] = {}
    for session in sessions:
        first = merged.setdefault((session.source, session.agent, session.session_id), session)
        if first is session:
            continue
        known = {turn_identity(turn) for turn in first.turns}
        first.turns.extend(turn for turn in session.turns if turn_identity(turn) not in known)
        first.turns.sort(key=lambda t: t.ts)
        first.bad_lines += session.bad_lines
        first.boundaries.update(session.boundaries)
        first.unreadable = first.unreadable and session.unreadable
    return list(merged.values())


def container_workers(args: argparse.Namespace) -> tuple[WorkerLogs, ...]:
    return (
        WorkerLogs(AGENT_CLAUDE, args.claude_volume, CLAUDE_LOGS_DIR),
        WorkerLogs(AGENT_CODEX, args.codex_volume, CODEX_LOGS_DIR),
    )


def container_report(results: dict[str, ReadResult]) -> dict[str, object]:
    report: dict[str, object] = {"container_logs": {agent: result.status for agent, result in results.items()}}
    errors = {agent: result.error for agent, result in results.items() if result.error is not None}
    if errors:
        report["container_log_errors"] = errors
    return report


def load_sessions(args: argparse.Namespace) -> tuple[list[Session], dict[str, object]]:
    """Return all sessions and the report on the worker volumes."""
    sessions = list(discover_host_sessions(args.claude_dir, args.codex_dir))
    if not args.container_logs:
        return merge_sessions(sessions), {"container_logs": None}
    results: dict[str, ReadResult] = {}
    for logs in container_workers(args):
        container_sessions, results[logs.agent] = read_container_sessions(logs)
        sessions.extend(container_sessions)
    return merge_sessions(sessions), container_report(results)


@dataclass
class Group:
    sessions: set[str] = field(default_factory=set)
    peaks: dict[str, int] = field(default_factory=dict)
    compactions: dict[str, int] = field(default_factory=dict)
    turns: int = 0
    input: int = 0
    cache_read: int = 0
    cache_write: int = 0
    output: int = 0
    duplicate_reads: int = 0
    first_read_steps: list[int] = field(default_factory=list)
    reads_supported: bool = False


@dataclass
class Collected:
    groups: dict[GroupKey, Group] = field(default_factory=dict)
    skipped: list[dict[str, str]] = field(default_factory=list)
    bad_lines: int = 0


def skip_reason(session: Session) -> str | None:
    if session.unreadable:
        return "parse_error"
    if not session.turns:
        return "parse_error" if session.bad_lines else "zero_turns"
    if not any(t.cwd for t in session.turns):
        return "no_cwd"
    if all(t.model in INVALID_MODELS for t in session.turns):
        return "no_model"
    return None


def collect(sessions: Iterable[Session]) -> Collected:
    result = Collected()
    for session in sessions:
        result.bad_lines += session.bad_lines
        reason = skip_reason(session)
        if reason is not None:
            if session.turns or session.bad_lines or session.unreadable:
                result.skipped.append(
                    {
                        "source": session.source,
                        "agent": session.agent,
                        "session": session.session_id,
                        "reason": reason,
                    }
                )
            continue
        # per (week, session) read state: seen paths, tool-call counter, first-read step
        read_state: dict[WeekKey, tuple[set[str], list[int]]] = {}
        timeline: list[tuple[datetime, GroupKey]] = []
        for turn in session.turns:
            if turn.model in INVALID_MODELS or not turn.cwd:
                continue
            week = week_of(turn.ts)
            key = (week, session.source, session.agent, turn.model, repo_name(turn.cwd))
            group = result.groups.setdefault(key, Group())
            group.sessions.add(session.session_id)
            if turn.context is not None:
                group.peaks[session.session_id] = max(group.peaks.get(session.session_id, 0), turn.context)
            if not session.bad_lines:
                group.compactions.setdefault(session.session_id, 0)
                timeline.append((turn.ts, key))
            group.turns += 1
            group.input += turn.input
            group.cache_read += turn.cache_read
            group.cache_write += turn.cache_write
            group.output += turn.output
            if turn.reads is None:
                continue
            group.reads_supported = True
            seen, counter = read_state.setdefault(week, (set(), [0, -1]))
            for path in turn.reads:
                counter[0] += 1
                if counter[1] < 0:
                    counter[1] = counter[0]
                    group.first_read_steps.append(counter[1])
                if path in seen:
                    group.duplicate_reads += 1
                seen.add(path)
            # Native logs cannot uniquely identify a "target file", so steps_to_first_read
            # measures steps to the first Read; non-read tool calls in the same turn are
            # counted after reads as an approximation.
            other_calls = turn.tool_calls - len(turn.reads)
            if other_calls > 0 and counter[1] < 0:
                counter[0] += other_calls
        # Boundaries have no model. Attribute once to the preceding call in the same week.
        for ts in session.boundaries:
            previous = max((item for item in timeline if item[0] <= ts and item[1][0] == week_of(ts)), default=None)
            if previous:
                result.groups[previous[1]].compactions[session.session_id] += 1
    return result


def build_row(key: GroupKey, group: Group, generated_at: str) -> dict[str, object]:
    week, source, agent, model, repo = key
    denominator = group.input + group.cache_read + group.cache_write
    steps = round(statistics.median(group.first_read_steps), 1) if group.first_read_steps else None
    return {
        "schema": SCHEMA_VERSION,
        "week": week_label(week),
        "week_start": week_start(week).isoformat(),
        "week_end": week_end(week).isoformat(),
        "source": source,
        "agent": agent,
        "model": model,
        "repo": repo,
        "sessions": len(group.sessions),
        "peak_context_sessions": len(group.peaks),
        "peak_context_tokens_median": statistics.median(group.peaks.values()) if group.peaks else None,
        "peak_context_tokens_max": max(group.peaks.values(), default=None),
        "compaction_observed_sessions": len(group.compactions),
        "compactions": sum(group.compactions.values()) if group.compactions else None,
        "compacted_sessions": sum(n > 0 for n in group.compactions.values()) if group.compactions else None,
        "turns": group.turns,
        "input_tokens": group.input,
        "cache_read_tokens": group.cache_read,
        "cache_write_tokens": group.cache_write,
        "output_tokens": group.output,
        "cache_ratio": round(group.cache_read / denominator * 100, 1) if denominator else 0.0,
        "duplicate_reads": group.duplicate_reads if group.reads_supported else None,
        "steps_to_first_read": steps if group.reads_supported else None,
        "generated_at": generated_at,
    }


def load_summary(path: Path) -> set[RowKey]:
    keys: set[RowKey] = set()
    if not path.is_file():
        return keys
    with path.open(encoding="utf-8") as handle:
        for line in handle:
            try:
                row = json.loads(line)
            except json.JSONDecodeError:
                continue
            if isinstance(row, dict) and all(isinstance(row.get(k), str) for k in ("week", "agent", "model", "repo")):
                source = row.get("source", SOURCE_HOST)
                keys.add((row["week"], source, row["agent"], row["model"], row["repo"]))
    return keys


def append_rows(path: Path, rows: list[dict[str, object]]) -> None:
    if not rows:
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("a", encoding="utf-8") as handle:
        for row in rows:
            handle.write(json.dumps(row, ensure_ascii=False) + "\n")


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--week", metavar="YYYY-Www", help="aggregate this completed ISO week (default: last completed)")
    mode.add_argument("--backfill", action="store_true", help="aggregate every completed week missing from the summary")
    mode.add_argument("--check", action="store_true", help="list missing weeks without writing; exit 1 if any")
    mode.add_argument(
        "--export-container-logs",
        type=Path,
        metavar="DIR",
        help="only copy the container worker transcripts to DIR/<agent>/ (DIR must be empty or missing)",
    )
    parser.add_argument("--claude-dir", type=Path, default=Path.home() / ".claude" / CLAUDE_LOGS_DIR)
    parser.add_argument("--codex-dir", type=Path, default=Path.home() / ".codex" / CODEX_LOGS_DIR)
    parser.add_argument(
        "--no-container-logs",
        dest="container_logs",
        action="store_false",
        help="do not read the Docker volumes of the container workers",
    )
    parser.add_argument("--claude-volume", metavar="NAME", default=CLAUDE_VOLUME)
    parser.add_argument("--codex-volume", metavar="NAME", default=CODEX_VOLUME)
    parser.add_argument("--summary", type=Path, default=repo_root() / "logs" / "native-weekly" / "summary.jsonl")
    return parser


def export_only(args: argparse.Namespace) -> dict[str, object]:
    root: Path = args.export_container_logs
    # Old files would look like part of this export.
    if root.exists() and (not root.is_dir() or any(root.iterdir())):
        raise SystemExit(f"--export-container-logs needs an empty or missing directory: {root}")
    results = {logs.agent: export_worker_logs(logs, root / logs.agent) for logs in container_workers(args)}
    return container_report(results)


def run(args: argparse.Namespace, now: datetime | None = None) -> tuple[dict[str, object], int]:
    now = now or datetime.now(UTC)
    last_week = last_completed_week(now.date())
    sessions, container_logs_report = load_sessions(args)
    collected = collect(sessions)
    existing_keys = load_summary(args.summary)
    summary_weeks = {key[0] for key in existing_keys}
    summary_units: set[Unit] = {key[:3] for key in existing_keys}

    completed_data_weeks = {key[0] for key in collected.groups if key[0] <= last_week}
    missing_units: set[Unit] = {
        unit
        for week, source, agent, _, _ in collected.groups
        if week <= last_week and (unit := (week_label(week), source, agent)) not in summary_units
    }
    missing = sorted({parse_week_label(unit[0]) for unit in missing_units})
    gaps: list[str] = []
    if summary_weeks:
        first_summary = min(parse_week_label(label) for label in summary_weeks)
        gaps = [
            week_label(w)
            for w in weeks_between(first_summary, last_week)
            if week_label(w) not in summary_weeks and w not in completed_data_weeks
        ]

    report: dict[str, object] = {
        "last_completed_week": week_label(last_week),
        "missing_weeks": [week_label(w) for w in missing],
        "gaps_without_native_data": gaps,
        "skipped_sessions": collected.skipped,
        "bad_lines": collected.bad_lines,
        **container_logs_report,
    }
    if args.check:
        return report, 1 if missing else 0

    if args.backfill:
        targets = set(missing)
    else:
        target = parse_week_label(args.week) if args.week else last_week
        if target > last_week:
            raise SystemExit(f"week {week_label(target)} is not completed yet (last completed: {week_label(last_week)})")
        targets = {target}

    generated_at = now.strftime("%Y-%m-%dT%H:%M:%SZ")
    rows: list[dict[str, object]] = []
    skipped_existing = 0
    for key in sorted(collected.groups):
        label = week_label(key[0])
        if key[0] not in targets or (args.backfill and (label, key[1], key[2]) not in missing_units):
            continue
        if (label, *key[1:]) in existing_keys:
            skipped_existing += 1
            continue
        rows.append(build_row(key, collected.groups[key], generated_at))
    append_rows(args.summary, rows)
    report["weeks_aggregated"] = [week_label(w) for w in sorted(targets)]
    report["rows_appended"] = len(rows)
    report["rows_already_present"] = skipped_existing
    return report, 0


def main() -> int:
    args = build_parser().parse_args()
    if args.export_container_logs is not None:
        emit_json(export_only(args))
        return 0
    report, code = run(args)
    emit_json(report)
    return code


if __name__ == "__main__":
    sys.exit(main())
