"""Tests for scripts/aggregate_native_logs.py using synthetic native-log fixtures."""

from __future__ import annotations

import argparse
import json
from datetime import UTC, datetime
from pathlib import Path

import pytest

import aggregate_native_logs as agg

# 2026-12-10 (Thu) is in ISO week 2026-W50, so the last completed week is 2026-W49.
NOW = datetime(2026, 12, 10, 12, 0, tzinfo=UTC)
W49 = "2026-12-02T10:00:00Z"
W48 = "2026-11-25T10:00:00Z"
W50 = "2026-12-08T10:00:00Z"


def write_jsonl(path: Path, rows: list[object]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(r if isinstance(r, str) else json.dumps(r) for r in rows) + "\n", encoding="utf-8")


def claude_line(
    msg_id: str,
    ts: str,
    *,
    model: str = "claude-test",
    cwd: str = "/work/repo-a",
    usage: tuple[int, int, int, int] = (10, 100, 20, 5),
    tools: list[tuple[str, str, str | None]] | None = None,
) -> dict[str, object]:
    content: list[dict[str, object]] = [
        {"type": "tool_use", "id": tool_id, "name": name, "input": {"file_path": path} if path else {}}
        for tool_id, name, path in (tools or [])
    ]
    return {
        "type": "assistant",
        "timestamp": ts,
        "cwd": cwd,
        "message": {
            "id": msg_id,
            "model": model,
            "content": content,
            "usage": {
                "input_tokens": usage[0],
                "cache_read_input_tokens": usage[1],
                "cache_creation_input_tokens": usage[2],
                "output_tokens": usage[3],
            },
        },
    }


def codex_session(
    path: Path,
    ts: str,
    *,
    model: str | None = "codex-test",
    cwd: str | None = "/work/repo-b",
    totals: tuple[int, ...] = (150, 300),
) -> None:
    rows: list[object] = []
    if cwd is not None:
        rows.append({"type": "session_meta", "payload": {"id": path.stem, "cwd": cwd}})
    if model is not None:
        rows.append({"type": "turn_context", "payload": {"model": model, "cwd": cwd}})
    previous = 0
    for total in totals:
        delta = total - previous
        previous = total
        usage = {
            "input_tokens": delta,
            "cached_input_tokens": delta // 2,
            "cache_write_input_tokens": 0,
            "output_tokens": 7,
            "total_tokens": delta,
        }
        info = {"total_token_usage": {"total_tokens": total}, "last_token_usage": usage}
        rows.append({"timestamp": ts, "type": "event_msg", "payload": {"type": "token_count", "info": info}})
        # token_count is re-emitted with the same cumulative total
        rows.append({"timestamp": ts, "type": "event_msg", "payload": {"type": "token_count", "info": info}})
    write_jsonl(path, rows)


def make_args(tmp_path: Path, **overrides: object) -> argparse.Namespace:
    values: dict[str, object] = {
        "week": None,
        "backfill": False,
        "check": False,
        "claude_dir": tmp_path / "claude",
        "codex_dir": tmp_path / "codex",
        "summary": tmp_path / "out" / "summary.jsonl",
    }
    values.update(overrides)
    return argparse.Namespace(**values)


def read_rows(path: Path) -> list[dict[str, object]]:
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines()]


def test_claude_dedupes_message_ids_and_aggregates_tokens(tmp_path: Path) -> None:
    write_jsonl(
        tmp_path / "claude" / "proj" / "s1.jsonl",
        [
            claude_line("m1", W49, tools=[("t1", "Read", "/a.md")]),
            claude_line("m1", W49, tools=[("t1", "Read", "/a.md")]),  # same message re-emitted per block
            claude_line("m2", W49, tools=[("t2", "Read", "/a.md"), ("t3", "Bash", None)]),
        ],
    )
    report, code = agg.run(make_args(tmp_path), NOW)
    assert code == 0
    assert report["rows_appended"] == 1
    (row,) = read_rows(tmp_path / "out" / "summary.jsonl")
    assert row["week"] == "2026-W49"
    assert (row["agent"], row["model"], row["repo"]) == ("claude", "claude-test", "repo-a")
    assert (row["sessions"], row["turns"]) == (1, 2)
    assert row["input_tokens"] == 20
    assert row["cache_read_tokens"] == 200
    assert row["cache_write_tokens"] == 40
    assert row["output_tokens"] == 10
    assert row["cache_ratio"] == round(200 / 260 * 100, 1)
    assert row["duplicate_reads"] == 1
    assert row["steps_to_first_read"] == 1


def test_codex_tokens_and_unsupported_read_metrics(tmp_path: Path) -> None:
    codex_session(tmp_path / "codex" / "2026" / "12" / "02" / "rollout-x.jsonl", W49)
    agg.run(make_args(tmp_path), NOW)
    (row,) = read_rows(tmp_path / "out" / "summary.jsonl")
    assert (row["agent"], row["model"], row["repo"]) == ("codex", "codex-test", "repo-b")
    assert row["turns"] == 2  # duplicate token_count events are not double counted
    assert row["cache_read_tokens"] == 75 + 75
    assert row["input_tokens"] == (150 - 75) + (150 - 75)
    assert row["duplicate_reads"] is None
    assert row["steps_to_first_read"] is None


