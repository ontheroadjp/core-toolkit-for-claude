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
import json, pathlib, re, sys
data = json.loads(pathlib.Path({data!r}).read_text())
if sys.argv[1:3] == ["api", "graphql"]:
    fields = dict(a.split("=", 1) for a in sys.argv[3:] if "=" in a)
    data = data["repos"][fields["owner"] + "/" + fields["name"]]
    if data.get("fail") or data.get("graphql_fail"):
        sys.exit("gh: HTTP 502")
    if "graphql" in data:
        print(data["graphql"])
        sys.exit(0)
    logs = data.get("logs", {{}})
    print(json.dumps({{"data": {{"repository": {{
        alias: {{"text": logs[path], "isTruncated": False}} if path in logs else None
        for alias, path in re.findall(r'(\\w+): object\\(expression: "HEAD:([^"]+)"\\)', fields["query"])
    }}}}}}))
    sys.exit(0)
if sys.argv[1] == "api":
    path = next(a for a in sys.argv if a.startswith("repos/")).split("?")[0]
    repo, number = path[len("repos/"):-len("/files")].split("/pulls/")
    if repo != "{{owner}}/{{repo}}":
        data = data["repos"][repo]
    if data.get("files_fail"):
        sys.exit("gh: HTTP 502")
    for row in data["prs"]:
        if str(row["number"]) == number:
            for name in row.get("files", []):
                print(json.dumps(name))
    sys.exit(0)
if "--repo" in sys.argv:
    data = data["repos"][sys.argv[sys.argv.index("--repo") + 1]]
if sys.argv[2] in data:
    print(data[sys.argv[2]])
    sys.exit(0)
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


def section(playbooks: str, *lines: str) -> str:
    items = "\n".join(lines or ["- none"])
    return (
        "Closes #1\n\n## Playbook and principles\n<!-- a comment -->\n"
        f"{playbooks}\nPrinciples that changed a decision:\n{items}\n\n## Summary\n- `x`: y\n"
    )


def body(playbook: str = "feature", *lines: str) -> str:
    return section(f"Playbooks:\n- `{playbook}`: it applies", *lines)


def legacy_body(playbook: str, *lines: str) -> str:
    """The format of the PRs merged before several playbooks could be combined (issue #747)."""
    return section(f"Playbook: `{playbook}`", *lines)


def pull(number: int, text: str, *, title: str = "feat: x", merged: str = "2026-12-11T00:00:00Z") -> dict[str, object]:
    return {"number": number, "title": title, "body": text, "createdAt": OPENED, "mergedAt": merged}


def entry(heading: str, kind_key: str, kind: str, issue_pr: str) -> str:
    return f"### {heading}\nissue_pr: {issue_pr}\n{kind_key}: {kind}\nstatus: open\n\n"


LOG_HEADER = "# Log\n\n```text\n### YYYY-MM-DD-NN sample\n```\n\n## エントリ\n\n"


