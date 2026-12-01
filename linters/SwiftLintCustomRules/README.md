# SwiftLint custom rules

Native SwiftLint extra rules compiled into SwiftLint via Bazel.

```text
Sources/   Rule implementations (globbed into extra_rules)
Tests/     Swift Testing (bazel test //:StandaloneObjCExtensionRuleTests)
build.sh   Builds the extra-rules binary with Bazel and copies it to --output
run.sh     Lints the Cocoa SDK Sources/ with the extra-rules binary
```

Homebrew SwiftLint cannot load extra rules. `make check-objc-standalone-extensions`
builds `@SwiftLint//:swiftlint` and runs only `standalone_objc_extension` against
the SDK (default: repo `Sources/`). Set `SWIFTLINT_CUSTOM_RULES_BINARY` to a
binary produced by `build.sh` to lint without invoking Bazel.

## Commands

From the repository root:

```sh
# Lint the Cocoa SDK (make lint / CI)
make check-objc-standalone-extensions

# Swift Testing for extra rules
make test-swiftlint-custom-rules
```

Requires [bazelisk](https://github.com/bazelbuild/bazelisk) (`brew install bazelisk`
or `make init-ci-format`). The first build compiles SwiftLint and takes several
minutes; later runs are cached.

## CI caching

The `Check ObjC Extensions` job in `lint-swiftlint-formatting.yml` caches the
binary from `build.sh`. The key includes the runner's Xcode version and a hash
of this directory, so a cache hit lints in seconds without Bazel. The job runs
the Bazel tests on pushes and on pull requests that match
`run_swiftlint_custom_rules_tests_for_prs` in `.github/file-filters.yml`.

The Bazel disk cache key also includes the Xcode version. Bazel action keys
depend on the toolchain, and GitHub Actions caches are immutable, so a key
without the Xcode version keeps restoring outputs that never hit after an image
update. Only non-pull-request runs save caches.

Suppress a file with `// swiftlint:disable standalone_objc_extension`.

## Adding a rule

1. Add a `@SwiftSyntaxRule` type under `Sources/`.
2. Register it in `Sources/ExtraRules.swift`.
3. Add tests under `Tests/`.
4. Keep the SwiftLint module version in `MODULE.bazel` in sync with
   `scripts/.swiftlint-version`. `make update-versions` / `make init` patches
   `MODULE.bazel` and regenerates `MODULE.bazel.lock`; `make check-versions`
   fails if the module version drifts.
