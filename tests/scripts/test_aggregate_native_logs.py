"""Tests for scripts/aggregate_native_logs.py using synthetic native-log fixtures."""

from __future__ import annotations

import argparse
import errno
import json
import os
import resource
import shutil
import subprocess
import sys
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
        "container_logs": False,
        "summary": tmp_path / "out" / "summary.jsonl",
    }
    values.update(overrides)
    return argparse.Namespace(**values)


def read_rows(path: Path) -> list[dict[str, object]]:
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines()]


def test_weekly_session_peaks_and_compaction(tmp_path: Path) -> None:
    root = tmp_path / "claude" / "proj"
    write_jsonl(root / "a.jsonl", [claude_line("a", W49), claude_line("b", W49),
        dict(type="system", subtype="compact_boundary", timestamp=W49),
        dict(type="user", isCompactSummary=True, timestamp=W49)])
    write_jsonl(root / "b.jsonl", [claude_line("c", W49, usage=(10, 0, 0, 2))])
    path = tmp_path / "codex" / "rollout-test.jsonl"
    codex_session(path, W49)
    with path.open("a") as stream:
        print(json.dumps(dict(type="compacted", timestamp=W49)), file=stream)
    agg.run(make_args(tmp_path), NOW)
    rows = {r["agent"]: r for r in read_rows(tmp_path / "out" / "summary.jsonl")}
    assert rows["claude"]["peak_context_tokens_median"] == 70
    assert rows["claude"]["peak_context_tokens_max"] == 130
    assert rows["codex"]["peak_context_tokens_max"] == 150
    for row in rows.values():
        assert row["schema"] == 3
        assert row["compactions"] == row["compacted_sessions"] == 1
        assert row["compaction_observed_sessions"] == row["peak_context_sessions"] == row["sessions"]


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


CLAUDE_VOLUME = "claude-code-kit-worker-config"
CODEX_VOLUME = "claude-code-kit-worker-config-codex"
FILE_SIZE_LIMIT = 64 * 1024

# Stands in for the Docker CLI: a volume is a directory below $FAKE_DOCKER/volumes, a local image is
# a line in $FAKE_DOCKER/images. `run` executes the given shell script on the volume directory.
FAKE_DOCKER = r"""#!/usr/bin/env bash
set -eu
[ ! -e "$FAKE_DOCKER/down" ] || { echo 'Cannot connect to the Docker daemon' >&2; exit 1; }
case "$1 $2" in
  'volume ls') ls "$FAKE_DOCKER/volumes" ;;
  'image ls') grep "^${*: -1}:" "$FAKE_DOCKER/images" || true ;;
  'run --rm')
    [ ! -e "$FAKE_DOCKER/broken" ] || { echo partial; echo 'cannot start the container' >&2; exit 125; }
    while [ "$1" != --mount ]; do shift; done
    volume=${2#*src=}; volume=${volume%%,*}
    [[ ",$2," == *,readonly,* ]] || { echo 'volume is writable' >&2; exit 125; }
    while [ "$1" != -c ]; do shift; done
    script=${2//\/volume/"$FAKE_DOCKER/volumes/$volume"}
    shift 2
    [ ! -e "$FAKE_DOCKER/fails-late" ] || { sh -c "$script" "$@"; echo 'read error' >&2; exit 2; }
    exec sh -c "$script" "$@" ;;
  *) echo "unexpected: $*" >&2; exit 64 ;;
esac
"""


