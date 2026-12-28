#!/usr/bin/env python3
"""Count container worker failures and --no-container runs in native agent logs (issue #678).

Reads the logs of the agents that ran /work or /review-merge (Claude Code, Codex CLI and
Antigravity CLI) and prints JSON. Read-only: nothing is stored, and the report never contains
prompts, commands or command output.

- worker_runs: executed `container-worker.sh start|resume|review` commands. Text that only
  mentions the script (source code, docs, searches) is not a run.
- worker_status: the result of each run. environment_error: the script ended before a worker ran
  (exit code 2). unknown: the log contains no result.
- no_container_runs: user requests such as `/work --no-container`. after_worker_failure is the
  part that followed a failed run in the same session; a retry in a new session is not linked.

Antigravity CLI logs have no public schema for command results, so its results are matched by
their content only.
"""

from __future__ import annotations

import argparse
import json
import re
import shlex
import sys
from collections import Counter
from collections.abc import Callable, Iterator
from dataclasses import dataclass, field
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from aggregate_native_logs import AGENT_CLAUDE, AGENT_CODEX, Session, iter_json_lines, repo_name  # noqa: E402
from lib.analyze_common import emit_json  # noqa: E402

AGENT_AGY = "agy"
SCRIPT_NAME = "container-worker.sh"
RUN_SUBCOMMANDS = {"start", "resume", "review"}
DEFAULT_WORKER_AGENT = "claude"
REVIEW_WORKER_AGENT = "agy"

OK = "ok"
UNKNOWN = "unknown"
ENVIRONMENT_ERROR = "environment_error"
FAILURES = ("failed", "timeout", "interrupted", ENVIRONMENT_ERROR)
OUTCOMES = (OK, *FAILURES, UNKNOWN)
REASON_IMAGE = "image"
REASON_DOCKER = "docker_unavailable"
REASON_OTHER = "other"
REASONS = (REASON_IMAGE, REASON_DOCKER, REASON_OTHER)

# The fixed header that container-worker.sh prints. The usage comment in its source does not match.
HEADER = re.compile(
    r"^[ \t]*worker_status: (?P<status>ok|failed|timeout|interrupted)\n"
    r"[ \t]*worker_agent: (?P<agent>claude|codex|agy)\n"
    r"[ \t]*session_id: (?P<session>[0-9a-f-]{36}|unknown)\n"
    r"[ \t]*container: (?:removed|LEFT BEHIND|UNKNOWN)[^\n]*",
    re.MULTILINE,
)
FINGERPRINT_LENGTH = 300
SCRIPT_MESSAGE = re.compile(r"^[ \t]*container-worker\.sh: (.+)$", re.MULTILINE)
BUILD_NOTICE = re.compile(r"worker image \S+ not found; building it")
# "worker image not found" is the wording before issue #676.
IMAGE_ERROR = re.compile(r"cannot build the worker image|worker image not found")
DOCKER_ERROR = re.compile(r"Docker is unavailable|cannot query Docker|docker not found")
LINE_NUMBER = re.compile(r"^[ \t]*\d+(?:\t|→|: )", re.MULTILINE)  # added by file reading tools

HEREDOC = re.compile(r"(?<!<)<<-?[ \t]*(['\"]?)(\w+)\1([^\n]*)\n.*?^[ \t]*\2[ \t]*$", re.DOTALL | re.MULTILINE)
COMMENT_LINE = re.compile(r"^[ \t]*#[^\n]*$", re.MULTILINE)
SHELL_PUNCTUATION = ";()<>|&\n"
ASSIGNMENT = re.compile(r"\w+=")
COMMAND_PREFIXES = {"env", "nohup", "time", "exec", "command", "setsid", "if", "then", "else", "do", "!", "{"}
DURATION = re.compile(r"\d+(?:\.\d+)?[smhd]?")
SHELLS = {"bash", "sh"}

HOST_REQUEST = re.compile(r"\s*[/$](?:work|work-multi|work-multi-auto|review-merge)(?=\s)([^\n]*)")
NO_CONTAINER = "--no-container"
CLAUDE_COMMAND_NAME = re.compile(r"<command-name>(.*?)</command-name>", re.DOTALL)
CLAUDE_COMMAND_ARGS = re.compile(r"<command-args>(.*?)</command-args>", re.DOTALL)
AGY_REQUEST = re.compile(r"\s*<USER_REQUEST>(.*?)</USER_REQUEST>", re.DOTALL)


@dataclass(frozen=True)
class UserInput:
    text: str


@dataclass(frozen=True)
class Command:
    text: str
    call_id: str | None
    timestamp: str | None
    cwd: str


