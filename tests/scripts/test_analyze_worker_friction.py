"""Tests for scripts/analyze_worker_friction.py, run as a command on synthetic logs."""

from __future__ import annotations

import hashlib
import json
import os
import subprocess
import sys
from collections.abc import Callable
from pathlib import Path

import pytest

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "analyze_worker_friction.py"
SECRET = "sk-secret-value"
THREAD = "0199a213-81c0-7800-8aa1-bbab2a035a53"
CODEX_SESSION = f"codex-{hashlib.sha256(THREAD.encode()).hexdigest()[:16]}"
EARLY, FAILURE_TIME, LATE = "2026-12-01T08:00:00Z", "2026-12-10T08:00:00Z", "2026-12-20T08:00:00Z"
HOST_REQUEST = f"/work --no-container #1 {SECRET}"

Request = tuple[str, str | None]  # user text, time


def write(path: Path, rows: list[dict[str, object]]) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("".join(json.dumps(row) + "\n" for row in rows), encoding="utf-8")
    return path


def timed(row: dict[str, object], key: str, time: str | None) -> dict[str, object]:
    return row if time is None else {key: time, **row}


def claude_log(root: Path, requests: list[Request], name: str = "parent-1") -> Path:
    rows = [timed({"type": "user", "message": {"content": text}}, "timestamp", time) for text, time in requests]
    return write(root / "claude" / "project" / f"{name}.jsonl", rows)


def codex_log(root: Path, requests: list[Request], name: str = THREAD) -> Path:
    rows: list[dict[str, object]] = []
    for text, time in requests:
        message = {"type": "message", "role": "user", "content": [{"type": "input_text", "text": text}]}
        rows.append(timed({"type": "response_item", "payload": message}, "timestamp", time))
        rows.append(timed({"type": "event_msg", "payload": {"type": "user_message", "message": text}}, "timestamp", time))
    return write(root / "codex" / "2026" / "12" / "20" / f"rollout-2026-12-20T08-00-00-{name}.jsonl", rows)


def agy_log(root: Path, requests: list[Request], name: str = "s1", file: str = "transcript_full.jsonl") -> Path:
    rows = [
        timed({"type": "USER_INPUT", "content": f"<USER_REQUEST>\n{text}\n</USER_REQUEST>\n<X></X>"}, "created_at", time)
        for text, time in requests
    ]
    return write(root / "agy" / name / ".system_generated" / "logs" / file, rows)


LOGS: dict[str, Callable[..., Path]] = {"claude": claude_log, "codex": codex_log, "agy": agy_log}
every_agent = pytest.mark.parametrize("agent", LOGS)


def record(**changes: object) -> dict[str, object]:
    """A line as container-worker.sh writes it."""
    return {
        "schema": 1,
        "ts": FAILURE_TIME,
        "duration_sec": 100,
        "repo": "repo-a",
        "branch": "main",
        "subcommand": "start",
        "worker_agent": "claude",
        "approved": False,
        "status": "ok",
        "error_reason": None,
        "exit_code": 0,
        "worker_exit_code": 0,
        "container_state": "removed",
        "image_built": False,
        "parent_session": "parent-1",
        **changes,
    }


def execute(root: Path, *options: str) -> str:
    directories = [text for name in LOGS for text in (f"--{name}-dir", str(root / name))]
    command = [sys.executable, str(SCRIPT), "--worker-log", str(root / "runs.jsonl"), *directories, *options]
    result = subprocess.run(command, capture_output=True, text=True, check=False)
    assert result.returncode == 0, result.stderr
    return result.stdout


def report(root: Path, records: list[dict[str, object]], *options: str) -> dict:
    write(root / "runs.jsonl", records)
    return json.loads(execute(root, *options))


def nonzero(counts: dict[str, int]) -> dict[str, int]:
    return {name: count for name, count in counts.items() if count}


