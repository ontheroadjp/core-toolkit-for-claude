"""Read one worker session inside its read-only volume, or Codex review stdout."""
from __future__ import annotations

import json
import sys
from datetime import datetime
from pathlib import Path


def timestamp(value: str) -> datetime:
    result = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if result.tzinfo is None:
        raise ValueError("missing timezone")
    return result


def count(value: object) -> int:
    if type(value) is not int or value < 0:
        raise ValueError("invalid count")
    return value


def measure(agent: str, path: Path, start: datetime, end: datetime) -> dict[str, int | bool | None]:
    seen: set[str | int] = set()
    turns = uncached = reads = writes = output = peak = 0
    compacted = False
    review = agent == "review"
    with path.open(encoding="utf-8") as stream:
        for line in stream:
            row = json.loads(line)
            kind = row.get("type")
            if review:
                if kind != "turn.completed":
                    continue
                usage = row["usage"]
            else:
                if (agent == "claude" and kind == "system" and row.get("subtype") == "compact_boundary") or (
                    agent == "codex" and kind == "compacted"
                ):
                    compacted |= start <= timestamp(row["timestamp"]) <= end
                    continue
                if agent == "claude" and kind == "assistant":
                    message = row["message"]
                    key = message["id"]
                    if not isinstance(key, str) or not key:
                        raise ValueError("invalid message id")
                    usage = message["usage"]
                elif agent == "codex" and kind == "event_msg" and row["payload"]["type"] == "token_count":
                    info = row["payload"].get("info")
                    if info is None:
                        continue
                    key = count(info["total_token_usage"]["total_tokens"])
                    usage = info["last_token_usage"]
                elif agent == "agy" and kind == "PLANNER_RESPONSE":
                    key = count(row["step_index"])
                    usage = row
                else:
                    continue
                # A resume can repeat the preceding run's last usage (#767).
                if key in seen:
                    continue
                seen.add(key)
                if not start <= timestamp(row["created_at" if agent == "agy" else "timestamp"]) <= end:
                    continue

            tokens = count(usage["input_tokens"])
            if agent == "claude":
                read = count(usage["cache_read_input_tokens"])
                write = count(usage["cache_creation_input_tokens"])
                context = tokens + read + write
            elif agent == "agy":
                read = count(usage["cache_read_tokens"])
                write = 0
                context = tokens + read
            else:
                read = count(usage["cached_input_tokens"])
                write = count(usage["cache_write_input_tokens"])
                context = tokens
                tokens = count(tokens - read)
            turns += 1
            uncached += tokens
            reads += read
            writes += write
            output += count(usage["output_tokens"])
            peak = max(peak, context)

    if not turns:
        return {"compacted": True} if compacted else {}
    return dict(turns=None if review else turns, input_tokens=uncached, cache_read_tokens=reads,
                cache_write_tokens=None if agent == "agy" else writes, output_tokens=output,
                peak_context_tokens=None if review else peak,
                compacted=None if review or agent == "agy" else compacted)


def main() -> None:
    agent, source, first, last, *session = sys.argv[1:]
    path = Path(source)
    if session:
        uid, = session
        pattern = {"claude": f"projects/*/{uid}.jsonl",
                   "codex": f"sessions/*/*/*/rollout-*-{uid}.jsonl",
                   "agy": f"brain/{uid}/.system_generated/logs/transcript.jsonl"}[agent]
        path, = path.glob(pattern)
    print(json.dumps(measure(agent, path, timestamp(first), timestamp(last))))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, TypeError, AttributeError, KeyError):
        sys.exit("worker metrics unavailable")