@dataclass(frozen=True)
class Output:
    text: str
    call_id: str | None
    source: str  # what was read; the same source with the same result is a re-read


Event = UserInput | Command | Output


@dataclass
class Run:
    subcommand: str
    worker_agent: str | None  # None = given by a shell variable
    worker_session: str | None
    call_id: str | None
    timestamp: str | None
    repo: str | None
    outcome: str = UNKNOWN
    reason: str | None = None


@dataclass
class SessionFriction:
    runs: list[Run] = field(default_factory=list)
    no_container: int = 0
    no_container_after_failure: int = 0
    unparsed_commands: int = 0


# --- Log adapters: everything that differs between the agents' log formats is in this section. ---


def text_of(value: object) -> str:
    """Join the text of a tool result, which is a string or a list of content blocks."""
    if isinstance(value, str):
        return value
    if isinstance(value, list):
        return "\n".join(text_of(item) for item in value)
    if isinstance(value, dict):
        return text_of(value.get("text") or value.get("content") or value.get("output"))
    return ""


def as_str(value: object) -> str | None:
    return value if isinstance(value, str) else None


def claude_user_text(content: object) -> str:
    text = text_of([b for b in content if isinstance(b, dict) and b.get("type") == "text"]) if isinstance(
        content, list
    ) else text_of(content)
    if text.lstrip().startswith("<command-"):
        name, args = CLAUDE_COMMAND_NAME.search(text), CLAUDE_COMMAND_ARGS.search(text)
        return f"{name[1].strip()} {args[1].strip() if args else ''}" if name else ""
    return text


def claude_events(rows: Iterator[dict[str, object]]) -> Iterator[Event]:
    sources: dict[str, str] = {}
    for data in rows:
        message = data.get("message")
        if not isinstance(message, dict):
            continue
        content = message.get("content")
        blocks = [b for b in content if isinstance(b, dict)] if isinstance(content, list) else []
        if data.get("type") == "assistant":
            for block in blocks:
                call_id, tool_input = as_str(block.get("id")), block.get("input")
                # A message can be logged more than once; its tool calls keep their IDs.
                if block.get("type") != "tool_use" or call_id is None or call_id in sources:
                    continue
                if not isinstance(tool_input, dict):
                    continue
                command = as_str(tool_input.get("command"))
                sources[call_id] = command or as_str(tool_input.get("file_path")) or call_id
                if block.get("name") == "Bash" and command:
                    yield Command(command, call_id, as_str(data.get("timestamp")), as_str(data.get("cwd")) or "")
        elif data.get("type") == "user":
            for block in blocks:
                if block.get("type") == "tool_result":
                    call_id = as_str(block.get("tool_use_id"))
                    yield Output(text_of(block.get("content")), call_id, sources.get(call_id or "", ""))
            if not data.get("isMeta"):
                yield UserInput(claude_user_text(content))


def codex_command(arguments: dict[str, object]) -> str | None:
    command = arguments.get("cmd", arguments.get("command"))
    if isinstance(command, list) and all(isinstance(word, str) for word in command):
        # ["bash", "-lc", "<script>"] carries the shell text in its last word.
        is_script = len(command) == 3 and re.fullmatch(r"-l?c", command[1])
        return command[2] if is_script else shlex.join(command)
    return as_str(command)


def codex_events(rows: Iterator[dict[str, object]]) -> Iterator[Event]:
    cwd = ""
    sources: dict[str, str] = {}
    for data in rows:
        payload = data.get("payload")
        if not isinstance(payload, dict):
            continue
        kind, call_id = payload.get("type"), as_str(payload.get("call_id"))
        if data.get("type") in ("session_meta", "turn_context"):
            cwd = as_str(payload.get("cwd")) or cwd
        elif data.get("type") == "event_msg" and kind == "user_message":
            # The same input is also logged as a response_item; only this one is counted.
            yield UserInput(as_str(payload.get("message")) or "")
        elif data.get("type") == "response_item" and kind == "function_call":
            raw = as_str(payload.get("arguments")) or ""
            sources[call_id or ""] = raw
            try:
                arguments = json.loads(raw)
            except json.JSONDecodeError:
                continue  # free-form arguments belong to tools that do not run commands
            command = codex_command(arguments) if isinstance(arguments, dict) else None
            if command:
                yield Command(command, call_id, as_str(data.get("timestamp")), cwd)
        elif data.get("type") == "response_item" and kind == "function_call_output":
            yield Output(text_of(payload.get("output")), call_id, sources.get(call_id or "", ""))


