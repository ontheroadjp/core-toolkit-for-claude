"""Tests for scripts/analyze_worker_friction.py, run as a command on synthetic native logs."""

from __future__ import annotations

import json
import subprocess
import sys
from collections.abc import Callable
from pathlib import Path

import pytest

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "analyze_worker_friction.py"
WORKER = "bash .claude/scripts/container-worker.sh"
TIME = "2026-12-28T01:00:00Z"
ID_A = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
ID_B = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
SECRET = "sk-secret-value"
NO_IMAGE = "container-worker.sh: cannot build the worker image; to retry, run: container-worker.sh build --agent claude"
OLD_NO_IMAGE = "container-worker.sh: worker image not found (or Docker is unavailable); run: container-worker.sh build"
NO_DOCKER = "container-worker.sh: Docker is unavailable: no daemon"
BUILDING = "container-worker.sh: worker image kit:1 not found; building it"

Step = tuple[str, ...]  # ("user", text) | ("run", command, output) | ("read", path, output)


def header(status: str, agent: str = "claude", session: str = ID_A, answer: str = "done") -> str:
    return f"worker_status: {status}\nworker_agent: {agent}\nsession_id: {session}\ncontainer: removed\n---\n{answer}\n"


def claude_log(root: Path, steps: list[Step], name: str) -> Path:
    rows: list[dict[str, object]] = []
    for number, step in enumerate(steps):
        if step[0] == "user":
            rows.append({"type": "user", "message": {"content": step[1]}})
            continue
        tool, key = ("Bash", "command") if step[0] == "run" else ("Read", "file_path")
        use = {"type": "tool_use", "id": f"t{number}", "name": tool, "input": {key: step[1]}}
        call = {"type": "assistant", "timestamp": TIME, "cwd": "/work/repo-a", "message": {"content": [use]}}
        rows += [call, call]  # one message can be logged several times
        result = {"type": "tool_result", "tool_use_id": f"t{number}", "content": [{"type": "text", "text": step[2]}]}
        rows.append({"type": "user", "message": {"content": [result]}})
    return write(root / "claude" / "project" / f"{name}.jsonl", rows)


def codex_log(root: Path, steps: list[Step], name: str) -> Path:
    rows: list[dict[str, object]] = [{"type": "session_meta", "payload": {"cwd": "/work/repo-a"}}]
    for number, step in enumerate(steps):
        if step[0] == "user":
            content = [{"type": "input_text", "text": step[1]}]
            rows.append({"type": "response_item", "payload": {"type": "message", "role": "user", "content": content}})
            rows.append({"type": "event_msg", "payload": {"type": "user_message", "message": step[1]}})
            continue
        command = step[1] if step[0] == "run" else f"cat {step[1]}"
        tool, arguments = [
            ("exec_command", {"cmd": command}),
            ("shell_command", {"command": command}),
            ("shell", {"command": ["bash", "-lc", command]}),
        ][number % 3]
        call = {"type": "function_call", "name": tool, "arguments": json.dumps(arguments), "call_id": f"c{number}"}
        output = {"type": "function_call_output", "call_id": f"c{number}", "output": f"Exit code: 0\nOutput:\n{step[2]}"}
        rows += [{"timestamp": TIME, "type": "response_item", "payload": payload} for payload in (call, output)]
    return write(root / "codex" / "2026" / "12" / "28" / f"rollout-{name}.jsonl", rows)


def agy_log(root: Path, steps: list[Step], name: str, file: str = "transcript_full.jsonl") -> Path:
    rows: list[dict[str, object]] = []
    for number, step in enumerate(steps):
        if step[0] == "user":
            text = f"<USER_REQUEST>\n{step[1]}\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\n</ADDITIONAL_METADATA>"
            rows.append({"type": "USER_INPUT", "content": text if number else step[1]})
            continue
        command = step[1] if step[0] == "run" else f"cat {step[1]}"
        arguments = {"CommandLine": json.dumps(command) if number % 2 else command, "Cwd": "/work/repo-a"}
        call = {"name": "run_command", "args": arguments}
        rows.append({"type": "PLANNER_RESPONSE", "created_at": TIME, "tool_calls": [call]})
        rows.append({"type": "RUN_COMMAND", "created_at": TIME, "content": f"Created At: {TIME}\nOutput:\n{step[2]}"})
    return write(root / "agy" / name / ".system_generated" / "logs" / file, rows)


