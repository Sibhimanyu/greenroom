# Mandatory update gate

Status: built locally; live update and browser flows have not been exercised.

- **UG1 (built, tested).** Mac service request builders send `X-Greenroom-Version` from `CFBundleShortVersionString`.
- **UG2 (built, tested).** Mac calls with a version header, host key, or bearer token are checked against `MIN_MAC_VERSION`, defaulting to the current project version. Missing or old versions receive 426 `update_required`; browsers without those headers pass. The release script synchronizes the default with `project.yml`; the Node suite and `scripts/check.sh` fail on drift.
- **UG3 (built, tested).** `GET /api/admin/versions` returns per-version in-memory counts only with the `OPS_TOKEN` bearer; without the environment variable it is off.
- **UG4 (built; interactive behavior unverified).** A Mac receiving `update_required` presents a blocking screen with Update and Quit, and rechecks `/api/mac-version` when active. Local files remain untouched.
- **UG5 (built; live browser behavior unverified).** Crew and audience pages explain when a host must update.
- **UG6 (built, fixture checked).** `scripts/release.sh <version> <notes> --critical <minimum-build>` marks the generated item critical and sets `sparkle:minimumAutoupdateVersion` to the specified CFBundleVersion build number. This Sparkle field controls eligibility for automatic installation; it is not a server-side minimum.