def remote(
    *prs: dict[str, object], mistakes: str | None = None, stops: str | None = None, **extra: object
) -> dict[str, object]:
    """One repository on the fake GitHub. A log that is None does not exist there."""
    files = {"logs/log_ai_mistakes.md": mistakes, "logs/log_workflow_stops.md": stops}
    return {
        "prs": prs,
        "commits": {str(pr["number"]): [BEFORE] for pr in prs},
        "logs": {path: LOG_HEADER + text for path, text in files.items() if text is not None},
        **extra,
    }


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
        (self.root / "log_ai_mistakes.md").write_text(LOG_HEADER + mistakes, encoding="utf-8")
        (self.root / "log_workflow_stops.md").write_text(LOG_HEADER + stops, encoding="utf-8")

    def __call__(
        self, prs: list[dict[str, object]], *args: str, commits: dict[str, list[str]] | None = None,
        fail: bool = False, repos: dict[str, object] | None = None
    ) -> subprocess.CompletedProcess[str]:
        dates = {str(pr["number"]): [BEFORE] for pr in prs} | (commits or {})
        payload = {"prs": prs, "commits": dates, "fail": fail, "repos": repos}
        self.data.write_text(json.dumps(payload), encoding="utf-8")
        env = os.environ | {"PATH": f"{self.root / 'bin'}{os.pathsep}{os.environ['PATH']}"}
        local = [] if "--repo" in args else ["--logs-dir", str(self.root)]
        command = [sys.executable, str(SCRIPT), *local, *args]
        return subprocess.run(command, capture_output=True, text=True, env=env, check=False)

    def report_repos(self, repos: dict[str, dict[str, object]], *args: str) -> dict:
        result = self([], *(word for repo in repos for word in ("--repo", repo)), *args, repos=repos)
        assert result.returncode == 0, result.stderr
        return json.loads(result.stdout)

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
            pull(4, section("Playbooks:\n- none")),
            pull(5, legacy_body("none")),
        ]
    )
    assert report["prs"]["without_record"] == 1
    assert [row["pr"] for row in report["prs"]["invalid_records"]] == [2]
    assert report["prs"]["unknown_names"] == [
        {"pr": 3, "name": "retired-playbook"},
        {"pr": 3, "name": "retired-principle"},
    ]
    assert report["prs"]["recorded"] == 3
    # "No playbook" is one row, whichever format recorded it.
    assert named(report["playbooks"], "none")["prs"] == 2


def test_a_pr_counts_for_each_of_its_playbooks(runner: Runner) -> None:
    runner.logs(
        mistakes=entry("2026-12-10-01 item", "category", "other", "PR #1"),
        stops=entry("2026-12-10-01 stop", "stop_type", "hook_block", "PR #1"),
    )
    both = section("Playbooks:\n- `bugfix`: the count was wrong\n- `refactoring`: split the parser first")
    report = runner.report([pull(1, both), pull(2, body("bugfix"))], commits={"1": [AFTER]})
    assert (report["prs"]["merged"], report["prs"]["recorded"], report["mistakes"]["entries"]) == (2, 2, 1)
    bugfix, refactoring = named(report["playbooks"], "bugfix"), named(report["playbooks"], "refactoring")
    assert (bugfix["prs"], bugfix["rework_prs"], bugfix["mistakes"], bugfix["stops"]) == (2, [1], 1, 1)
    assert (refactoring["prs"], refactoring["rework_prs"], refactoring["mistakes"], refactoring["stops"]) == (1, [1], 1, 1)
    assert bugfix["uses"] == [{"pr": 1, "reason": "the count was wrong"}, {"pr": 2, "reason": "it applies"}]
    assert refactoring["uses"] == [{"pr": 1, "reason": "split the parser first"}]


def test_legacy_single_playbook_records_are_still_counted(runner: Runner) -> None:
    """Merged PR bodies are not rewritten, so removed playbooks such as `trivial` stay readable."""
    report = runner.report(
        [
            pull(1, legacy_body("feature", "- `prove-it-works`: ran the CLI")),
            pull(2, legacy_body("trivial")),
            pull(3, body("feature")),
        ]
    )
    assert (report["prs"]["recorded"], report["prs"]["invalid_records"]) == (3, [])
    feature = named(report["playbooks"], "feature")
    assert feature["uses"] == [{"pr": 1, "reason": None}, {"pr": 3, "reason": "it applies"}]
    assert named(report["principles"], "prove-it-works")["changed_decisions"] == 1
    assert named(report["playbooks"], "trivial")["prs"] == 1
    assert report["prs"]["unknown_names"] == [{"pr": 2, "name": "trivial"}]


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
        section("Playbooks:"),
        section("Playbooks:\n- `feature`"),
        section("Playbooks:\n- `feature`: "),
        section("Playbooks:\n- `feature`: a\n- `feature`: b"),
        section("Playbooks:\n- none\n- `feature`: a"),
        section("Playbooks:\n- `none`: a"),
        section("Playbooks:\n- `feature`: a\nPlaybook: `bugfix`"),
        section("Playbook: `bugfix`\nPlaybooks:\n- `feature`: a"),
        "## Playbook and principles\nPlaybooks:\n- `feature`: a\n",
    ],
)
def test_malformed_sections_are_invalid(text: str) -> None:
    assert isinstance(app.parse_record(text), app.InvalidRecord)


