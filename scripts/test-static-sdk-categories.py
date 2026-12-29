#!/usr/bin/env python3
"""Check category retention in a dead-stripped consumer of a packaged Sentry.framework."""

import argparse
import platform
import subprocess
import sys
import tempfile
from pathlib import Path


TARGETS = {
    "macosx": "apple-macos12.0",
    "iphonesimulator": "apple-ios15.0-simulator",
    "watchsimulator": "apple-watchos9.0-simulator",
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("-b", "--build-dir", type=Path, default=Path("XCFrameworkBuildPath/build/Sentry"),
                        help="Static build directory containing framework/")
    parser.add_argument("-s", "--sdk", choices=TARGETS, required=True, help="SDK of the framework slice")
    parser.add_argument("-d", "--device", help="Booted simulator UDID (required for simulators)")
    args = parser.parse_args()
    if args.sdk.endswith("simulator") != bool(args.device):
        parser.error("--device is required for simulators only")

    source = Path(__file__)
    frameworks = args.build_dir / "framework/Sentry" / args.sdk
    tool = ["xcrun", "--sdk", args.sdk]
    target = ["-target", f"{platform.machine()}-{TARGETS[args.sdk]}", "-F", frameworks]
    link = [*tool, "swiftc", *target, "-Osize", "-Xlinker", "-dead_strip", "-framework", "Sentry"]
    runner = ["xcrun", "simctl", "spawn", args.device] if args.device else []

    with tempfile.TemporaryDirectory() as tmp:
        # Link each consumer separately so one cannot retain categories for another.
        consumers = {"SDK": [source.with_suffix(".swift")]}
        for model in ("exception", "message"):
            obj = Path(tmp) / f"{model}.o"
            subprocess.run([*tool, "clang", *target, "-Os", "-fobjc-arc", "-fmodules",
                            f"-DTEST_{model.upper()}", "-c", source.with_suffix(".m"), "-o", obj], check=True)
            consumers[model] = [obj, "-framework", "Foundation", "-lc++"]

        failures = []
        for name, inputs in consumers.items():
            executable = Path(tmp) / name
            subprocess.run([*link, *inputs, "-o", executable], check=True)
            if subprocess.run([*runner, executable]).returncode:
                failures.append(name)
        if failures:
            sys.exit(f"Static category checks failed: {', '.join(failures)}")


if __name__ == "__main__":
    main()
