"""No Flutter/DB/device invocation: exercise evaluator runner's safety gates."""
import contextlib
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import run_evaluator_checks as checks


class RunnerTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.root_patch = patch.object(checks, "ROOT", self.root)
        self.root_patch.start()
        self.addCleanup(self.root_patch.stop)
        for app, files in checks.SUITES.items():
            for file in ("pubspec.yaml", "pubspec.lock", *files):
                path = self.root / "apps" / app / file
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text("fixture", encoding="utf-8")

    def run_main(self, *args):
        with patch("sys.argv", ["run_evaluator_checks.py", *args]), \
             contextlib.redirect_stdout(io.StringIO()), \
             contextlib.redirect_stderr(io.StringIO()):
            return checks.main()

    def test_dry_run_does_not_start_flutter(self):
        with patch.object(checks.subprocess, "run") as run:
            self.assertEqual(self.run_main(), 0)
            run.assert_not_called()

    def test_missing_test_stops_before_flutter(self):
        (self.root / "apps" / "mobile" / checks.SUITES["mobile"][0]).unlink()
        with patch.object(checks.subprocess, "run") as run:
            self.assertEqual(self.run_main("--run"), 1)
            run.assert_not_called()

    def test_wrong_version_stops_before_suite(self):
        with patch.object(checks.shutil, "which", return_value="flutter"), \
             patch.object(checks.subprocess, "run", return_value=
                          subprocess.CompletedProcess([], 0,
                              stdout=json.dumps({"frameworkVersion": "wrong"}))) as run:
            self.assertEqual(self.run_main("--run"), 1)
            self.assertEqual(run.call_count, 1)

    def test_locked_serial_mock_commands_and_no_keys(self):
        with patch.dict(os.environ, {"SUPABASE_URL": "synthetic-should-not-pass",
                                     "GOOGLE_MAPS_API_KEY": "synthetic-should-not-pass"}), \
             patch.object(checks.shutil, "which", return_value="flutter"), \
             patch.object(checks.subprocess, "run", return_value=
                          subprocess.CompletedProcess([], 0,
                              stdout=json.dumps({"frameworkVersion": checks.FLUTTER_VERSION}))) as run:
            self.assertEqual(self.run_main("--run", "--app", "mobile"), 0)
            self.assertEqual(run.call_count, 4)
            calls = run.call_args_list
            self.assertEqual(calls[1].args[0][1:], ["pub", "get", "--offline", "--enforce-lockfile"])
            self.assertEqual(calls[2].args[0][1:], ["analyze", "--no-pub"])
            self.assertIn("--concurrency=1", calls[3].args[0])
            self.assertIn("--dart-define=GOOGLE_MAPS_API_KEY=ci", calls[3].args[0])
            for call in calls:
                self.assertNotIn("SUPABASE_URL", call.kwargs["env"])
                self.assertNotIn("GOOGLE_MAPS_API_KEY", call.kwargs["env"])

    def test_mutated_lockfile_stops_before_analysis(self):
        def mock_run(command, **kwargs):
            if command[1] == "pub":
                (kwargs["cwd"] / "pubspec.lock").write_text("changed", encoding="utf-8")
            return subprocess.CompletedProcess([], 0,
                stdout=json.dumps({"frameworkVersion": checks.FLUTTER_VERSION}))
        with patch.object(checks.shutil, "which", return_value="flutter"), \
             patch.object(checks.subprocess, "run", side_effect=mock_run) as run:
            self.assertEqual(self.run_main("--run", "--app", "mobile"), 1)
            self.assertEqual(run.call_count, 2)


if __name__ == "__main__":
    unittest.main()
