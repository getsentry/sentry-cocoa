#!/usr/bin/env python3
"""Exercise the coverage wrapper with fake Xcode commands and exported metadata."""

import copy
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest


class XcodebuildWrapperTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix="coverage wrapper ")
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name).resolve()
        self.products = self.root / "Build/Products"
        self.products.mkdir(parents=True)
        self.metadata = {
            "TestConfigurations": [{"TestTargets": [{
                "TestBundlePath": "__TESTROOT__/Debug/SentryTests.xctest",
                "ClangProfileDataDirectoryPath": "__DERIVEDDATA__/Build/ProfileData",
                "EnvironmentVariables": {"UNCHANGED": "yes"},
                "OnlyTestIdentifiers": ["SelectedTest"],
                "SkipTestIdentifiers": ["SomeTest/testSkipped"],
            }]}],
            "CodeCoverageBuildableInfos": [{
                "ProductPaths": ["__TESTROOT__/Debug/SentryTests.xctest/SentryTests"],
                "SourceFiles": ["Tests/test.m"], "SourceFilesCommonPathPrefix": "/package/",
            }, {"ProductPaths": ["__TESTROOT__/Debug/Recording.o"], "SourceFiles": ["external.c"]}],
        }
        for plan in ["Base", "Flaky", "TestServer"]:
            self.metadata_path(plan).write_bytes(plistlib.dumps(self.metadata))
        for name, body in {
            "xcodebuild": f"#!{sys.executable}\nimport json, sys\n"
                          "with open('calls.jsonl', 'a') as log:\n"
                          "    log.write(json.dumps(sys.argv) + '\\n')\n",
            "xcbeautify": "#!/bin/sh\n/bin/cat\n",
        }.items():
            executable = self.root / name
            executable.write_text(body)
            executable.chmod(0o755)

    def metadata_path(self, plan):
        return self.products / f"SentrySPM_SentrySPM_{plan}_v10_macosx27.2-arm64.xctestrun"

    def run_wrapper(self, command="test-without-building", plan="", scheme="SentrySPM", platform="macOS"):
        calls = self.root / "calls.jsonl"
        calls.write_text("")
        subprocess.run([
            "bash", str(Path(__file__).with_name("sentry-xcodebuild.sh").resolve()),
            "--platform", platform, "--command", command, "--scheme", scheme,
            *(["--destination", f"platform={platform} Simulator"] if platform != "macOS" else []),
            "--workspace", str(self.root / "package"), "--configuration", "Debug",
            "--derived-data", str(self.root), "--test-plan", plan,
            "--only-testing", "SentryTests/SentryIdTests", "--result-bundle", str(self.root / "result.xcresult"),
            "--", "-parallel-testing-enabled", "NO", "CODE_SIGNING_ALLOWED=NO",
        ], cwd=self.root, env={**os.environ, "PATH": f"{self.root}:{os.environ['PATH']}",
                              "FOR_AGENTS": "true", "SDK_V10": "1"}, check=True, capture_output=True, text=True)
        return [json.loads(line) for line in calls.read_text().splitlines()]

    def test_metadata_preservation_and_repeatability(self):
        original = self.metadata_path("Base").read_bytes()
        expected = copy.deepcopy(self.metadata)
        expected["CodeCoverageBuildableInfos"][0].pop("SourceFiles")
        for _ in range(2):
            run, = self.run_wrapper()
            output = Path(run[run.index("-xctestrun") + 1])
            self.assertEqual(output, self.metadata_path("Base").with_suffix(".coverage.xctestrun"))
            self.assertEqual(plistlib.loads(output.read_bytes()), expected)
            self.assertEqual(self.metadata_path("Base").read_bytes(), original)

    def test_plan_selection_and_launch_arguments(self):
        build, run = self.run_wrapper(command="test")
        self.assertIn("build-for-testing", build)
        self.assertNotIn("-testPlan", build)
        for plan in ["Base", "Flaky", "TestServer"]:
            with self.subTest(plan=plan):
                if plan != "Base":
                    run, = self.run_wrapper(plan=f"SentrySPM_{plan}_v10")
                for option, value in {
                    "-xctestrun": str(self.metadata_path(plan).with_suffix(".coverage.xctestrun")),
                    "-derivedDataPath": str(self.root), "-resultBundlePath": str(self.root / "result.xcresult"),
                    "-destination": f"platform=macOS,arch={os.uname().machine}", "-parallel-testing-enabled": "NO",
                }.items():
                    self.assertIn(option, run)
                    self.assertEqual(run[run.index(option) + 1], value)
                self.assertTrue({"test-without-building", "-only-testing:SentryTests/SentryIdTests",
                                 "CODE_SIGNING_ALLOWED=NO"}.issubset(run))
                self.assertTrue({"-workspace", "-scheme", "-configuration", "-testPlan", "-xcconfig"}.isdisjoint(run))

    def test_simulator_architecture_override_stays_out_of_package_tests(self):
        for command, scheme, override in [("build-for-testing", "SentrySPM", False),
                                          ("build-for-testing", "Sentry", True), ("build", "SentrySPM", True)]:
            with self.subTest(command=command, scheme=scheme):
                build, = self.run_wrapper(command=command, scheme=scheme, platform="iOS")
                self.assertEqual("ARCHS=$(ARCHS_STANDARD)" in build, override)


if __name__ == "__main__":
    unittest.main()
