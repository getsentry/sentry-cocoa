#!/usr/bin/env python3
"""Exercise the coverage wrapper with fake Xcode commands and exported metadata."""

import copy
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parent
sys.dont_write_bytecode = True  # Keep the checkout clean when importing the script under test.
spec = importlib.util.spec_from_file_location("coverage_metadata", SCRIPTS / "prepare-package-coverage-xctestrun.py")
coverage_metadata = importlib.util.module_from_spec(spec)
spec.loader.exec_module(coverage_metadata)


def bundle(name, sources, prefix):
    return {
        "Name": name,
        "ProductPaths": [f"__TESTROOT__/Debug/{name}.xctest/Contents/MacOS/{name}"],
        "SourceFiles": list(sources),
        "SourceFilesCommonPathPrefix": prefix,
    }


class XcodebuildWrapperTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix="coverage wrapper ")
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name).resolve()
        self.package = self.root / "package"
        for header in ["Sources/Sentry/include/SentryInline.h", "Sources/Sentry/SentryInternal.hpp",
                       "Sources/SentryObjC/Public/SentryObjC.h", "Sources/include/Unowned.h"]:
            (self.package / header).parent.mkdir(parents=True, exist_ok=True)
            (self.package / header).write_text("")
        self.products = self.root / "Build/Products"
        self.products.mkdir(parents=True)
        prefix = f"{self.package}/"
        self.metadata = {
            "TestConfigurations": [{"TestTargets": [{
                "TestBundlePath": "__TESTROOT__/Debug/SentryTests.xctest",
                "ClangProfileDataDirectoryPath": "__DERIVEDDATA__/Build/ProfileData",
                "EnvironmentVariables": {"UNCHANGED": "yes"},
                "OnlyTestIdentifiers": ["SelectedTest"],
                "SkipTestIdentifiers": ["SomeTest/testSkipped"],
            }]}],
            "CodeCoverageBuildableInfos": [
                # A placeholder source must not make SentryTests own the SDK's headers.
                bundle("SentryTests", ["Tests/SentryTests/Test.swift", "Sources/Sentry/SentryDummy.m",
                                       "Sources/Swift/Hub.swift"], prefix),
                bundle("SentryTestsObjC", ["Sources/Sentry/SentryHub.m", "Sources/Sentry/SentryClient.m"], prefix),
                bundle("SentryTestsObjCpp", ["Sources/Sentry/SentryHub.m", "Sources/Sentry/SentryClient.m"], prefix),
                bundle("SentryObjCTests", ["Sources/SentryObjC/SentryObjC.m"], f"{self.package}/Sources/SentryObjC/"),
                {"Name": "Recording", "ProductPaths": ["__TESTROOT__/Debug/Recording.o"], "SourceFiles": ["external.c"],
                 "SourceFilesCommonPathPrefix": "/checkouts/KSCrash/"},
            ],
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

    def expected_metadata(self):
        expected = copy.deepcopy(self.metadata)
        tests, objc, objcpp, objc_wrapper, _ = expected["CodeCoverageBuildableInfos"]
        for info in [objc, objcpp]:
            info["SourceFiles"] += ["Sources/Sentry/SentryInternal.hpp", "Sources/Sentry/include/SentryInline.h"]
        objc_wrapper["SourceFiles"].append("Public/SentryObjC.h")
        return expected

    def run_wrapper(self, command="test-without-building", plan="", scheme="SentrySPM", platform="macOS"):
        calls = self.root / "calls.jsonl"
        calls.write_text("")
        subprocess.run([
            "bash", str(SCRIPTS / "sentry-xcodebuild.sh"),
            "--platform", platform, "--command", command, "--scheme", scheme,
            *(["--destination", f"platform={platform} Simulator"] if platform != "macOS" else []),
            "--workspace", str(self.package), "--configuration", "Debug",
            "--derived-data", str(self.root), "--test-plan", plan,
            "--only-testing", "SentryTests/SentryIdTests", "--result-bundle", str(self.root / "result.xcresult"),
            "--", "-parallel-testing-enabled", "NO", "CODE_SIGNING_ALLOWED=NO",
        ], cwd=self.root, env={**os.environ, "PATH": f"{self.root}:{os.environ['PATH']}",
                              "FOR_AGENTS": "true", "SDK_V10": "1"}, check=True, capture_output=True, text=True)
        return [json.loads(line) for line in calls.read_text().splitlines()]

    def test_headers_follow_module_sources_and_metadata_is_preserved(self):
        original = self.metadata_path("Base").read_bytes()
        for _ in range(2):
            run, = self.run_wrapper()
            output = Path(run[run.index("-xctestrun") + 1])
            self.assertEqual(output, self.metadata_path("Base").with_suffix(".coverage.xctestrun"))
            self.assertEqual(plistlib.loads(output.read_bytes()), self.expected_metadata())
            self.assertEqual(self.metadata_path("Base").read_bytes(), original)

    def test_symlinked_package_headers_match_real_paths(self):
        link = self.root / "link"
        link.symlink_to(self.package)
        metadata = copy.deepcopy(self.metadata)
        for info in metadata["CodeCoverageBuildableInfos"][:4]:
            info["SourceFilesCommonPathPrefix"] = info["SourceFilesCommonPathPrefix"].replace(
                str(self.package), str(link))
        result = coverage_metadata.add_module_headers(metadata, link)
        objc = result["CodeCoverageBuildableInfos"][1]
        self.assertIn("Sources/Sentry/include/SentryInline.h", objc["SourceFiles"])

    def test_missing_coverage_metadata_fails(self):
        with self.assertRaises(SystemExit):
            coverage_metadata.add_module_headers({"CodeCoverageBuildableInfos": []}, self.package)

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