def test_usage_across_branches(tmp_path: Path) -> None:
    usage = report(tmp_path, [
        record(worker_session_id="one", input_tokens=2, peak_context_tokens=20, compacted=False),
        record(worker_session_id="one", subcommand="resume", branch="feat", input_tokens=4,
               peak_context_tokens=45, compacted=True),
        record(subcommand="review", input_tokens=True),
    ])["usage"]
    session, = usage["by_session"]
    assert session["peak_progression"] == [20, 45]
    assert session["input_tokens"] == 6 and session["compacted_runs"] == 1
    assert [b["input_tokens"] for b in usage["by_branch"]] == [2, 4]
    assert usage["by_subcommand"][-1]["input_tokens"] is None
    assert usage["runs"][-1]["compacted"] is None


def test_outcomes_reasons_and_durations_are_grouped(tmp_path: Path) -> None:
    data = report(
        tmp_path,
        [
            record(duration_sec=100),
            record(duration_sec=300, subcommand="resume", approved=True, repo="repo-b"),
            record(duration_sec=800, worker_agent="codex", status="timeout"),
            record(duration_sec=1, status="environment_error", error_reason="image"),
            record(duration_sec=2, worker_agent=None, repo=None, status="environment_error", error_reason="other"),
            record(duration_sec=20, subcommand="review", worker_agent="agy", status="failed", error_reason="agent_error"),
            record(duration_sec=30, status="interrupted"),
        ],
    )
    runs = data["worker_runs"]
    total = runs["total"]
    assert (total["runs"], total["failures"]) == (7, 5)
    assert total["status"] == {"ok": 2, "failed": 1, "timeout": 1, "interrupted": 1, "environment_error": 2}
    assert nonzero(total["error_reasons"]) == {"image": 1, "other": 1, "agent_error": 1}
    assert total["duration_sec"] == {"median": 100, "max": 800}  # without the environment errors
    assert {name: row["runs"] for name, row in runs["by_worker_agent"].items()} == {
        "(unresolved)": 1,
        "agy": 1,
        "claude": 4,
        "codex": 1,
    }
    assert nonzero(runs["by_worker_agent"]["codex"]["status"]) == {"timeout": 1}
    assert {name: row["failures"] for name, row in runs["by_repo"].items()} == {
        "(unresolved)": 1,
        "repo-a": 4,
        "repo-b": 0,
    }
    assert runs["by_subcommand"]["resume"]["duration_sec"] == {"median": 300, "max": 300}
    assert runs["by_repo"]["(unresolved)"]["duration_sec"] == {"median": None, "max": None}
    assert data["failures"][0] == {
        "timestamp": FAILURE_TIME,
        "repo": "repo-a",
        "subcommand": "start",
        "worker_agent": "codex",
        "outcome": "timeout",
        "reason": None,
        "duration_sec": 800,
    }


def test_missing_log_is_not_zero_runs(tmp_path: Path) -> None:
    assert json.loads(execute(tmp_path))["worker_log"]["status"] == "missing"
    empty = report(tmp_path, [])
    assert (empty["worker_log"]["status"], empty["worker_runs"]["total"]["runs"]) == ("ok", 0)
    (tmp_path / "runs.jsonl").unlink()
    (tmp_path / "runs.jsonl").mkdir()
    assert json.loads(execute(tmp_path))["worker_log"]["status"] == "unreadable"


@pytest.mark.parametrize(
    "changes",
    [
        {"schema": 2},
        {"ts": "yesterday"},
        {"duration_sec": None},
        {"duration_sec": -1},
        {"subcommand": "build"},
        {"status": "unknown"},
        {"worker_agent": "other"},
        {"error_reason": SECRET},
        {"status": ["ok"]},
    ],
)
def test_invalid_record_is_reported_and_not_counted(tmp_path: Path, changes: dict[str, object]) -> None:
    data = report(tmp_path, [record(), record(**changes)])
    assert (data["worker_log"]["invalid_records"], data["worker_runs"]["total"]["runs"]) == (1, 1)
    assert SECRET not in json.dumps(data)


