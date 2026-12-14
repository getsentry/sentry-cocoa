# Develop Documentation

This is a collection of documents that can help you develop for the SentrySDK.

- ARCHITECTURE.md: the high-level concepts, features and organization of the codebase
- SENTRY-OBJC.md: the pure Objective-C wrapper for ObjC++ consumers without modules
- KSCRASH_DOWNSTREAM_AUDIT.md: Downstream SDK use of private and V10-removed APIs, with follow-ups for the KSCrash migration
- [KSCrash Managed Signal Plugin Maintenance](KSCrash_MANAGED_SIGNAL_PLUGIN_MAINTENANCE.md): managed-runtime signal ordering, lifecycle and upgrade guidance
- SWIFT.md: how we handle the intricacies when mixing Swift and ObjC/++
- SWIZZLING.md: how to add and apply a typed method swizzle
- TEST.md: unit testing, UI testing and static/runtime analysis
- BUILD.md: how we configure and build our SDK deliverables
- [CI.md](CI.md): CI gates, background-step dependencies, and performance verification
- RELEASE.md: our release processes and best practices
- ANNUAL_OS_COMPATIBILITY.md: yearly playbook for validating the SDK against the new Apple OS generation
- MIRRORING.md: how code and releases are mirrored to downstream repositories
- OBJC-LOAD-AND-LINKING.md: how Objective-C +load interacts with build configurations and distribution formats
- SDK_HISTORY.md: historical context and FAQ for the SDK
- SPEC_COMPLIANCE.md: SDK specification compliance manifest maintenance

## API documentation

Run `make build-docs` to generate the static DocC site in `.build/documentation`, or run `make preview-docs` to build and serve it at <http://localhost:8000>.

The [Documentation workflow](../.github/workflows/documentation.yml) validates documentation changes on eligible pull requests. The [Release workflow](../.github/workflows/release.yml) calls it after release checks pass on `main` to publish the [SDK API reference](https://getsentry.github.io/sentry-cocoa/). You can also run the Documentation workflow manually from `main` to republish the site.