def agy_argument(value: object) -> str | None:
    text = as_str(value)
    if text and text.startswith('"'):
        # Argument values can be JSON strings inside the JSON record.
        try:
            return as_str(json.loads(text)) or text
        except json.JSONDecodeError:
            return text
    return text


def agy_events(rows: Iterator[dict[str, object]]) -> Iterator[Event]:
    for position, data in enumerate(rows):
        kind = data.get("type")
        content = text_of(data.get("content"))
        if kind == "USER_INPUT":
            request = AGY_REQUEST.match(content)
            yield UserInput(request[1] if request else content)
        elif kind == "PLANNER_RESPONSE":
            calls = data.get("tool_calls")
            for call in calls if isinstance(calls, list) else []:
                arguments = call.get("args") if isinstance(call, dict) else None
                if not isinstance(arguments, dict) or call.get("name") != "run_command":
                    continue
                command = agy_argument(arguments.get("CommandLine"))
                if command:
                    yield Command(command, None, as_str(data.get("created_at")), agy_argument(arguments.get("Cwd")) or "")
        elif kind != "CONVERSATION_HISTORY":
            yield Output(content, None, f"step {position}")


# --- End of the log adapters. ---


def simple_commands(command: str) -> list[list[str]]:
    """Split shell text into the words of its simple commands. Raises ValueError on open quotes."""
    text = HEREDOC.sub(r"\3\n", command.replace("\\\n", " "))
    lexer = shlex.shlex(COMMENT_LINE.sub("", text), posix=True, punctuation_chars=SHELL_PUNCTUATION)
    lexer.whitespace = " \t\r"
    lexer.whitespace_split = True
    lexer.commenters = ""
    commands: list[list[str]] = [[]]
    for token in lexer:
        if token and set(token) <= set(SHELL_PUNCTUATION):
            commands.append([])
        else:
            commands[-1].append(token)
    return commands


def executed_words(words: list[str]) -> list[str]:
    """Drop what may precede the executed program: assignments, wrappers and the shell."""
    rest = list(words)
    while rest and (ASSIGNMENT.match(rest[0]) or rest[0] in COMMAND_PREFIXES):
        rest.pop(0)
    if rest and rest[0] == "timeout":
        rest.pop(0)
        while rest and (rest[0].startswith("-") or DURATION.fullmatch(rest[0])):
            rest.pop(0)
    if rest and Path(rest[0]).name in SHELLS:
        rest.pop(0)
    return rest


def literal(word: str) -> str | None:
    return None if "$" in word else word


def find_runs(command: Command) -> list[Run]:
    runs = []
    for words in simple_commands(command.text):
        words = executed_words(words)
        if len(words) < 2 or Path(words[0]).name != SCRIPT_NAME or words[1] not in RUN_SUBCOMMANDS:
            continue
        subcommand, arguments = words[1], words[2:]
        agent: str | None = REVIEW_WORKER_AGENT if subcommand == "review" else DEFAULT_WORKER_AGENT
        while arguments and arguments[0].startswith("--"):
            if arguments[0] == "--agent" and len(arguments) > 1:
                agent = literal(arguments[1])
                arguments = arguments[1:]
            arguments = arguments[1:]
        session = literal(arguments[0]) if subcommand == "resume" and arguments else None
        repo = repo_name(command.cwd) or None
        runs.append(Run(subcommand, agent, session, command.call_id, command.timestamp, repo))
    return runs


def error_reason(message: str) -> str:
    if IMAGE_ERROR.search(message):
        return REASON_IMAGE
    return REASON_DOCKER if DOCKER_ERROR.search(message) else REASON_OTHER