def test_damaged_lines_are_reported(tmp_path: Path) -> None:
    path = write(tmp_path / "runs.jsonl", [record()])
    path.write_text(f'{{"cut\n[]\n{path.read_text(encoding="utf-8")}', encoding="utf-8")
    for make_log in LOGS.values():
        path = make_log(tmp_path, [(HOST_REQUEST, LATE)])
        path.write_text(f'{{"cut\n[]\n{path.read_text(encoding="utf-8")}', encoding="utf-8")
    data = json.loads(execute(tmp_path))
    assert (data["worker_log"]["bad_lines"], data["worker_runs"]["total"]["runs"]) == (2, 1)
    assert [(row["bad_lines"], row["total"]) for row in data["no_container"].values()] == [(2, 1)] * 3


def test_since_uses_utc_days(tmp_path: Path) -> None:
    records = [record(ts=time) for time in ("2026-12-09T23:59:59Z", "2026-12-10T00:00:00Z", "2026-12-10T01:00:00+09:00")]
    data = report(tmp_path, records, "--since", "2026-12-10")
    assert data["since"] == "2026-12-10"
    assert data["worker_runs"]["total"]["runs"] == 1  # the last one is still the 9th in UTC
    assert data["worker_log"]["first_run"] == "2026-12-09T16:00:00Z"
    assert report(tmp_path, records)["worker_runs"]["total"]["runs"] == 3


@every_agent
def test_since_filters_host_requests(tmp_path: Path, agent: str) -> None:
    LOGS[agent](tmp_path, [(HOST_REQUEST, EARLY), (HOST_REQUEST, LATE), (HOST_REQUEST, None)])
    counted = json.loads(execute(tmp_path, "--since", "2026-12-10"))["no_container"][agent]
    assert (counted["total"], counted["undated"]) == (1, 1)
    counted = json.loads(execute(tmp_path))["no_container"][agent]
    assert (counted["total"], counted["undated"]) == (3, 0)


def test_invalid_since_is_refused(tmp_path: Path) -> None:
    command = [sys.executable, str(SCRIPT), "--since", "last week"]
    assert subprocess.run(command, capture_output=True, check=False, cwd=tmp_path).returncode == 2


@pytest.mark.parametrize(("agent", "session"), [("claude", "parent-1"), ("codex", CODEX_SESSION)])
def test_host_request_after_a_failure_of_the_same_session(tmp_path: Path, agent: str, session: str) -> None:
    LOGS[agent](tmp_path, [(HOST_REQUEST, EARLY), (HOST_REQUEST, LATE)])

    def after_failure(*options: str, **changes: object) -> int:
        failure = record(**{"status": "failed", "error_reason": "no_result", "parent_session": session, **changes})
        return report(tmp_path, [failure], *options)["no_container"][agent]["after_worker_failure"]

    assert after_failure() == 1
    assert after_failure("--since", "2026-12-15") == 1  # the failure itself is older
    assert after_failure(parent_session="another-session") == 0
    assert after_failure(parent_session=None) == 0
    assert after_failure(status="ok", error_reason=None) == 0


def test_agy_requests_cannot_be_linked_to_a_failure(tmp_path: Path) -> None:
    agy_log(tmp_path, [(HOST_REQUEST, LATE)])
    counted = report(tmp_path, [record(status="failed", parent_session="s1")])["no_container"]["agy"]
    assert (counted["total"], counted["after_worker_failure"]) == (1, None)


@every_agent
def test_only_requests_are_counted_and_no_text_is_shown(tmp_path: Path, agent: str) -> None:
    texts = [
        HOST_REQUEST,
        "$review-merge --no-container #2",
        "/work-multi #3 --no-container",
        f"/work #1 {SECRET}",
        "Why does `/work --no-container` exist?",
        "/work #1\nexplain --no-container",
        "/workshop --no-container",
    ]
    LOGS[agent](tmp_path, [(text, LATE) for text in texts])
    output = execute(tmp_path)
    assert {name: row["total"] for name, row in json.loads(output)["no_container"].items()} == {
        name: 3 if name == agent else 0 for name in LOGS
    }
    assert SECRET not in output


