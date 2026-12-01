#!/usr/bin/env python3
"""Write a package .xctestrun whose coverage filters include module headers.

Xcode limits each test bundle's coverage report to the SourceFiles it exports
for that bundle. For SwiftPM targets, the list contains compiled sources only,
so inline code in headers is dropped. Add each Sources/<Module> header to the
test bundles that list the most sources from its module, so headers are
reported where their sibling sources are. Writes a sibling .coverage.xctestrun
and prints its path; the original stays unchanged.
"""

import argparse
from collections import Counter
import os
from pathlib import Path
import plistlib
import sys

SDKS = {"macOS": "macosx", "Catalyst": "macosx", "iOS": "iphonesimulator",
        "tvOS": "appletvsimulator", "watchOS": "watchsimulator", "visionOS": "xrsimulator"}
HEADERS = (".h", ".hpp")


def module_of(path, package):
    """Return Sources/<Module> for a file below the package, otherwise None."""
    parts = Path(os.path.realpath(path)).parts
    root = package.parts
    if parts[:len(root)] != root or len(parts) < len(root) + 3 or parts[len(root)] != "Sources":
        return None
    return "/".join(parts[len(root):len(root) + 2])


def add_module_headers(metadata, package):
    package = Path(os.path.realpath(package))
    bundles = [info for info in metadata.get("CodeCoverageBuildableInfos", [])
               if "SourceFiles" in info and any(".xctest/" in path for path in info["ProductPaths"])]
    if not bundles:
        sys.exit("Exported metadata has no test bundle coverage; check that coverage is enabled and ARCHS is concrete")

    # Count sources per module and bundle. Only the bundles listing the most sources
    # own a module's headers, so incidental listings (placeholders) pull in nothing.
    counts = {}
    for info in bundles:
        prefix = info.get("SourceFilesCommonPathPrefix", "")
        modules = Counter(module_of(os.path.join(prefix, f), package) for f in info["SourceFiles"])
        modules.pop(None, None)
        for module, count in modules.items():
            counts.setdefault(module, []).append((count, info))

    for header in sorted(p for p in (package / "Sources").rglob("*") if p.suffix in HEADERS):
        owners = counts.get(module_of(header, package), [])
        for count, info in owners:
            relative = os.path.relpath(header, os.path.realpath(info.get("SourceFilesCommonPathPrefix", "/")))
            if count == max(owners, key=lambda owner: owner[0])[0] and relative not in info["SourceFiles"]:
                info["SourceFiles"].append(relative)
    return metadata


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("-d", "--derived-data", required=True, help="DerivedData path used for build-for-testing")
    parser.add_argument("-c", "--configuration", required=True, help="Build configuration, for example Debug")
    parser.add_argument("-p", "--platform", required=True, choices=sorted(SDKS), help="Test platform")
    parser.add_argument("-t", "--test-plan", required=True, help="Package test plan, for example SentrySPM_Base_v10")
    parser.add_argument("-w", "--workspace", required=True, help="Prepared package directory")
    args = parser.parse_args()

    sdk = SDKS[args.platform]
    paths = [p for p in Path(args.derived_data).glob(f"Build/Products/SentrySPM_{args.test_plan}_{sdk}*.xctestrun")
             if not p.name.endswith(".coverage.xctestrun")]
    if len(paths) != 1:
        sys.exit(f"Expected exactly one .xctestrun for {args.test_plan}/{sdk}; build-for-testing first")
    metadata = plistlib.loads(paths[0].read_bytes())

    suffix = "" if args.platform == "macOS" else "-maccatalyst" if args.platform == "Catalyst" else f"-{sdk}"
    bundle = metadata["TestConfigurations"][0]["TestTargets"][0]["TestBundlePath"]
    if not bundle.startswith(f"__TESTROOT__/{args.configuration}{suffix}/"):
        sys.exit("Build configuration mismatch; build-for-testing with the same configuration and destination first")

    output = paths[0].with_suffix(".coverage.xctestrun")
    output.write_bytes(plistlib.dumps(add_module_headers(metadata, args.workspace)))
    print(output)


if __name__ == "__main__":
    main()