def analyze(events: Iterator[Event]) -> SessionFriction:
    result = SessionFriction()
    seen: set[tuple[str, str]] = set()
    other_script_calls: set[str] = set()

    def pending(output: Output, accepts: Callable[[Run], bool]) -> Run | None:
        # A background run reports through a later tool call, so any open run can match. The run
        # that this very call started comes first, then the oldest one.
        open_runs = [run for run in result.runs if run.outcome == UNKNOWN and accepts(run)]
        own = [run for run in open_runs if output.call_id is not None and run.call_id == output.call_id]
        return next(iter(own or open_runs), None)

    for event in events:
        if isinstance(event, UserInput):
            request = HOST_REQUEST.match(event.text)
            if request and NO_CONTAINER in request[1].split():
                result.no_container += 1
                result.no_container_after_failure += any(run.outcome in FAILURES for run in result.runs)
        elif isinstance(event, Command):
            if SCRIPT_NAME not in event.text:
                continue
            try:
                runs = find_runs(event)
            except ValueError:
                result.unparsed_commands += 1
                continue
            result.runs.extend(runs)
            if not runs and event.call_id is not None:
                other_script_calls.add(event.call_id)
        elif any(run.outcome == UNKNOWN for run in result.runs):
            text = LINE_NUMBER.sub("", event.text)
            for header in HEADER.finditer(text):
                # A failure can repeat word for word, so it is a re-read only from the same source.
                source = "" if header["status"] == OK else event.source
                fingerprint = (text[header.start() : header.end() + FINGERPRINT_LENGTH].rstrip(), source)
                run = pending(
                    event,
                    lambda run, header=header: run.worker_agent in (None, header["agent"])
                    and run.worker_session in (None, header["session"]),
                )
                if run is None or (fingerprint in seen and (event.call_id is None or run.call_id != event.call_id)):
                    continue
                seen.add(fingerprint)
                run.outcome = header["status"]
            # `build`, `stop` and searches can print the same messages; they say nothing about a run.
            if event.call_id in other_script_calls:
                continue
            for message in SCRIPT_MESSAGE.findall(text):
                if BUILD_NOTICE.match(message):
                    continue
                run = pending(event, lambda run: True)
                if run is not None and ("error", message + event.source) not in seen:
                    seen.add(("error", message + event.source))
                    run.outcome, run.reason = ENVIRONMENT_ERROR, error_reason(message)
    return result


def agy_transcripts(root: Path) -> list[Path]:
    paths = []
    for logs in sorted(root.glob("*/.system_generated/logs")):
        # transcript.jsonl shortens long outputs, so the full version is preferred.
        candidates = [logs / name for name in ("transcript_full.jsonl", "transcript.jsonl")]
        paths.extend([path for path in candidates if path.is_file()][:1])
    return paths


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--claude-dir", type=Path, default=Path.home() / ".claude" / "projects")
    parser.add_argument("--codex-dir", type=Path, default=Path.home() / ".codex" / "sessions")
    parser.add_argument("--agy-dir", type=Path, default=Path.home() / ".gemini" / "antigravity-cli" / "brain")
    return parser


def run(args: argparse.Namespace) -> dict[str, object]:
    logs = {
        AGENT_CLAUDE: (claude_events, [(path.stem, path) for path in sorted(args.claude_dir.glob("*/*.jsonl"))]),
        AGENT_CODEX: (codex_events, [(path.stem, path) for path in sorted(args.codex_dir.glob("**/rollout-*.jsonl"))]),
        AGENT_AGY: (agy_events, [(path.parents[2].name, path) for path in agy_transcripts(args.agy_dir)]),
    }
    agents: dict[str, object] = {}
    friction: list[dict[str, object]] = []
    for agent, (read_events, files) in logs.items():
        outcomes: Counter[str] = Counter()
        reasons: Counter[str | None] = Counter()
        totals: Counter[str] = Counter()
        for session_id, path in files:
            log = Session(agent, session_id)
            result = analyze(read_events(iter_json_lines(path, log)))
            outcomes.update(run.outcome for run in result.runs)
            reasons.update(run.reason for run in result.runs)
            totals.update(
                no_container=result.no_container,
                after_failure=result.no_container_after_failure,
                unparsed=result.unparsed_commands,
                bad_lines=log.bad_lines,
                unreadable=int(log.unreadable),
            )
            friction.extend(
                {
                    "agent": agent,
                    "session": session_id,
                    "timestamp": run.timestamp,
                    "repo": run.repo,
                    "subcommand": run.subcommand,
                    "worker_agent": run.worker_agent if run.worker_agent in (AGENT_CLAUDE, AGENT_CODEX, AGENT_AGY) else None,
                    "outcome": run.outcome,
                    "reason": run.reason,
                }
                for run in result.runs
                if run.outcome in FAILURES
            )
        agents[agent] = {
            "sessions": len(files),
            "worker_runs": outcomes.total(),
            "worker_failures": sum(outcomes[name] for name in FAILURES),
            "worker_status": {name: outcomes[name] for name in OUTCOMES},
            "environment_errors": {name: reasons[name] for name in REASONS},
            "no_container_runs": {"total": totals["no_container"], "after_worker_failure": totals["after_failure"]},
            "unparsed_commands": totals["unparsed"],
            "bad_lines": totals["bad_lines"],
            "unreadable_files": totals["unreadable"],
        }
    return {"agents": agents, "failures": friction}


def main() -> int:
    emit_json(run(build_parser().parse_args()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