def test_pr_template_is_parseable_only_after_it_is_filled_in() -> None:
    template = (REPO_ROOT / "components" / "templates" / "pr.md").read_text(encoding="utf-8")
    assert isinstance(app.parse_record(template), app.InvalidRecord)
    filled = (
        template.replace("[playbook name]", "feature")
        .replace("[why it applied, in one line]", "adds an option")
        .replace("[principle name]", "prove-it-works")
        .replace("[the decision it changed, in one line]", "ran the CLI")
    )
    assert app.parse_record(filled) == app.Record({"feature": "adds an option"}, {"prove-it-works": "ran the CLI"})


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


def test_pr_number_links_a_pending_entry_when_the_issue_has_several_prs(runner: Runner) -> None:
    """pending-log.sh writes 9-digit numbers and completes issue_pr with the PR number."""
    runner.logs(
        mistakes=entry("2026-12-10-123456789 completed", "category", "tool_misuse", "#60 / PR #3")
        + entry("2026-12-10-123456790 not completed", "category", "other", "#60"),
        stops=entry("2026-12-10-123456789 completed", "stop_type", "hook_block", "#60 / PR #4"),
    )
    report = runner.report(
        [pull(3, body("feature"), title="fix(#60): b"), pull(4, body("bugfix"), title="fix(#60): c")]
    )
    counts = {row["name"]: (row["mistakes"], row["stops"]) for row in report["playbooks"]}
    assert (counts["feature"], counts["bugfix"]) == ((1, 0), (0, 1))
    assert (report["mistakes"]["entries"], report["mistakes"]["unlinked"]) == (2, 1)
    assert (report["mistakes"]["malformed"], report["stops"]["malformed"]) == ([], [])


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


def test_repository_totals_and_colliding_numbers(runner: Runner) -> None:
    repos = {
        "Org/a": {"prs": [pull(1, body()), pull(2, body(), merged=BEFORE)], "commits": {"1": [AFTER]}},
        "org/b": {"prs": [pull(1, body("feature", "- `prove-it-works`: tested"))], "commits": {"1": [BEFORE]}},
    }
    result = runner([], "--repo", "Org/a", "--repo", "org/A", "--repo", "org/b", "--since", "2026-12-11", repos=repos)
    assert result.returncode == 0, result.stderr
    report = json.loads(result.stdout)
    assert report["prs"]["merged"] == 2
    assert set(report["by_repo"]) == set(repos)
    for source, count, rate, decisions in [
        (report, 2, 0.5, 1), (report["by_repo"]["Org/a"], 1, 1, 0), (report["by_repo"]["org/b"], 1, 0, 1)
    ]:
        assert source["prs"]["recorded"] == count
        feature = named(source["playbooks"], "feature")
        assert (feature["prs"], feature["rework_rate"]) == (count, rate)
        assert named(source["principles"], "prove-it-works")["changed_decisions"] == decisions
    assert named(report["playbooks"], "feature")["rework_prs"] == ["Org/a#1"]
    assert report["principles"][0]["changes"] == [{"pr": "org/b#1", "decision": "tested"}]
    single = json.loads(runner([], "--repo", "org/b", repos=repos).stdout)
    assert single["principles"][0]["changes"][0]["pr"] == "org/b#1"
    assert "by_repo" not in runner.report([])


def playbook_counts(report: dict, name: str) -> tuple[int | None, int | None]:
    row = named(report["playbooks"], name)
    return row["mistakes"], row["stops"]


