#!/usr/bin/env python3
"""Add Sources/<Module> headers to package test coverage filters.

Package test bundles only report the compiled sources xcodebuild exports, which
omits inline header code. Each header is added to the bundles that list the most
sources from its module. Prints the path of the edited .coverage.xctestrun copy.
"""

import os
import plistlib
import sys
from collections import Counter
from pathlib import Path

products, plan, platform, workspace = sys.argv[1:]
sdk = {"iOS": "iphonesimulator", "tvOS": "appletvsimulator", "watchOS": "watchsimulator",
       "visionOS": "xrsimulator"}.get(platform, "macosx")
original, = [p for p in Path(products).glob(f"SentrySPM_{plan}_{sdk}*.xctestrun") if ".coverage." not in p.name]
metadata = plistlib.loads(original.read_bytes())
package = os.path.realpath(workspace) + "/"


def module(path):
    path = os.path.realpath(path)
    return "/".join(path[len(package):].split("/")[:2]) if path.startswith(package + "Sources/") else None


owners = {}
for info in metadata["CodeCoverageBuildableInfos"]:
    if any(".xctest/" in path for path in info["ProductPaths"]):
        prefix = os.path.realpath(info["SourceFilesCommonPathPrefix"])
        for name, count in Counter(module(os.path.join(prefix, f)) for f in info["SourceFiles"]).items():
            owners.setdefault(name, []).append((count, prefix, info))

for header in sorted(Path(package, "Sources").rglob("*.h*")):
    candidates = owners.get(module(header), [])
    for count, prefix, info in candidates:
        if count == max(c for c, _, _ in candidates):
            info["SourceFiles"].append(os.path.relpath(header, prefix))

output = original.with_suffix(".coverage.xctestrun")
output.write_bytes(plistlib.dumps(metadata))
print(output)
