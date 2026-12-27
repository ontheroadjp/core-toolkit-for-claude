"""Tests for scripts/analyze_playbook_principles.py, run as a command against a fake gh."""

from __future__ import annotations

import json
import os
import subprocess
import sys
from pathlib import Path

import pytest

import analyze_playbook_principles as app

REPO_ROOT = Path(__file__).resolve().parents[2]
SCRIPT = REPO_ROOT / "scripts" / "analyze_playbook_principles.py"
FAKE_GH = """#!{python}
import json, pathlib, sys
data = json.loads(pathlib.Path({data!r}).read_text())
if data.get("fail"):
    sys.exit("gh: not logged in")
if sys.argv[1:3] == ["pr", "list"]:
    print(json.dumps(data["prs"][: int(sys.argv[sys.argv.index("--limit") + 1])]))
else:
    print(json.dumps({{"commits": [{{"committedDate": d}} for d in data["commits"][sys.argv[3]]]}}))
"""
OPENED = "2026-12-10T10:00:00Z"
BEFORE = "2026-12-10T09:00:00Z"
AFTER = "2026-12-10T11:00:00Z"


def body(playbook: str = "feature", *lines: str) -> str:
    items = "\n".join(lines or ["- none"])
    return (
        "Closes #1\n\n## Playbook and principles\n<!-- a comment -->\n"
        f"Playbook: `{playbook}`\nPrinciples that changed a decision:\n{items}\n\n## Summary\n- `x`: y\n"
    )


def pull(number: int, text: str, *, title: str = "feat: x", merged: str = "2026-12-11T00:00:00Z") -> dict[str, object]:
    return {"number": number, "title": title, "body": text, "createdAt": OPENED, "mergedAt": merged}


def entry(heading: str, kind_key: str, kind: str, issue_pr: str) -> str:
    return f"### {heading}\nissue_pr: {issue_pr}\n{kind_key}: {kind}\nstatus: open\n\n"


class Runner:
    def __init__(self, root: Path) -> None:
        self.root = root
        self.data = root / "gh.json"
        gh = root / "bin" / "gh"
        gh.parent.mkdir()
        gh.write_text(FAKE_GH.format(python=sys.executable, data=str(self.data)), encoding="utf-8")
        gh.chmod(0o755)
        self.logs(mistakes="", stops="")

    def logs(self, *, mistakes: str = "", stops: str = "") -> None:
        sample = "# Log\n\n```text\n### YYYY-MM-DD-NN sample\n```\n\n## エントリ\n\n"
        (self.root / "log_ai_mistakes.md").write_text(sample + mistakes, encoding="utf-8")
        (self.root / "log_workflow_stops.md").write_text(sample + stops, encoding="utf-8")

    def __call__(
        self, prs: list[dict[str, object]], *args: str, commits: dict[str, list[str]] | None = None, fail: bool = False
    ) -> subprocess.CompletedProcess[str]:
        dates = {str(pr["number"]): [BEFORE] for pr in prs} | (commits or {})
        self.data.write_text(json.dumps({"prs": prs, "commits": dates, "fail": fail}), encoding="utf-8")
        env = os.environ | {"PATH": f"{self.root / 'bin'}{os.pathsep}{os.environ['PATH']}"}
        command = [sys.executable, str(SCRIPT), "--logs-dir", str(self.root), *args]
        return subprocess.run(command, capture_output=True, text=True, env=env, check=False)

    def report(self, prs: list[dict[str, object]], *args: str, commits: dict[str, list[str]] | None = None) -> dict:
        result = self(prs, *args, commits=commits)
        assert result.returncode == 0, result.stderr
        return json.loads(result.stdout)


@pytest.fixture
def runner(tmp_path: Path) -> Runner:
    return Runner(tmp_path)


def named(rows: list[dict], name: str) -> dict:
    return next(row for row in rows if row["name"] == name)


def test_counts_changed_decisions_and_lists_unused_principles(runner: Runner) -> None:
    report = runner.report(
        [
            pull(1, body("feature", "- `prove-it-works`: ran the CLI", "- `laziness-protocol`: no cache")),
            pull(2, body("bugfix", "- `prove-it-works`: reproduced first").replace("\n", "\r\n")),
            pull(3, body("bugfix")),
        ]
    )
    assert report["prs"]["recorded"] == 3
    assert report["principles"][0] == {
        "name": "prove-it-works",
        "changed_decisions": 2,
        "changes": [{"pr": 1, "decision": "ran the CLI"}, {"pr": 2, "decision": "reproduced first"}],
    }
    assert named(report["principles"], "model-the-domain")["changed_decisions"] == 0
    assert "INDEX" not in {row["name"] for row in report["principles"]}


def test_rework_counts_commits_made_after_the_pr_was_opened(runner: Runner) -> None:
    prs = [pull(1, body("bugfix")), pull(2, body("bugfix"))]
    report = runner.report(prs, commits={"2": [BEFORE, AFTER]})
    bugfix = named(report["playbooks"], "bugfix")
    assert (bugfix["prs"], bugfix["rework_prs"], bugfix["rework_rate"]) == (2, [2], 0.5)
    assert named(report["playbooks"], "refactoring")["rework_rate"] is None