def test_each_repository_uses_only_its_own_logs(runner: Runner) -> None:
    # Same PR number and same heading in both, so any mix-up changes the counts.
    shared = entry("2026-12-10-01 same", "category", "tool_misuse", "PR #1")
    repos = {
        "org/a": remote(pull(1, body("feature")), mistakes=shared, stops=""),
        "org/b": remote(
            pull(1, body("bugfix")),
            pull(2, body("general"), title="fix(#50): x"),
            mistakes=shared + entry("2026-12-10-02 by issue", "category", "other", "#50"),
            stops=entry("2026-12-10-01 stop", "stop_type", "hook_block", "PR #1") + "### broken\n",
        ),
    }
    report = runner.report_repos(repos)
    a, b = report["by_repo"]["org/a"], report["by_repo"]["org/b"]
    names = ("feature", "bugfix", "general")
    assert [playbook_counts(a, name) for name in names] == [(1, 0), (0, 0), (0, 0)]
    assert [playbook_counts(b, name) for name in names] == [(0, 0), (1, 1), (1, 0)]
    assert [playbook_counts(report, name) for name in names] == [(1, 0), (1, 1), (1, 0)]
    assert (a["mistakes"]["entries"], b["mistakes"]["entries"], report["mistakes"]["entries"]) == (1, 2, 3)
    assert report["stops"]["malformed"] == ["org/b: broken"]
    assert report["missing_logs"] == {"mistakes": [], "stops": []}
    # The same category once in each repository is a repeated mistake only when they are combined.
    assert (a["mechanize_candidates"], b["mechanize_candidates"]) == ([], [])
    assert report["mechanize_candidates"] == [{
        "category": "tool_misuse", "count": 2,
        "entries": ["org/a: 2026-12-10-01 same", "org/b: 2026-12-10-01 same"],
    }]
    since = runner.report_repos(repos, "--since", "2026-12-11")
    assert (since["mistakes"]["entries"], since["by_repo"]["org/b"]["stops"]["entries"]) == (0, 0)


def test_external_repository_alone_excludes_the_local_logs(runner: Runner) -> None:
    log = entry("2026-12-10-01 theirs", "category", "other", "PR #1")
    report = runner.report_repos({"org/a": remote(pull(1, body()), mistakes=log, stops="")})
    # Without --logs-dir, a fallback to the toolkit's real logs/ would add entries here.
    assert report["mistakes"]["by_kind"] == {
        "other": {"count": 1, "entries": [{"entry": "org/a: 2026-12-10-01 theirs", "status": "open"}]}}
    assert report["stops"]["entries"] == 0
    assert playbook_counts(report, "feature") == (1, 0)


def test_missing_logs_are_not_reported_as_zero(runner: Runner) -> None:
    mistake = entry("2026-12-10-01 item", "category", "other", "PR #1")
    stop = entry("2026-12-10-01 stop", "stop_type", "hook_block", "PR #1")
    repos = {
        "org/both": remote(pull(1, body()), mistakes=mistake, stops=stop),
        "org/mistakes": remote(pull(1, body()), mistakes=mistake),
        "org/stops": remote(pull(1, body()), stops=stop),
        "org/none": remote(pull(1, body())),
    }
    report = runner.report_repos(repos)
    assert {repo: playbook_counts(row, "feature") for repo, row in report["by_repo"].items()} == {
        "org/both": (1, 1), "org/mistakes": (1, None), "org/stops": (None, 1), "org/none": (None, None)}
    assert playbook_counts(report, "feature") == (2, 2)
    assert report["missing_logs"] == {
        "mistakes": ["org/stops", "org/none"], "stops": ["org/mistakes", "org/none"]}
    partial = report["by_repo"]["org/stops"]
    assert (partial["mistakes"], partial["mechanize_candidates"], partial["stops"]["entries"]) == (None, None, 1)

    empty = runner.report_repos({"org/none": repos["org/none"]}, "--since", "2026-12-10")
    assert (empty["mistakes"], empty["stops"], empty["mechanize_candidates"]) == (None, None, None)
    assert playbook_counts(empty, "feature") == (None, None)
    assert empty["prs"]["merged"] == 1


