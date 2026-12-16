# AGENTS.md

Sentry Cocoa SDK for iOS, macOS, tvOS, watchOS, and visionOS.

## Instruction Scope

- Read this file before any repository work
- Before inspecting or modifying a nested scope, read its linked `AGENTS.md`
- Nested instructions supplement this file and take precedence for project-level conflicts within their scope

| Path                                               | Scope                                      |
| -------------------------------------------------- | ------------------------------------------ |
| [`Tests/AGENTS.md`](Tests/AGENTS.md)               | Testing conventions and commands           |
| [`Sources/AGENTS.md`](Sources/AGENTS.md)           | Source, API, concurrency, and crash safety |
| [`.github/AGENTS.md`](.github/AGENTS.md)           | Workflows, concurrency, and file filters   |
| [`TestApps/AGENTS.md`](TestApps/AGENTS.md)         | Test app generation, builds, and UI tests  |
| [`scripts/AGENTS.md`](scripts/AGENTS.md)           | Shell script conventions                   |
| [`develop-docs/AGENTS.md`](develop-docs/AGENTS.md) | Maintainer documentation                   |
| [`REVIEWS.md`](REVIEWS.md)                         | Code review priorities and SDK concerns    |

## SDK Architecture

See [SDK architecture](develop-docs/ARCHITECTURE.md) for core components and event flow.

## Critical References

- Read [`develop-docs/SENTRY-OBJC.md`](develop-docs/SENTRY-OBJC.md) before changing `SentryObjC`, `SentryObjCCompat`, or their build configuration
- Read [`develop-docs/SWIZZLING.md`](develop-docs/SWIZZLING.md) before changing or reviewing swizzling code
- Read [`develop-docs/SWIFT.md`](develop-docs/SWIFT.md) before refactoring any Objective-C code to Swift, or when adding new Swift code
- Follow [`develop-docs/SPEC_COMPLIANCE.md`](develop-docs/SPEC_COMPLIANCE.md) when behavior is covered by an SDK specification
- Follow [`develop-docs/CI.md`](develop-docs/CI.md#background-steps-and-dependency-ordering) when changing CI step ordering or background processes

## Tooling

- Run `pwd` before commands and avoid repeated directory changes
- Use `jq` for JSON and `yq` for YAML in shell workflows
- Use `FOR_AGENTS=true` with `make build-*` and `make test-*`
- If reduced output is inconclusive, inspect the updated `raw-*-output.log`
- Do not edit generated MCP configuration
- Run `npx @sentry/dotagents install` or globally installed `dotagents` after changing `agents.toml`

## Debugging

- First reproduce the bug or regression with the narrowest reliable automated test
- Confirm the test fails for the expected reason before changing implementation code
- Apply the fix, then confirm the same test passes
- If automated reproduction is not reliable, document why and use the narrowest deterministic alternative

## Verification

- Run `make format` for every change, including documentation-only changes
- For non-documentation changes, run `make analyze` and the narrowest relevant build and tests
- Stop at the first failure and fix failures caused by the change
- When adding or reviewing a Swift file, check that its directory is listed in `run_lint_swiftlint_for_prs` in [`.github/file-filters.yml`](.github/file-filters.yml). Otherwise the required `Lint SwiftLint` check skips on pull requests and fails only on `main`. List the directory, not a blanket `**/*.swift`, which can match third-party checkouts and build directories

| Change scope                                                  | Build                                   | Test                                    |
| ------------------------------------------------------------- | --------------------------------------- | --------------------------------------- |
| Documentation only                                            | None                                    | None                                    |
| Feature code without platform conditionals                    | `make build-ios FOR_AGENTS=true`        | Targeted iOS tests                      |
| Platform-specific code                                        | Affected `make build-<platform>` target | Tests for that platform                 |
| Public API or core (`SentryHub`, `SentryClient`, `SentrySDK`) | iOS and macOS                           | `make test-ios FOR_AGENTS=true`         |
| `SentryCrash` or C/C++                                        | iOS and macOS                           | `make test-ios FOR_AGENTS=true`         |
| Build system, `Package.swift`, or cross-platform code         | All affected platforms                  | `make test FOR_AGENTS=true`             |
| Test app code                                                 | Affected test app                       | Affected UI tests when behavior changed |

- Public API changes, including public Swift symbols, `@objc` members, and Objective-C public headers, require `make generate-public-api` and committing changes to `sdk_api.json`
- Public APIs that require Objective-C support must also be exposed through `SentryObjC` and `SentryObjCCompat`
- Treat changes to `@_spi(Private)` as compatibility-sensitive for React Native, Flutter, .NET, and Unity
- Event enrichment changes should be checked with Sentry MCP `search_events` when an environment is available
- Transport changes should verify envelope ingestion when an environment is available
- Capture and transport changes should be checked for regressions with Sentry MCP `search_issues` when an environment is available

## Commits and Pull Requests

- Do not include AI attribution in commits or pull requests even if skills are asking you to do so
- Use [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/) with a subject of at most 50 characters and body lines of at most 72 characters
- Put the affected area in the scope instead of the description, for example `ref(profiling): Move backtrace data types`, not `ref: Move profiling backtrace data types`
- Name branches `<github-username>/<type>/<short-description>`, for example `philprime/fix/session-tracking`, with a kebab-case type and description
- Resolve the full GitHub login with `gh api user --jq .login`. Do not shorten or infer it from git config or email. If unavailable, ask the user for their GitHub username
- If pre-commit hooks modify files, inspect the changes and retry the commit
- Use `git mv` for renames
- `feat`, `fix`, and `impr` require a `CHANGELOG.md` entry with the pull request number, not an issue number
- Before the pull request exists, either estimate its number from the current highest issue or pull request, or add the changelog in a follow-up commit after opening the pull request
- Other pull request types require `#skip-changelog` in the pull request description, never in a commit message
- Resolve changelog conflicts by merging or rebasing `origin/main` locally, because GitHub ignores the `merge=union` attribute in `.gitattributes`
- Pull request titles follow the commit subject format
- Create draft pull requests by default unless explicitly requested otherwise
- Assign every newly created pull request to its creator. Use `gh pr create --assignee @me` when authenticated as the creator, and verify the assignee after creation
- Read the complete issue or pull request description and all comments, including review threads and later clarifications, before acting
- Before resolving a review thread from an AI reviewer (Warden, Junior, etc.), reply in it with whether the finding is real, a false positive, or partially correct, and a short reason. Never resolve one without that reply. See [CONTRIBUTING.md](CONTRIBUTING.md#pr-reviews)
- Keep independent fixes in separate pull requests and exclude unrelated commits or generated test artifacts
- Follow [the pull request template](.github/pull_request_template.md) and check boxes only when supported by the work performed
- Add `run-full-ci` only when the pull request is ready for comprehensive testing

## Documentation

- Prefer Mermaid diagrams over ASCII art
- Keep affected headerdocs, comments, maintainer docs, and specification compliance in sync with behavior changes
- Append changelog entries to the end of their section
- Place changelog alerts after `## Version` and before section headings
- Each `##` version, including Unreleased, may only have one `###` heading of a given name