def test_splits_sessions_across_weeks_and_ignores_incomplete_week(tmp_path: Path) -> None:
    write_jsonl(
        tmp_path / "claude" / "proj" / "s1.jsonl",
        [claude_line("m1", W48), claude_line("m2", W49), claude_line("m3", W50)],
    )
    agg.run(make_args(tmp_path, backfill=True), NOW)
    rows = read_rows(tmp_path / "out" / "summary.jsonl")
    assert sorted(r["week"] for r in rows) == ["2026-W48", "2026-W49"]


def test_invalid_sessions_are_skipped_not_written(tmp_path: Path) -> None:
    write_jsonl(tmp_path / "claude" / "proj" / "nomodel.jsonl", [claude_line("m1", W49, model="<synthetic>")])
    write_jsonl(tmp_path / "claude" / "proj" / "nocwd.jsonl", [claude_line("m1", W49, cwd="")])
    write_jsonl(tmp_path / "claude" / "proj" / "empty.jsonl", ["not json", "{broken"])
    write_jsonl(tmp_path / "claude" / "proj" / "noassistant.jsonl", [{"type": "user"}])
    codex_session(tmp_path / "codex" / "rollout-nomodel.jsonl", W49, model=None)
    codex_session(tmp_path / "codex" / "rollout-nocwd.jsonl", W49, cwd=None)
    report, _ = agg.run(make_args(tmp_path), NOW)
    assert report["rows_appended"] == 0
    reasons = {(s["session"], s["reason"]) for s in report["skipped_sessions"]}  # type: ignore[attr-defined]
    assert ("nomodel", "no_model") in reasons
    assert ("nocwd", "no_cwd") in reasons
    assert ("empty", "parse_error") in reasons
    assert ("rollout-nomodel", "no_model") in reasons
    assert ("rollout-nocwd", "no_cwd") in reasons
    assert report["bad_lines"] == 2
    assert not (tmp_path / "out" / "summary.jsonl").exists()


def test_rerun_is_idempotent(tmp_path: Path) -> None:
    write_jsonl(tmp_path / "claude" / "proj" / "s1.jsonl", [claude_line("m1", W49)])
    agg.run(make_args(tmp_path), NOW)
    first = (tmp_path / "out" / "summary.jsonl").read_text(encoding="utf-8")
    report, _ = agg.run(make_args(tmp_path), NOW)
    assert report["rows_appended"] == 0
    assert report["rows_already_present"] == 1
    assert (tmp_path / "out" / "summary.jsonl").read_text(encoding="utf-8") == first


def test_check_detects_missing_weeks_and_backfill_fills_them(tmp_path: Path) -> None:
    write_jsonl(tmp_path / "claude" / "proj" / "s1.jsonl", [claude_line("m1", W48), claude_line("m2", W49)])
    report, code = agg.run(make_args(tmp_path, check=True), NOW)
    assert code == 1
    assert report["missing_weeks"] == ["2026-W48", "2026-W49"]
    assert not (tmp_path / "out" / "summary.jsonl").exists()  # --check never writes

    agg.run(make_args(tmp_path, week="2026-W49"), NOW)
    report, code = agg.run(make_args(tmp_path, check=True), NOW)
    assert (code, report["missing_weeks"]) == (1, ["2026-W48"])

    agg.run(make_args(tmp_path, backfill=True), NOW)
    report, code = agg.run(make_args(tmp_path, check=True), NOW)
    assert (code, report["missing_weeks"]) == (0, [])


def test_gap_without_native_data_is_reported(tmp_path: Path) -> None:
    write_jsonl(tmp_path / "claude" / "proj" / "s1.jsonl", [claude_line("m1", "2026-11-18T10:00:00Z")])  # W47
    agg.run(make_args(tmp_path, week="2026-W47"), NOW)
    write_jsonl(tmp_path / "claude" / "proj" / "s1.jsonl", [claude_line("m2", W49)])
    report, code = agg.run(make_args(tmp_path, check=True), NOW)
    assert code == 1
    assert report["gaps_without_native_data"] == ["2026-W48"]


def test_rejects_incomplete_week(tmp_path: Path) -> None:
    with pytest.raises(SystemExit):
        agg.run(make_args(tmp_path, week="2026-W50"), NOW)


def test_week_helpers() -> None:
    assert agg.last_completed_week(datetime(2026, 12, 7, tzinfo=UTC).date()) == (2026, 49)  # Monday
    assert agg.last_completed_week(datetime(2026, 12, 6, tzinfo=UTC).date()) == (2026, 48)  # Sunday
    assert agg.week_label((2026, 9)) == "2026-W09"
    assert agg.repo_name("/x/repo/.claude/worktrees/feat") == "repo"