def test_references_to_another_repository_are_not_linked(runner: Runner) -> None:
    runner.logs(
        mistakes=entry("2026-12-10-01 other", "category", "other", "org/x#50")
        + entry("2026-12-10-02 own", "category", "other", "org/x#7 / #50")
    )
    report = runner.report([pull(1, body(), title="fix(#50): a")])
    assert (playbook_counts(report, "feature")[0], report["mistakes"]["unlinked"]) == (1, 1)


def graphql(mistakes: object) -> str:
    return json.dumps({"data": {"repository": {"mistakes": mistakes, "stops": None}}})


@pytest.mark.parametrize("bad", [
    {"graphql_fail": True}, {"graphql": "{"}, {"graphql": "[]"}, {"graphql": '{"data":{"repository":null}}'},
    {"graphql": '{"data":{"repository":{"mistakes":null}}}'},
    {"graphql": graphql({})},  # a directory has no Blob fields
    {"graphql": graphql({"text": None, "isTruncated": False})},  # a binary file
    {"graphql": graphql({"text": LOG_HEADER, "isTruncated": True})},
    {"graphql": graphql({"text": "# no entries heading\n", "isTruncated": False})},
])
def test_unreadable_remote_logs_fail_without_partial_numbers(runner: Runner, bad: dict[str, object]) -> None:
    repos = {"org/a": remote(mistakes="", stops=""), "org/b": remote(**bad)}
    result = runner([], "--repo", "org/a", "--repo", "org/b", repos=repos)
    assert (result.returncode, result.stdout) == (1, "")
    assert result.stderr.startswith("error: org/b:")


def test_logs_dir_is_rejected_with_repo(runner: Runner) -> None:
    result = runner([], "--repo", "org/a", "--logs-dir", str(runner.root), repos={"org/a": remote()})
    assert (result.returncode, result.stdout) == (1, "")
    assert "--logs-dir" in result.stderr


@pytest.mark.parametrize("repo", ["missing", "org/", "org/a/b", "org/a b"])
def test_invalid_repo(runner: Runner, repo: str) -> None:
    result = runner([], "--repo", repo)
    assert (result.returncode, result.stdout) == (1, "")
    assert repo in result.stderr and "owner/name" in result.stderr


def test_missing_repo_value(runner: Runner) -> None:
    result = runner([], "--repo")
    assert (result.returncode, result.stdout) == (1, "")
    assert "--repo" in result.stderr


@pytest.mark.parametrize("bad", [
    {"fail": True}, {"list": "{"}, {"list": "{}"}, {"list": "[{}]"},
    {"prs": [pull(1, body()), pull(2, body())]},
    {"view": "{"}, {"view": "{}"}, {"view": '{"commits":{}}'}, {"view": '{"commits":[{}]}'},
    {"view": '{"commits":[{"committedDate":"2026-12-11"}]}'},
])
def test_second_repo_failure_is_atomic(runner: Runner, bad: dict[str, object]) -> None:
    repos = {"org/a": {"prs": [pull(1, "")]}, "org/b": {"prs": [pull(1, body())], **bad}}
    result = runner([], "--repo", "org/a", "--repo", "org/b", "--limit", "2", repos=repos)
    assert (result.returncode, result.stdout) == (1, "")
    assert result.stderr.startswith("error: org/b:")


def change(number: int, title: str, merged: str, *files: str) -> dict[str, object]:
    return pull(number, "", title=title, merged=merged) | {"files": files}


