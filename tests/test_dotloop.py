"""Offline checks for the planner, its public view and the optional CLI bridge."""

import contextlib
from copy import deepcopy
import io
import json
import subprocess
import unittest
from pathlib import Path
from unittest.mock import patch

import dotloop


def example(filename):
    path = Path(__file__).resolve().parents[1] / "examples" / filename
    return json.loads(path.read_text(encoding="utf-8"))


def task(key, **fields):
    return {"id": key, "state": "pending", "resources": {"repo": "read"}, **fields}


def plan(*tasks, **fields):
    return {"host": "chat", "tasks": list(tasks), **fields}


def render(view):
    output = io.StringIO()
    with contextlib.redirect_stdout(output):
        dotloop.markdown(view)
    return output.getvalue()


class PlannerTests(unittest.TestCase):
    def test_plan_advances_only_after_verification(self):
        data = example("plan.json")
        for index, key in enumerate(("inspect", "skill", "verify")):
            original = deepcopy(data)
            with patch("dotloop.subprocess.run") as run:
                view = dotloop.snapshot(data)
            run.assert_not_called()
            self.assertEqual(data, original)
            self.assertEqual(view["mode"], "plan_only")
            self.assertIs(view["dispatched"], False)
            self.assertEqual(view["ready_batch"], [key])
            data["tasks"][index].update(state="verified", evidence="example check")
        final = dotloop.snapshot(data)
        self.assertEqual(final["ready_batch"], [])
        self.assertIn("3/3", render(final))

    def test_interrupted_example_keeps_original_writer(self):
        view = dotloop.snapshot(example("interrupted.json"))
        self.assertEqual(view["reserved"], ["build"])
        self.assertEqual(view["ready_batch"], ["docs"])
        self.assertEqual(view["waiting"], [
            {"id": "check", "reason": "dependencies", "owners": ["build"]},
            {"id": "retry", "reason": "resource_conflict", "owners": ["build"]},
        ])
        text = render(view)
        for phrase in ("1/5", "需核对", "等待依赖", "资源占用", "可继续"):
            self.assertIn(phrase, text)
        self.assertNotIn("example-run-01", text)

    def test_live_tasks_require_identity_and_reserve_resources(self):
        for state in ("dispatching", "submitted", "running", "uncertain", "blocked_uncertain_dispatch"):
            with self.subTest(state=state):
                active = task("active", state=state, resources={"repo": "write"})
                with self.assertRaises(ValueError):
                    dotloop.propose(plan(active))
                active["request_id"] = "original"
                result = dotloop.propose(plan(active, task("reader")))
                self.assertEqual(result["reserved"], ["active"])
                self.assertEqual(result["ready_batch"], [])
                self.assertEqual(result["waiting"][0]["reason"], "resource_conflict")
                with self.assertRaises(ValueError):
                    dotloop.propose(plan(active, task("other", state="running", request_id="other")))

    def test_shared_reads_exclude_writer_and_preserve_priority_ties(self):
        result = dotloop.propose(plan(
            task("writer", resources={"repo": "write"}),
            task("z", priority=5), task("a", priority=5), task("b", priority=6),
            max_parallel_tasks=4,
        ))
        self.assertEqual(result["ready_batch"], ["b", "z", "a"])
        self.assertEqual(result["waiting"], [
            {"id": "writer", "reason": "resource_conflict", "owners": ["b", "z", "a"]}
        ])

    def test_capacity_includes_unresolved_work_and_new_proposals(self):
        result = dotloop.propose(plan(
            task("old", state="uncertain", request_id="original", provider="worker"),
            task("new", provider="worker"), task("later", provider="worker"),
            task("unknown", provider="other"), task("offline", provider="disabled"),
            task("overflow"), max_parallel_tasks=2, provider_capacity={"worker": 2, "disabled": 0},
        ))
        self.assertEqual(result["provider_load"], {"worker": 2})
        self.assertEqual(result["ready_batch"], ["new"])
        self.assertEqual({t["id"]: t["reason"] for t in result["waiting"]}, {
            "later": "provider_capacity", "unknown": "provider_capacity_unknown",
            "offline": "provider_capacity", "overflow": "task_capacity",
        })

    def test_blocked_tasks_are_not_retried_or_counted_as_verified(self):
        for state in ("blocked", "failed", "paused", "dependency_blocked"):
            with self.subTest(state=state):
                result = dotloop.propose(plan(task("a", state=state), task("b", deps=["a"])))
                self.assertEqual(result["ready_batch"], [])
                self.assertEqual(result["waiting"][0]["owners"], ["a"])

    def test_invalid_plans_fail_before_external_comparison(self):
        cases = [
            plan(), plan(task("a"), host="local"), plan(task("a"), task("a")),
            plan(task("a", deps=["missing"])), plan(task("a", deps=["a"])),
            plan(task("a", deps=["b"]), task("b", deps=["a"])),
            plan(task("a"), task("b", deps=["a", "a"])),
            plan(task("a"), task("b", deps=["a"], state="verified", evidence="premature")),
            plan(task("a"), task("b", deps=["a"], state="running", request_id="premature")),
            plan(task("a", state="verified", evidence=" ")), plan(task("a", state="completed")),
            plan(task("a", resources={})), plan(task("a", resources={"repo": "execute"})),
            plan(task("a", title="b" + " " * 160)), plan(task("a", priority=True)), plan(task("a"), max_parallel_tasks=False),
            plan(task("a"), max_parallel_tasks=9), plan(task("a"), provider_capacity={"p": -1}),
            plan(task("../outside")), plan(task("a", title="first\nsecond")),
        ]
        with patch("dotloop.subprocess.run") as run:
            for data in cases:
                with self.subTest(data=data), self.assertRaises(ValueError):
                    dotloop.snapshot(data, canonical=True)
        run.assert_not_called()

    def test_snapshot_allowlist_and_markdown_escaping(self):
        marker = "SYNTHETIC_PRIVATE_DATA"
        title = "文档 | <img> [链接](example)"
        data = plan(task("a", title=title, state="verified", evidence=marker),
                    task("b", state="submitted", request_id=marker, command=marker,
                         resources={marker: "read"}), notes=marker)
        view = dotloop.snapshot(data)
        self.assertEqual(view["tasks"], [
            {"id": "a", "title": title, "state": "verified"},
            {"id": "b", "state": "submitted"},
        ])
        self.assertNotIn(marker, json.dumps(view))
        text = render(view)
        self.assertNotIn(marker, text)
        self.assertNotIn("<img>", text)
        self.assertNotIn("[链接](", text)
        self.assertEqual(next(line for line in text.splitlines() if "文档" in line).count("|"), 3)


