---
name: flutter-release-and-publishing
description: Prepare, verify and publish a flutter_cyanbridge release to pub.dev under the devsolux.com verified publisher, with an immutable GitHub tag and release, exposure and licensing gates, and recovery rules for partial releases.
---

# Flutter release and publishing

Project-owned skill for `flutter_cyanbridge`. Keep it separate from the
upstream Flutter/Dart skills. `AGENTS.md` stays authoritative for architecture,
vendor SDK and hardware rules; SDK and dependency upgrades follow
[flutter-dependency-and-runtime-standards](../flutter-dependency-and-runtime-standards/SKILL.md).

## Authority

- Every release needs its own explicit authorization from the maintainer for
  the exact version. Past approvals never carry over.
- Commit, push, tag, release, publish, transfer or change visibility only when
  that authorization covers the action. Never force-push, rewrite history,
  move or delete tags, retract a version or bump a version to hide a failure.
- The Google account that runs `flutter pub publish` must be a member of the
  `devsolux.com` publisher. Verify membership in the authenticated pub.dev UI
  before uploading; a public contact address proves nothing. Never read, print
  or copy `pub-credentials.json`, OAuth codes or tokens.

## Fixed state

| Item | Value |
| --- | --- |
| Repository | `devsoluxhq/flutter-cyanbridge` (public), default branch `main` |
| Package | `flutter_cyanbridge` at the repository root |
| Registry | `https://pub.dev` only; no `publish_to`, `PUB_HOSTED_URL` or custom host |
| Publisher | verified publisher `devsolux.com`; ownership is set on pub.dev, never in `pubspec.yaml` |
| Tags | annotated `v<version>` on the released `main` commit |
| Toolchain | Flutter `3.50.3+` / Dart `3.14.3+`, pinned in `.fvmrc` |

pub.dev requires a new package's first version to be uploaded by an individual
Google account and then transferred to the publisher in the package's Admin tab.
That applies only to 1.0.0. Later versions upload directly as a `devsolux.com`
member; no transfer is repeated.

## Gates, in order

1. **Scope.** Confirm repository, package, version and remote state with
   explicit `-R devsoluxhq/flutter-cyanbridge`. Query
   `https://pub.dev/api/packages/flutter_cyanbridge` and the tag/release list;
   an existing version or tag is never overwritten.
2. **Versions.** `pubspec.yaml`, `example/pubspec.yaml`,
   `android/build.gradle.kts` and `ios/flutter_cyanbridge.podspec` carry the same
   version (`python3 tool/check_package.py` enforces this). Move `## Unreleased`
   in `CHANGELOG.md` to `## <version>` with only real changes.
3. **Exposure and licensing.** Scan history and tree with
   `gitleaks git --log-opts=--all --redact` and `gitleaks dir --redact`; run
   `trivy fs` and check Gradle coordinates against OSV (Trivy has no Gradle
   lockfile to read). Vendor binaries must match `vendor-sdk-provenance.json`
   (`python3 tool/verify_vendor_sdks.py`) and keep the notices in
   `LICENSING.md` and `THIRD_PARTY_NOTICES.md`. Never relicense vendor material.
   A changed vendor binary needs a fresh redistribution check before release.
4. **Quality.** Run the full verification list of the dependency skill, including
   the example builds, native tests, integration tests on an iOS Simulator and
   an Android emulator, and `bash tool/check_cocoapods_consumer.sh`. Lint the
   workflow with `actionlint` and `zizmor`. Report unavailable targets as
   unverified, never as passed. Physical hardware acceptance stays separate.
5. **Package contents.** `flutter pub publish --dry-run` must end with no
   warnings. Read the whole file list: it must contain `lib/`, `android/`
   (including `android/vendor/`), `ios/` (including `QCSDK.framework`), `example/`,
   `doc/`, `pigeons/`, `tool/`, `LICENSE`, `LICENSING.md`, `NOTICE` and
   `THIRD_PARTY_NOTICES.md`, and must not contain `.agents/`, `.claude/`,
   `AGENTS.md`, `skills-lock.json`, `.github/`, build outputs, lockfiles other
   than `example/pubspec.lock`, or signing material. `.pubignore` replaces
   `.gitignore` for publishing, so keep both in step.
6. **Commit.** Logical commits on `main` only, pushed without force. GitHub
   Actions CI (`.github/workflows/ci.yml`) must pass on the release commit.
   That commit is `RELEASE_SHA`; every later step uses it.
7. **Clean source.** Create a detached worktree at `RELEASE_SHA` outside the
   checkout, rerun the dry-run there, and save a manifest of the upload paths
   and SHA-256 hashes outside the repository.
8. **Publish.** From that worktree run `flutter pub publish`. Complete the
   OAuth login interactively in the browser and answer the confirmation prompt
   only after checking the listed files. Never use `--force`, `--skip-validation`
   or a different server. On failure or timeout, query the pub.dev API before
   any retry.
9. **Verify.** Fetch `https://pub.dev/api/packages/flutter_cyanbridge/versions/<version>`,
   check `archive_sha256`, download that exact archive and compare its files
   with the manifest. Resolve the hosted version in a fresh consumer project
   with a separate `PUB_CACHE`, then analyze and build code that imports the API.
   Confirm the package page shows the verified publisher `devsolux.com`.
10. **Tag and release.** Only after verification, create
    `git tag -a v<version> -m "Release v<version>" <RELEASE_SHA>`, push only that
    tag, check that the peeled remote tag equals `RELEASE_SHA`, then
    `gh release create v<version> -R devsoluxhq/flutter-cyanbridge --verify-tag --draft --notes-file <file outside the repo>`.
    Review the draft, then publish it with `gh release edit --draft=false --latest`.
    No binary assets. Notes come from the changelog and link the pub.dev version.

## Recovery

External systems are not transactional; read their state before every write.

- Version not on pub.dev: fix the blocker, then repeat gates 5–8.
- Version on pub.dev, archive not yet verified: never re-upload; finish gate 9.
- Publisher not `devsolux.com`: stop and report. A transfer is a one-time,
  separately authorized pub.dev Admin action, never a pubspec change.
- Tag exists: reuse it only if it peels to `RELEASE_SHA`; otherwise stop.
- Draft release exists for the tag: finish it instead of creating another.
- A serious problem found after publishing: report it and propose a new
  version; never delete, retract or overwrite automatically.

Never edit tracked release files after tagging to record results. Keep release
notes, manifests and evidence outside the repository and the package.
