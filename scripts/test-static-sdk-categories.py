#!/usr/bin/env python3
"""Check category retention in a dead-stripped consumer of a packaged Sentry.framework."""

import argparse
import json
import platform
import re
import subprocess
import sys
import tempfile
from pathlib import Path


TARGETS = {
    "macosx": "apple-macos12.0",
    "iphonesimulator": "apple-ios15.0-simulator",
    "watchsimulator": "apple-watchos9.0-simulator",
}


def category_inventory(archive, arch):
    # Take expectations from the library before packaging, not the framework
    # or the linked consumer. Neither packaging nor linking may lose a category.
    def otool(flags):
        # otool can print non-text bytes next to relocations.
        return subprocess.check_output(["xcrun", "otool", "-arch", arch, flags, archive],
                                       text=True, errors="replace")

    checks = []
    categories = 0
    expected_checks = 0
    in_catlist = False
    field = None
    for line in otool("-ov").splitlines():
        if line.startswith("Contents of "):
            in_catlist = "__objc_catlist)" in line
        if not in_catlist:
            continue
        if re.match(r"^[0-9a-f]{16} ", line):
            match = re.search(r"__(?:OBJC_\$_)?CATEGORY_(.+?)_\$_(.+)$", line)
            if not match:
                sys.exit(f"Unrecognized category: {line}")
            cls, category = match.groups()
            categories += 1
            field = None
        elif re.match(r"^    \S", line):
            field = line.split()[0]
        elif field in ("instanceMethods", "classMethods", "protocols") and line.startswith("        count "):
            expected_checks += int(line.split()[-1])
        elif field in ("instanceMethods", "classMethods") and line.startswith("        name "):
            kind = "-" if field == "instanceMethods" else "+"
            checks.append(dict(cls=cls, category=category, kind=kind, name=line.split()[-1]))
        elif field == "protocols" and line.startswith("            name "):
            checks.append(dict(cls=cls, category=category, kind="protocol", name=line.split()[-1]))

    # Each __objc_catlist entry on the supported hosts is one 64-bit pointer.
    sizes = re.findall(r"sectname __objc_catlist\s+segname \S+\s+addr \S+\s+size (0x\w+)",
                       otool("-l"))
    if not categories or categories * 8 != sum(int(size, 16) for size in sizes):
        sys.exit("Incomplete category inventory; check otool output")
    if not checks or len(checks) != expected_checks:
        sys.exit(f"Read {len(checks)} of {expected_checks} category methods and conformances")
    print(f"Checking {len(checks)} methods and conformances in {categories} categories", flush=True)
    return checks


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("-b", "--build-dir", type=Path, default=Path("XCFrameworkBuildPath/build/Sentry"),
                        help="Static build directory containing lib/ and framework/")
    parser.add_argument("-s", "--sdk", choices=TARGETS, required=True, help="SDK of the framework slice")
    parser.add_argument("-d", "--device", help="Booted simulator UDID (required for simulators)")
    args = parser.parse_args()
    if (args.sdk != "macosx") != bool(args.device):
        parser.error("--device is required only for simulator SDKs")

    arch = platform.machine()
    inventory = category_inventory(args.build_dir / "lib/Sentry" / args.sdk / "libSentry.a", arch)
    frameworks = args.build_dir / "framework/Sentry" / args.sdk
    tool = ["xcrun", "--sdk", args.sdk]
    target = ["-target", f"{arch}-{TARGETS[args.sdk]}", "-F", frameworks]
    link = [*tool, "swiftc", *target, "-Osize", "-Xlinker", "-dead_strip", "-framework", "Sentry"]
    runner = ["xcrun", "simctl", "spawn", args.device] if args.device else []

    with tempfile.TemporaryDirectory() as tmp:
        # Each consumer must work without the other consumers' references.
        failures = []
        for model in ("exception", "message"):
            executable = Path(tmp) / model
            obj = executable.with_suffix(".o")
            subprocess.run([*tool, "clang", *target, "-Os", "-fobjc-arc", "-fmodules",
                            f"-DTEST_EXCEPTION={int(model == 'exception')}", "-c",
                            Path(__file__).with_suffix(".m"), "-o", obj], check=True)
            subprocess.run([*link, "-framework", "Foundation", "-lc++", obj, "-o", executable], check=True)
            if subprocess.run([*runner, executable]).returncode:
                failures.append(model)

        executable = Path(tmp) / "consumer"
        subprocess.run([*link, Path(__file__).with_suffix(".swift"), "-o", executable], check=True)
        result = subprocess.run([*runner, executable, json.dumps(inventory)])
        if result.returncode:
            failures.append("SDK")
        if failures:
            sys.exit(f"Static category checks failed: {', '.join(failures)}")


if __name__ == "__main__":
    main()
