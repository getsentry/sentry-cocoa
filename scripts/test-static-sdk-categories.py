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


def xcrun(*args):
    # otool can print non-text bytes next to relocations.
    return subprocess.check_output(["xcrun", *args], text=True, errors="replace")


def check_helpers(archive):
    # Even an archive containing one member per SwiftPM target masks missing
    # references. Require the referring and extension objects separately.
    client = {
        f"SentryClient+{name}.o": f"SentryClient{name}Linker"
        for name in (
            "Attachments", "ErrorEvents", "EventCapture", "EventContext", "EventPreparation",
            "EventSending", "ReplayAndFeedback", "SessionsAndCrashes", "Telemetry",
        )
    }
    sdk = {
        "SentryApplicationExtensions.o": "PlaceholderSentryApplication",
        "SentryProcessInfo.o": "PlaceholderProcessInfoClass",
        "SentryNSNotificationCenterWrapper.o": "PlaceholderNotificationCenterClass",
        "Options+Dictionary.o": "PlaceholderOptionsDictionaryClass",
        "SentryReplayNetworkDetails+Capture.o": "PlaceholderReplayNetworkDetailsClass",
        "Scope+Event.o": "PlaceholderScopeEventClass",
        "Scope+Observers.o": "PlaceholderScopeObserversClass",
        "Scope+State.o": "PlaceholderScopeStateClass",
    }
    # Standalone Objective-C consumers need not load the SDK or client.
    identifier = {"SentryMsgPackSerializer.o": "SentryMsgPackSerializer"}
    anchors = {"SentryClient.o": client, "SentrySDKInternal.o": sdk, "SentryId.o": identifier}
    members = set(xcrun("ar", "-t", archive).splitlines())
    missing = set(anchors).union(*anchors.values()) - members
    if missing:
        sys.exit(f"Expected individual archive members, missing: {sorted(missing)}")

    # Some extensions have other live references. Also enforce the explicit
    # class references, without depending on the Swift mangling prefix.
    symbols = xcrun("nm", "-A", "-uj", archive).splitlines()
    failures = []
    for source, helpers in anchors.items():
        refs = [line for line in symbols if f":{source}: _OBJC_CLASS_$_" in line]
        for helper in helpers.values():
            if not any(line.endswith(helper) for line in refs):
                failures.append(f"{source} missing reference to {helper}")
    return failures


def category_inventory(archive):
    # Read the input archive, never the dead-stripped executable. This includes
    # Swift-generated categories, protocol-only extensions and platform gates.
    metadata = xcrun("otool", "-ov", archive)
    checks = []
    categories = 0
    expected_checks = 0
    in_catlist = False
    field = None
    for line in metadata.splitlines():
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
                       xcrun("otool", "-l", archive))
    if not categories or categories * 8 != sum(int(size, 16) for size in sizes):
        sys.exit("Incomplete category inventory; check otool output")
    if not checks or len(checks) != expected_checks:
        sys.exit(f"Read {len(checks)} of {expected_checks} category methods and conformances")
    print(f"Checking {len(checks)} methods and conformances in {categories} categories", flush=True)
    return checks


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("-f", "--framework", type=Path, required=True, help="Static Sentry.framework")
    parser.add_argument("-s", "--sdk", choices=TARGETS, required=True, help="SDK of the framework slice")
    parser.add_argument("-d", "--device", help="Booted simulator UDID (required for simulators)")
    args = parser.parse_args()
    if (args.sdk != "macosx") != bool(args.device):
        parser.error("--device is required only for simulator SDKs")

    arch = platform.machine()
    with tempfile.TemporaryDirectory() as tmp:
        archive = args.framework / "Sentry"
        if not xcrun("lipo", "-info", archive).startswith("Non-fat"):
            thin = Path(tmp) / "Sentry.a"
            xcrun("lipo", archive, "-thin", arch, "-output", thin)
            archive = thin
        failures = check_helpers(archive)
        for failure in failures:
            print(failure, file=sys.stderr)
        inventory = category_inventory(archive)

        tool = ["xcrun", "--sdk", args.sdk]
        target = ["-target", f"{arch}-{TARGETS[args.sdk]}", "-F", args.framework.parent]
        link = [*tool, "swiftc", *target, "-Osize", "-Xlinker", "-dead_strip", "-framework", "Sentry"]
        runner = ["xcrun", "simctl", "spawn", args.device] if args.device else []

        # Link each standalone model separately, without the SDK probe's SentrySDK reference.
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
        if failures or result.returncode:
            sys.exit("Static SDK category retention failed")


if __name__ == "__main__":
    main()
