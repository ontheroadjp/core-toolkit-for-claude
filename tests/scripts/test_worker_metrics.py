import json
import subprocess
import sys
from pathlib import Path

import pytest

SCRIPT = Path(__file__).resolve().parents[2] / "components/scripts/worker-metrics.py"
START = "2026-12-01T00:00:00Z"
END = "2026-12-01T00:01:00Z"


def read(tmp_path: Path, agent: str, rows: list[object]) -> dict[str, object]:
    path = tmp_path / "log"
    path.write_text("".join(json.dumps(row) + "\n" for row in rows))
    return json.loads(subprocess.check_output([sys.executable, str(SCRIPT), agent, str(path), START, END]))


def test_claude(tmp_path: Path) -> None:
    usage = dict(input_tokens=3, cache_read_input_tokens=7, cache_creation_input_tokens=1, output_tokens=4)
    row = dict(type="assistant", timestamp=START, message=dict(id="m", usage=usage))
    result = read(tmp_path, "claude", [row, row, dict(type="system", subtype="compact_boundary", timestamp=END),
                                       dict(type="user", isCompactSummary=True)])
    assert result == dict(turns=1, input_tokens=3, cache_read_tokens=7, cache_write_tokens=1,
                          output_tokens=4, peak_context_tokens=11, compacted=True)


def test_agy(tmp_path: Path) -> None:
    row = dict(type="PLANNER_RESPONSE", created_at=START, step_index=1, input_tokens=5,
               cache_read_tokens=15, output_tokens=7, text="secret")
    assert read(tmp_path, "agy", [row, row]) == dict(turns=1, input_tokens=5, cache_read_tokens=15,
        cache_write_tokens=None, output_tokens=7, peak_context_tokens=20, compacted=None)


def test_codex(tmp_path: Path) -> None:
    usage = dict(input_tokens=27664, cached_input_tokens=26404, cache_write_input_tokens=0, output_tokens=69)
    assert read(tmp_path, "review", [dict(type="turn.completed", usage=usage)]) == dict(
        turns=None, input_tokens=1260, cache_read_tokens=26404, cache_write_tokens=0,
        output_tokens=69, peak_context_tokens=None, compacted=None)

    def event(total: int, ts: str) -> dict[str, object]:
        info = dict(total_token_usage=dict(total_tokens=total), last_token_usage=usage)
        return dict(type="event_msg", timestamp=ts, payload=dict(type="token_count", info=info))

    rows = [event(1, "2026-11-30T23:59:59Z"), event(1, START), event(2, START), event(2, END),
            event(3, END), event(4, "2026-12-02T00:00:00Z"), dict(type="compacted", timestamp=END)]
    assert read(tmp_path, "codex", rows) == dict(turns=2, input_tokens=2520, cache_read_tokens=52808,
        cache_write_tokens=0, output_tokens=138, peak_context_tokens=27664, compacted=True)


def test_codex_resume_windows(tmp_path: Path) -> None:
    # The aggregate counts and maxima are from three consecutive runs (#767).
    sessions = [(13, 445019, 406064, 4282, 48263), (13, 814748, 760057, 6397, 71679),
                (6, 449749, 444429, 3332, 76981)]
    uid = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
    directory = tmp_path / "sessions/2026/12/01"
    directory.mkdir(parents=True)
    path = directory / f"rollout-time-{uid}.jsonl"
    (directory / "rollout-other.jsonl").write_text("invalid")
    total = 0
    for hour, (turns, tokens, cached, output, peak) in enumerate(sessions):
        start = f"2026-12-01T{hour:02}:00:00Z"
        end = f"2026-12-01T{hour:02}:59:59Z"
        remaining = tokens
        with path.open("a") as stream:
            for i in range(turns):
                size = peak if not i else remaining // (turns - i)
                remaining -= size
                usage = dict(input_tokens=size, cached_input_tokens=size if i else size - (tokens - cached),
                             cache_write_input_tokens=0, output_tokens=output if not i else 0)
                total += size + usage["output_tokens"]
                info = dict(total_token_usage=dict(total_tokens=total), last_token_usage=usage)
                row = dict(type="event_msg", timestamp=start, payload=dict(type="token_count", info=info))
                print(json.dumps(row), file=stream)
        result = subprocess.check_output([sys.executable, str(SCRIPT), "codex", str(tmp_path), start, end, uid])
        assert json.loads(result) == dict(turns=turns, input_tokens=tokens - cached, cache_read_tokens=cached,
            cache_write_tokens=0, output_tokens=output, peak_context_tokens=peak, compacted=False)


@pytest.mark.parametrize("value", [False, -1, None, "secret"])
def test_invalid(tmp_path: Path, value: object) -> None:
    with pytest.raises(subprocess.CalledProcessError):
        read(tmp_path, "review", [dict(type="turn.completed", usage=dict(input_tokens=value))])