def write(path: Path, rows: list[dict[str, object]]) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("".join(json.dumps(row) + "\n" for row in rows), encoding="utf-8")
    return path


LOGS: dict[str, Callable[..., Path]] = {"claude": claude_log, "codex": codex_log, "agy": agy_log}
every_agent = pytest.mark.parametrize("agent", LOGS)


def execute(root: Path) -> str:
    options = [text for name in LOGS for text in (f"--{name}-dir", str(root / name))]
    result = subprocess.run([sys.executable, str(SCRIPT), *options], capture_output=True, text=True, check=False)
    assert result.returncode == 0, result.stderr
    return result.stdout


def report(root: Path, agent: str, steps: list[Step]) -> dict:
    LOGS[agent](root, steps, "s1")
    return json.loads(execute(root))["agents"][agent]


def statuses(row: dict) -> dict[str, int]:
    return {name: count for name, count in row["worker_status"].items() if count}


@every_agent
def test_counts_failures_and_host_runs_without_leaking_text(tmp_path: Path, agent: str) -> None:
    LOGS[agent](
        tmp_path,
        [
            ("user", f"/work #1 {SECRET}"),
            ("run", f"TOKEN={SECRET} {WORKER} start prompt.md", header("ok", answer=SECRET)),
            ("run", f"{WORKER} resume --approved {ID_A} p.md", header("failed", answer=SECRET)),
            ("run", f"{WORKER} start --agent codex p.md", header("timeout", "codex", ID_B)),
            ("run", f"{WORKER} review dir p.md", header("interrupted", "agy", "unknown")),
            ("run", f"{WORKER} start p.md", f"{BUILDING}\n{NO_IMAGE}\n{SECRET}"),
            ("run", f"{WORKER} start p.md", OLD_NO_IMAGE),
            ("run", f"{WORKER} start p.md", NO_DOCKER),
            ("run", f"{WORKER} start p.md", "container-worker.sh: not inside a git repository"),
            ("user", f"/work --no-container #1 {SECRET}"),
        ],
        "s1",
    )
    output = execute(tmp_path)
    data = json.loads(output)
    row = data["agents"][agent]
    assert (row["sessions"], row["worker_runs"], row["worker_failures"]) == (1, 8, 7)
    assert statuses(row) == {"ok": 1, "failed": 1, "timeout": 1, "interrupted": 1, "environment_error": 4}
    assert row["environment_errors"] == {"image": 2, "docker_unavailable": 1, "other": 1}
    assert row["no_container_runs"] == {"total": 1, "after_worker_failure": 1}
    assert [other["worker_runs"] for name, other in data["agents"].items() if name != agent] == [0, 0]
    assert data["failures"][1] == {
        "agent": agent,
        "session": "rollout-s1" if agent == "codex" else "s1",
        "timestamp": TIME,
        "repo": "repo-a",
        "subcommand": "start",
        "worker_agent": "codex",
        "outcome": "timeout",
        "reason": None,
    }
    assert SECRET not in output
    assert "prompt.md" not in output


@every_agent
def test_text_about_the_worker_is_not_a_run(tmp_path: Path, agent: str) -> None:
    row = report(
        tmp_path,
        agent,
        [
            ("run", "cat components/scripts/container-worker.sh", f"{header('failed')}{NO_IMAGE}"),
            ("run", 'grep -rn "container-worker.sh start" docs', header("failed")),
            ("run", f"cat <<'EOF' > notes.md\n{WORKER} start p.md\nEOF", ""),
            ("run", f"echo '; {WORKER} start p.md'", ""),
            ("run", f"# {WORKER} start p.md isn't run\nls", ""),
            ("run", "bash tests/scripts/test-container-worker.sh start", header("failed")),
            ("run", f"{WORKER} stop", NO_DOCKER),
            ("user", "Why does `/work --no-container` exist?"),
            ("user", "/work #1\nexplain --no-container"),
            ("user", "/workshop --no-container"),
        ],
    )
    assert (row["worker_runs"], row["worker_failures"], row["no_container_runs"]["total"]) == (0, 0, 0)