def test_missing_invalid_and_unknown_records_are_reported_separately(runner: Runner) -> None:
    report = runner.report(
        [
            pull(1, "Closes #1\n"),
            pull(2, body("feature", "- prove-it-works")),
            pull(3, body("retired-playbook", "- `retired-principle`: chose A")),
            pull(4, body("none")),
        ]
    )
    assert report["prs"]["without_record"] == 1
    assert [row["pr"] for row in report["prs"]["invalid_records"]] == [2]
    assert report["prs"]["unknown_names"] == [
        {"pr": 3, "name": "retired-playbook"},
        {"pr": 3, "name": "retired-principle"},
    ]
    assert report["prs"]["recorded"] == 2


@pytest.mark.parametrize(
    "text",
    [
        body() + body(),
        "## Playbook and principles\n",
        "## Playbook and principles\nPlaybook: `feature`\n- none\n",
        "## Playbook and principles\nPlaybook: `feature`\nPrinciples that changed a decision:\n",
        body("feature", "- none", "- `prove-it-works`: x"),
        body("feature", "- `prove-it-works`: x", "- `prove-it-works`: y"),
        body("feature", "- `prove-it-works`: "),
    ],
)
def test_malformed_sections_are_invalid(text: str) -> None:
    assert isinstance(app.parse_record(text), app.InvalidRecord)


def test_pr_template_is_parseable_only_after_it_is_filled_in() -> None:
    template = (REPO_ROOT / "components" / "templates" / "pr.md").read_text(encoding="utf-8")
    assert isinstance(app.parse_record(template), app.InvalidRecord)
    filled = (
        template.replace("[playbook name]", "feature")
        .replace("[principle name]", "prove-it-works")
        .replace("[the decision it changed, in one line]", "ran the CLI")
    )
    assert app.parse_record(filled) == app.Record("feature", {"prove-it-works": "ran the CLI"})


def test_log_entries_are_linked_to_one_pr_or_reported(runner: Runner) -> None:
    runner.logs(
        mistakes=entry("2026-12-10-01 by PR", "category", "tool_misuse", "#90 / PR #1")
        + entry("2026-12-10-02 by issue", "category", "tool_misuse", "#50")
        + entry("2026-12-10-03 two PRs for the issue", "category", "other", "#60")
        + entry("2026-12-10-04 no link", "category", "other", "none")
        + entry("2026-12-10-05 PR without record", "category", "other", "PR #5")
        + "### broken heading\nstatus: open\n",
        stops=entry("2026-12-10-01 stop", "stop_type", "hook_block", "PR #1"),
    )
    report = runner.report(
        [
            pull(1, body("feature")),
            pull(2, body("bugfix"), title="fix(#50): a"),
            pull(3, body("general"), title="fix(#60): b"),
            pull(4, body("general"), title="fix(#60): c"),
            pull(5, ""),
        ]
    )
    counts = {row["name"]: (row["mistakes"], row["stops"]) for row in report["playbooks"]}
    assert (counts["feature"], counts["bugfix"], counts["general"]) == ((1, 1), (1, 0), (0, 0))
    mistakes = report["mistakes"]
    assert (mistakes["entries"], mistakes["unlinked"], mistakes["linked_to_pr_without_valid_record"]) == (5, 2, 1)
    assert mistakes["malformed"] == ["broken heading"]
    assert mistakes["by_kind"]["tool_misuse"]["count"] == 2
    assert report["stops"]["by_kind"]["hook_block"]["entries"] == [{"entry": "2026-12-10-01 stop", "status": "open"}]


def test_since_limits_prs_and_log_entries(runner: Runner) -> None:
    runner.logs(
        mistakes=entry("2026-12-01-01 old", "category", "other", "PR #1")
        + entry("2026-12-20-01 new", "category", "other", "PR #2")
    )
    prs = [pull(1, body(), merged="2026-12-19T23:59:59Z"), pull(2, body(), merged="2026-12-20T00:00:00Z")]
    report = runner.report(prs, "--since", "2026-12-20")
    assert (report["since"], report["prs"]["merged"], report["mistakes"]["entries"]) == ("2026-12-20", 1, 1)


def test_fails_without_partial_numbers(runner: Runner) -> None:
    prs = [pull(1, body()), pull(2, body())]
    for result in (runner(prs, fail=True), runner(prs, "--limit", "2")):
        assert (result.returncode, result.stdout) == (1, "")
        assert result.stderr.startswith("error: ")
    (runner.root / "log_ai_mistakes.md").unlink()
    assert runner(prs).returncode == 1


def test_reads_every_entry_of_the_real_logs(runner: Runner) -> None:
    for name, kind_key in (("log_ai_mistakes.md", "category"), ("log_workflow_stops.md", "stop_type")):
        path = REPO_ROOT / "logs" / name
        headings = path.read_text(encoding="utf-8").split("\n## エントリ\n")[1].count("\n### ")
        log = app.read_log(path, kind_key)
        assert (len(log.entries), log.malformed) == (headings, [])