class CanonicalTests(unittest.TestCase):
    def test_only_scheduling_fields_reach_cli(self):
        data = example("interrupted.json")
        data["tasks"][0]["command"] = "private command"
        data["notes"] = "private notes"
        expected = dotloop.propose(data)

        def inspect(args, **options):
            self.assertEqual(args[:-1], ["autoloop", "chatgpt", "plan-ready", "--plan-file"])
            self.assertFalse(options.get("shell", False))
            self.assertGreater(options["timeout"], 0)
            clean = json.loads(Path(args[-1]).read_text(encoding="utf-8"))
            self.assertEqual(set(clean), {"host", "max_parallel_tasks", "tasks"})
            fields = {"id", "state", "resources", "deps", "provider", "priority"}
            self.assertEqual(clean["tasks"], [
                {k: v for k, v in row.items() if k in fields} for row in data["tasks"]
            ])
            return subprocess.CompletedProcess(args, 0, json.dumps(expected).encode())

        with patch("dotloop.subprocess.run", side_effect=inspect) as run:
            view = dotloop.snapshot(data, canonical=True)
        run.assert_called_once()
        self.assertFalse(Path(run.call_args.args[0][-1]).exists())
        self.assertEqual(view["ready_batch"], ["docs"])

    def test_cli_failure_or_disagreement_never_falls_back(self):
        data = example("plan.json")
        expected = dotloop.propose(data)
        for code, response in (
            (2, expected), (0, None), (0, {}), (0, dict(expected, dispatched=True)),
            (0, dict(expected, max_parallel_tasks=True)), (0, dict(expected, dispatched=0)), (0, dict(expected, mode="execute")),
            (0, dict(expected, ready_batch=["verify"])),
        ):
            result = subprocess.CompletedProcess([], code, json.dumps(response).encode())
            with self.subTest(response=response), patch("dotloop.subprocess.run", return_value=result):
                with self.assertRaises(ValueError):
                    dotloop.snapshot(data, canonical=True)
        malformed = subprocess.CompletedProcess([], 0, b"truncated {")
        with patch("dotloop.subprocess.run", return_value=malformed), self.assertRaises(ValueError):
            dotloop.snapshot(data, canonical=True)
        for error in (FileNotFoundError(), subprocess.TimeoutExpired("autoloop", 15)):
            with self.subTest(error=error), patch("dotloop.subprocess.run", side_effect=error):
                with self.assertRaises(type(error)):
                    dotloop.snapshot(data, canonical=True)


if __name__ == "__main__":
    unittest.main()