def test_followups_share_files_within_the_window(runner: Runner) -> None:
    prs = [
        change(1, "feat: too early", "2026-12-10T11:59:59Z", "a.py"),
        change(2, "feat: at the limit", "2026-12-10T12:00:00Z", "a.py", "docs/spec.md"),
        change(3, "feat: docs only", "2026-12-11T12:00:00Z", "b.py", "docs/spec.md", "README.md"),
        change(4, "feat: unrelated", "2026-12-12T12:00:00Z", "c.py"),
        change(5, "fix(#9): repair a", "2026-12-13T12:00:00Z", "a.py", "docs/spec.md", "README.md"),
        change(6, "fixture: not a fix", "2026-12-13T13:00:00Z", "a.py"),
        change(7, "test: no shared file", "2026-12-13T14:00:00Z", "d.py"),
    ]
    row = {
        "pr": 5,
        "title": "fix(#9): repair a",
        "kind": "fix",
        "origins": [{"pr": 2, "title": "feat: at the limit", "hours": 72.0, "shared_files": ["a.py"]}],
        "docs_only_origins": [3],
    }
    assert runner.report(prs)["followup_candidates"] == [row]
    # Only the follow-up has to be in the period, not the PR it follows.
    assert runner.report(prs, "--since", "2026-12-13")["followup_candidates"] == [row]
    assert runner.report(prs, "--since", "2026-12-14")["followup_candidates"] == []
    (narrow,) = runner.report(prs, "--window-hours", "71")["followup_candidates"]
    assert (narrow["origins"], narrow["docs_only_origins"]) == ([], [3])


def test_rule_refinements_are_followups(runner: Runner) -> None:
    rule = "components/principles/prove-it-works.md"
    prs = [
        change(1, "feat: add rule", "2026-12-11T00:00:00Z", rule, "a.py"),
        change(2, "feat: refine rule", "2026-12-11T01:00:00Z", rule, "docs/spec.md"),
        change(3, "feat: more than a rule", "2026-12-11T02:00:00Z", rule, "a.py"),
    ]
    rows = runner.report(prs)["followup_candidates"]
    assert [(row["pr"], row["kind"], [origin["pr"] for origin in row["origins"]]) for row in rows] == [(2, "rule", [1])]


def test_followups_never_cross_repositories(runner: Runner) -> None:
    feature = change(1, "feat: a", "2026-12-11T00:00:00Z", "a.py")
    fix = change(2, "fix: a", "2026-12-11T01:00:00Z", "a.py")
    same_number = change(1, "feat: other", "2026-12-11T00:00:00Z", "b.py")
    repos = {name: {"prs": prs, "commits": {}} for name, prs in {
        "org/a": [feature, fix], "org/b": [same_number, fix], "org/c": [feature]}.items()}
    options = [word for repo in repos for word in ("--repo", repo)]
    report = json.loads(runner([], *options, repos=repos).stdout)
    (row,) = report["followup_candidates"]
    assert (row["pr"], row["origins"][0]["pr"]) == ("org/a#2", "org/a#1")
    assert {repo: data["followup_candidates"] for repo, data in report["by_repo"].items()} == {
        "org/a": [row], "org/b": [], "org/c": []}
    repos["org/b"]["files_fail"] = True
    failed = runner([], *options, repos=repos)
    assert (failed.returncode, failed.stdout) == (1, "")
    assert failed.stderr.startswith("error: org/b:")


@pytest.mark.parametrize("hours", ["0", "-1", "1.5", "x", "9" * 30])
def test_invalid_window(runner: Runner, hours: str) -> None:
    result = runner([], f"--window-hours={hours}")
    assert (result.returncode, result.stdout) == (2, "")


def test_only_repeated_open_mistakes_in_period(runner: Runner) -> None:
    assert runner.report([])["mechanize_candidates"] == []
    rows = [entry(f"2026-12-11-0{i} item", "category", kind, "none") for i, kind in enumerate("bbcccaax")]
    rows += [entry("2026-12-10-01 old", "category", "x", "none")]
    rows += [entry("2026-12-11-09 closed", "category", "x", "none").replace("open", status)
             for status in ("addressed", "addressed(#5)", "wontfix")]
    runner.logs(mistakes="".join(rows), stops=entry("2026-12-11-01 stop", "stop_type", "x", "none") * 2)
    candidates = runner.report([], "--since", "2026-12-11")["mechanize_candidates"]
    assert candidates == [
        {"category": kind, "count": len(ids), "entries": [f"2026-12-11-0{i} item" for i in ids]}
        for kind, ids in [("c", [2, 3, 4]), ("a", [5, 6]), ("b", [0, 1])]
    ]