def test_claude_slash_command_markup_is_a_request(tmp_path: Path) -> None:
    tagged = "<command-message>work</command-message>\n<command-name>/work</command-name>\n"
    claude_log(tmp_path, [(f"{tagged}<command-args>--no-container #1</command-args>", LATE)])
    assert json.loads(execute(tmp_path))["no_container"]["claude"]["total"] == 1


def test_runs_in_parent_transcripts_are_not_counted_again(tmp_path: Path) -> None:
    command = "bash .toolkit/scripts/container-worker.sh start prompt.md"
    header = "worker_status: failed\nworker_agent: claude\nsession_id: unknown\ncontainer: removed\n---\n"
    path = claude_log(tmp_path, [("/work #1", EARLY)])
    call = {"type": "tool_use", "id": "t1", "name": "Bash", "input": {"command": command}}
    result = {"type": "tool_result", "tool_use_id": "t1", "content": [{"type": "text", "text": header}]}
    rows = [
        {"type": "assistant", "timestamp": LATE, "message": {"content": [call]}},
        {"type": "user", "timestamp": LATE, "message": {"content": [result]}},
    ]
    with path.open("a", encoding="utf-8") as handle:
        handle.writelines(json.dumps(row) + "\n" for row in rows)
    codex_rows = [
        {"type": "function_call", "call_id": "c1", "arguments": json.dumps({"cmd": command})},
        {"type": "function_call_output", "call_id": "c1", "output": header},
    ]
    write(
        tmp_path / "codex" / f"rollout-{THREAD}.jsonl",
        [{"timestamp": LATE, "type": "response_item", "payload": row} for row in codex_rows],
    )
    write(
        tmp_path / "agy" / "s1" / ".system_generated" / "logs" / "transcript_full.jsonl",
        [
            {"type": "PLANNER_RESPONSE", "tool_calls": [{"name": "run_command", "args": {"CommandLine": command}}]},
            {"type": "RUN_COMMAND", "created_at": LATE, "content": header},
        ],
    )
    data = report(tmp_path, [record(status="failed", error_reason="no_result")])
    assert [row["sessions"] for row in data["no_container"].values()] == [1, 1, 1]
    assert (data["worker_runs"]["total"]["runs"], data["worker_runs"]["total"]["failures"]) == (1, 1)
    assert len(data["failures"]) == 1


def test_agy_full_transcript_is_preferred(tmp_path: Path) -> None:
    requests = [(HOST_REQUEST, LATE)]
    agy_log(tmp_path, requests, "both")
    agy_log(tmp_path, requests, "both", "transcript.jsonl")
    agy_log(tmp_path, requests, "short-only", "transcript.jsonl")
    counted = json.loads(execute(tmp_path))["no_container"]["agy"]
    assert (counted["sessions"], counted["total"]) == (2, 2)


@pytest.mark.parametrize(
    ("variable", "value", "location"),
    [
        ("CLAUDE_CODE_KIT_WORKER_LOG", "custom.jsonl", "custom.jsonl"),
        ("CLAUDE_CODE_KIT_STATE_HOME", "kit", "kit/container-worker/runs.jsonl"),
        ("XDG_STATE_HOME", "xdg", "xdg/claude-code-kit/container-worker/runs.jsonl"),
        ("HOME", "", ".local/state/claude-code-kit/container-worker/runs.jsonl"),
    ],
)
def test_default_log_location(tmp_path: Path, variable: str, value: str, location: str) -> None:
    write(tmp_path / location, [record()])
    names = ("CLAUDE_CODE_KIT_WORKER_LOG", "CLAUDE_CODE_KIT_STATE_HOME", "XDG_STATE_HOME")
    environment = {name: text for name, text in os.environ.items() if name not in names}
    environment |= {"HOME": str(tmp_path), variable: str(tmp_path / value)}
    result = subprocess.run([sys.executable, str(SCRIPT)], capture_output=True, text=True, check=True, env=environment)
    assert json.loads(result.stdout)["worker_runs"]["total"]["runs"] == 1