@every_agent
def test_background_result_is_counted_once(tmp_path: Path, agent: str) -> None:
    row = report(
        tmp_path,
        agent,
        [
            ("run", f"cd /work && {WORKER} start p.md > out.txt 2>&1", "running in the background"),
            ("run", f"{WORKER} start --agent codex p.md", BUILDING),
            ("read", "/tmp/codex.txt", header("failed", "codex", ID_B)),
            ("read", "/tmp/claude.txt", "".join(f"{n}\t{line}\n" for n, line in enumerate(header("ok").split("\n")))),
            ("run", f"{WORKER} resume {ID_A} p.md", "running in the background"),
            ("read", "/tmp/claude.txt", header("ok")),  # the finished run again, not the new one
        ],
    )
    assert statuses(row) == {"ok": 1, "failed": 1, "unknown": 1}


@every_agent
def test_identical_failures_of_two_runs_both_count(tmp_path: Path, agent: str) -> None:
    failed_run = ("run", f"{WORKER} start p.md", header("failed", answer="no worker result"))
    assert statuses(report(tmp_path, agent, [failed_run, failed_run])) == {"failed": 2}


def test_result_of_another_conversation_is_not_used(tmp_path: Path) -> None:
    steps = [("run", f"{WORKER} resume {ID_A} p.md", "started"), ("read", "/tmp/x", header("failed", session=ID_B))]
    assert statuses(report(tmp_path, "claude", steps)) == {"unknown": 1}


@pytest.mark.parametrize(
    "command",
    [
        f"timeout -k 5 60 {WORKER} start p.md",
        f"result=$({WORKER} start p.md)",
        "/work/.codex/scripts/container-worker.sh start \\\n  p.md",
        f'if ! {WORKER} start "$PROMPT"; then echo failed; fi',
        f"{WORKER} start --agent \"$AGENT\" p.md",
    ],
)
def test_forms_of_a_run(tmp_path: Path, command: str) -> None:
    assert statuses(report(tmp_path, "claude", [("run", command, header("failed"))])) == {"failed": 1}


def test_host_run_forms_and_order(tmp_path: Path) -> None:
    tagged = "<command-message>work</command-message>\n<command-name>/work</command-name>\n"
    row = report(
        tmp_path,
        "claude",
        [
            ("user", f"{tagged}<command-args>--no-container #1</command-args>"),
            ("user", "$review-merge --no-container #2"),
            ("run", f"{WORKER} start p.md", header("failed")),
            ("user", "/work-multi #3 --no-container"),
        ],
    )
    assert row["no_container_runs"] == {"total": 3, "after_worker_failure": 1}


def test_damaged_logs_are_reported(tmp_path: Path) -> None:
    for agent, make_log in LOGS.items():
        path = make_log(tmp_path, [("run", f"{WORKER} start p.md", header("failed"))], "s1")
        path.write_text(f'{{"cut\n[]\n{path.read_text(encoding="utf-8")}', encoding="utf-8")
    agents = json.loads(execute(tmp_path))["agents"]
    assert [(row["bad_lines"], row["worker_failures"]) for row in agents.values()] == [(2, 1)] * 3
    row = report(tmp_path, "claude", [("run", f"{WORKER} start 'p.md", "")])
    assert (row["worker_runs"], row["unparsed_commands"]) == (0, 1)


def test_agy_full_transcript_is_preferred(tmp_path: Path) -> None:
    steps = [("run", f"{WORKER} start p.md", header("failed"))]
    agy_log(tmp_path, steps, "both")
    agy_log(tmp_path, steps, "both", "transcript.jsonl")
    agy_log(tmp_path, steps, "short-only", "transcript.jsonl")
    row = json.loads(execute(tmp_path))["agents"]["agy"]
    assert (row["sessions"], row["worker_failures"]) == (2, 2)