@pytest.fixture
def docker(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    """A working Docker with both worker images and no volume."""
    root = tmp_path / "docker"
    (root / "volumes").mkdir(parents=True)
    (root / "images").write_text("claude-code-kit-worker-claude:1\nclaude-code-kit-worker-codex:1\n", encoding="utf-8")
    executable = tmp_path / "bin" / "docker"
    executable.parent.mkdir()
    executable.write_text(FAKE_DOCKER, encoding="utf-8")
    executable.chmod(0o755)
    monkeypatch.setenv("FAKE_DOCKER", str(root))
    monkeypatch.setenv("PATH", f"{executable.parent}{os.pathsep}{os.environ['PATH']}")
    return root


def add_claude_volume(docker: Path, *lines: dict[str, object]) -> Path:
    volume = docker / "volumes" / CLAUDE_VOLUME
    write_jsonl(volume / "projects" / "proj" / "worker.jsonl", list(lines or (claude_line("c1", W49),)))
    (volume / ".credentials.json").write_text("secret", encoding="utf-8")
    return volume


def add_codex_volume(docker: Path) -> Path:
    volume = docker / "volumes" / CODEX_VOLUME
    codex_session(volume / "sessions" / "2026" / "12" / "02" / "rollout-w.jsonl", W49)
    (volume / "auth.json").write_text("secret", encoding="utf-8")
    return volume


def cli_args(tmp_path: Path, *arguments: str) -> argparse.Namespace:
    """Parse real arguments, so that the defaults for the worker volumes are covered."""
    paths = ["--claude-dir", str(tmp_path / "claude"), "--codex-dir", str(tmp_path / "codex")]
    summary = ["--summary", str(tmp_path / "out" / "summary.jsonl")]
    return agg.build_parser().parse_args([*paths, *summary, *arguments])


def summary_rows(tmp_path: Path) -> list[dict[str, object]]:
    return read_rows(tmp_path / "out" / "summary.jsonl")


def test_container_logs_are_added_beside_host_logs(tmp_path: Path, docker: Path) -> None:
    write_jsonl(tmp_path / "claude" / "proj" / "s1.jsonl", [claude_line("m1", W49)])
    add_claude_volume(docker, claude_line("c1", W49), claude_line("c2", W49))
    add_codex_volume(docker)
    report, code = agg.run(cli_args(tmp_path), NOW)
    assert code == 0
    assert report["container_logs"] == {"claude": "ok", "codex": "ok"}
    # The host and the worker share agent, model and repo, but keep separate rows.
    assert [(r["source"], r["agent"], r["repo"], r["turns"]) for r in summary_rows(tmp_path)] == [
        ("container", "claude", "repo-a", 2),
        ("container", "codex", "repo-b", 2),
        ("host", "claude", "repo-a", 1),
    ]

    before = (tmp_path / "out" / "summary.jsonl").read_text(encoding="utf-8")
    report, _ = agg.run(cli_args(tmp_path), NOW)
    assert (report["rows_appended"], report["rows_already_present"]) == (0, 3)
    assert (tmp_path / "out" / "summary.jsonl").read_text(encoding="utf-8") == before


def test_backfill_adds_container_rows_to_weeks_recorded_without_source(tmp_path: Path, docker: Path) -> None:
    write_jsonl(tmp_path / "claude" / "proj" / "s1.jsonl", [claude_line("m1", W49)])
    old_row = {"schema": 1, "week": "2026-W49", "agent": "claude", "model": "claude-test", "repo": "repo-a"}
    write_jsonl(tmp_path / "out" / "summary.jsonl", [old_row])
    report, code = agg.run(cli_args(tmp_path, "--check"), NOW)
    assert (code, report["missing_weeks"]) == (0, [])

    add_claude_volume(docker)
    report, code = agg.run(cli_args(tmp_path, "--check"), NOW)
    assert (code, report["missing_weeks"]) == (1, ["2026-W49"])
    agg.run(cli_args(tmp_path, "--backfill"), NOW)
    rows = summary_rows(tmp_path)
    assert rows[0] == old_row
    assert [r["source"] for r in rows[1:]] == ["container"]
    assert agg.run(cli_args(tmp_path, "--check"), NOW)[1] == 0


def test_backfill_recovers_a_volume_that_was_unreadable_before(tmp_path: Path, docker: Path) -> None:
    add_claude_volume(docker)
    report, _ = agg.run(cli_args(tmp_path), NOW)
    assert report["container_logs"] == {"claude": "ok", "codex": "volume_missing"}
    add_codex_volume(docker)
    report, code = agg.run(cli_args(tmp_path, "--check"), NOW)
    assert (code, report["missing_weeks"]) == (1, ["2026-W49"])
    agg.run(cli_args(tmp_path, "--backfill"), NOW)
    assert [r["agent"] for r in summary_rows(tmp_path)] == ["claude", "codex"]


@pytest.mark.parametrize(
    ("failure", "status"),
    [
        ("no docker", "docker_unavailable"),
        ("daemon down", "docker_unavailable"),
        ("no volume", "volume_missing"),
        ("no image", "image_missing"),
        ("no logs directory", "no_transcripts"),
        ("empty logs directory", "no_transcripts"),
        ("read error", "read_failed"),
    ],
)
def test_unreadable_volume_does_not_stop_host_aggregation(
    tmp_path: Path, docker: Path, monkeypatch: pytest.MonkeyPatch, failure: str, status: str
) -> None:
    write_jsonl(tmp_path / "claude" / "proj" / "s1.jsonl", [claude_line("m1", W49)])
    volume = add_claude_volume(docker)
    if failure == "no docker":
        monkeypatch.setenv("PATH", str(tmp_path / "nowhere"))
    elif failure == "daemon down":
        (docker / "down").touch()
    elif failure == "no volume":
        shutil.rmtree(volume)
    elif failure == "no image":
        (docker / "images").write_text("other:1\nclaude-code-kit-worker-claude:<none>\n", encoding="utf-8")
    elif failure == "no logs directory":
        shutil.rmtree(volume / "projects")
    elif failure == "empty logs directory":
        shutil.rmtree(volume / "projects" / "proj")
    else:
        (docker / "broken").touch()
    report, code = agg.run(cli_args(tmp_path), NOW)
    assert code == 0
    assert report["container_logs"]["claude"] == status  # type: ignore[index]
    assert [r["source"] for r in summary_rows(tmp_path)] == ["host"]


def run_with_file_size_limit(tmp_path: Path, *arguments: str) -> dict[str, object]:
    """Run the script where no file can grow beyond the limit, as on a file system without space."""
    paths = ["--claude-dir", str(tmp_path / "claude"), "--codex-dir", str(tmp_path / "codex")]
    summary = ["--summary", str(tmp_path / "out" / "summary.jsonl")]
    result = subprocess.run(
        [sys.executable, str(agg.__file__), *paths, *summary, *arguments],
        preexec_fn=lambda: resource.setrlimit(resource.RLIMIT_FSIZE, (FILE_SIZE_LIMIT, FILE_SIZE_LIMIT)),
        capture_output=True,
        text=True,
        check=True,
    )
    return json.loads(result.stdout)


def add_transcript_above_limit(docker: Path) -> int:
    turns = 1000
    volume = add_claude_volume(docker, *(claude_line(f"c{i}", W49) for i in range(turns)))
    assert (volume / "projects" / "proj" / "worker.jsonl").stat().st_size > FILE_SIZE_LIMIT
    return turns


def test_aggregation_does_not_store_the_container_logs(tmp_path: Path, docker: Path) -> None:
    turns = add_transcript_above_limit(docker)
    report = run_with_file_size_limit(tmp_path, "--week", "2026-W49")
    assert report["container_logs"] == {"claude": "ok", "codex": "volume_missing"}
    assert "container_log_errors" not in report
    assert [(r["source"], r["turns"]) for r in summary_rows(tmp_path)] == [("container", turns)]


def test_export_without_space_reports_the_cause_and_leaves_no_partial_copy(tmp_path: Path, docker: Path) -> None:
    add_transcript_above_limit(docker)
    target = tmp_path / "export"
    report = run_with_file_size_limit(tmp_path, "--export-container-logs", str(target))
    assert report["container_logs"] == {"claude": "read_failed", "codex": "volume_missing"}
    assert os.strerror(errno.EFBIG) in report["container_log_errors"]["claude"]  # type: ignore[index]
    assert not (target / "claude").exists()


def test_docker_failure_reports_the_cause(tmp_path: Path, docker: Path) -> None:
    add_claude_volume(docker)
    (docker / "broken").touch()
    report, _ = agg.run(cli_args(tmp_path), NOW)
    cause = report["container_log_errors"]["claude"]  # type: ignore[index]
    assert "125" in cause
    assert "cannot start the container" in cause


def test_logs_read_before_a_failure_are_not_aggregated(tmp_path: Path, docker: Path) -> None:
    add_claude_volume(docker)
    (docker / "fails-late").touch()
    report, _ = agg.run(cli_args(tmp_path), NOW)
    assert report["container_logs"]["claude"] == "read_failed"  # type: ignore[index]
    assert report["rows_appended"] == 0

    (docker / "fails-late").unlink()
    report, _ = agg.run(cli_args(tmp_path), NOW)
    assert report["rows_appended"] == 1


def test_container_logs_select_the_same_files_as_the_host(tmp_path: Path, docker: Path) -> None:
    claude = add_claude_volume(docker)
    write_jsonl(claude / "projects" / "proj" / "worker" / "subagents" / "agent.jsonl", [claude_line("s1", W49)])
    codex = add_codex_volume(docker)
    codex_session(codex / "sessions" / "2026" / "other.jsonl", W49)
    agg.run(cli_args(tmp_path), NOW)
    assert [(r["agent"], r["sessions"]) for r in summary_rows(tmp_path)] == [("claude", 1), ("codex", 1)]


def test_no_container_logs_reads_only_the_host(tmp_path: Path, docker: Path) -> None:
    write_jsonl(tmp_path / "claude" / "proj" / "s1.jsonl", [claude_line("m1", W49)])
    add_claude_volume(docker)
    report, _ = agg.run(cli_args(tmp_path, "--no-container-logs"), NOW)
    assert report["container_logs"] is None
    assert [r["source"] for r in summary_rows(tmp_path)] == ["host"]


def test_copies_of_a_session_count_each_turn_once(tmp_path: Path) -> None:
    later = "2026-12-02T11:00:00Z"
    write_jsonl(tmp_path / "claude" / "a" / "s1.jsonl", [claude_line("m1", W49)])
    write_jsonl(tmp_path / "claude" / "b" / "s1.jsonl", [claude_line("m1", W49), claude_line("m2", later)])
    agg.run(make_args(tmp_path), NOW)
    (row,) = summary_rows(tmp_path)
    assert (row["sessions"], row["turns"], row["input_tokens"]) == (1, 2, 20)


def test_export_copies_only_transcripts(
    tmp_path: Path, docker: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    add_claude_volume(docker)
    add_codex_volume(docker)
    target = tmp_path / "export"
    summary = tmp_path / "out" / "summary.jsonl"
    arguments = ["aggregate_native_logs.py", "--export-container-logs", str(target), "--summary", str(summary)]
    monkeypatch.setattr(sys, "argv", arguments)
    assert agg.main() == 0
    assert json.loads(capsys.readouterr().out) == {"container_logs": {"claude": "ok", "codex": "ok"}}
    assert sorted(str(p.relative_to(target)) for p in target.rglob("*") if p.is_file()) == [
        "claude/projects/proj/worker.jsonl",
        "codex/sessions/2026/12/02/rollout-w.jsonl",
    ]
    assert not summary.exists()
    with pytest.raises(SystemExit):  # a second export must not mix with the first
        agg.main()


def test_week_helpers() -> None:
    assert agg.last_completed_week(datetime(2026, 12, 7, tzinfo=UTC).date()) == (2026, 49)  # Monday
    assert agg.last_completed_week(datetime(2026, 12, 6, tzinfo=UTC).date()) == (2026, 48)  # Sunday
    assert agg.week_label((2026, 9)) == "2026-W09"
    assert agg.repo_name("/x/repo/.claude/worktrees/feat") == "repo"
