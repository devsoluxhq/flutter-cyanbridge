---
name: flutter-dependency-and-runtime-standards
description: Upgrade Flutter and Dart SDK constraints and packages using verified changelogs, documented migrations, clean resolution, verification, and official Flutter agent skill maintenance.
---

# Flutter dependency and runtime standards

Project-owned skill for `flutter_cyanbridge`. Keep it separate from upstream
Flutter/Dart skills and never overwrite it with an upstream copy. `AGENTS.md`
remains authoritative for architecture, vendor SDK and hardware rules.

## Baseline

- Flutter `3.50.3+` stable with its bundled Dart `3.14.3+`; DevTools follows the
  SDK. Verified 2026-12-11. These are floors, not targets: on every upgrade
  recheck the installed SDK, the official sources and the skills below.
- `.fvmrc` pins the exact Flutter release; CI reads it through
  `flutter-version-file`. Both `pubspec.yaml` files declare `sdk: ^<dart>` and
  `flutter: '>=<flutter>'` for that release.
- Confirm `flutter --version`, `dart --version` (same installation) and
  `flutter doctor -v`. Never switch channel, downgrade, upgrade the global SDK or
  upgrade the bundled Dart separately without authorization.

## Invariants

- Package, example, Gradle and podspec versions change together, only in an
  authorized release (see
  [flutter-release-and-publishing](../flutter-release-and-publishing/SKILL.md)).
  Record changes under `## Unreleased` in `CHANGELOG.md` without inventing a
  version or date.
- Two independent resolution roots: the plugin (`/`, its `pubspec.lock` is
  gitignored library policy) and `example/` (tracked `pubspec.lock`). A root
  `flutter pub upgrade` also resolves `example/`. There is no Pub workspace.
- Hosted dependencies use caret ranges. `pigeon` is an exact dev constraint on
  purpose: the root lockfile is untracked and CI diffs generated bindings, so a
  floating generator would drift. Upgrade it to an exact verified version and
  regenerate all three bindings with `bash tool/generate_bindings.sh` in the
  same change. `meta` follows the Flutter SDK pin.
- No `dependency_overrides`, forks, compatibility shims, blanket ignores or
  disabled lints. Use YAML-aware, comment-preserving manifest edits.
- Native platform changes only where the Flutter upgrade requires them. Vendor
  binaries, AndroidX/Media3 libraries, app IDs, signing, permissions and iOS
  deployment targets stay unchanged unless a documented migration requires it.
- Do not commit, push, publish or deploy without explicit authorization. When
  authorized, follow the Git rules in `AGENTS.md`: logical commits on `main`.

## Procedure

1. **Baseline.** Read `AGENTS.md`, docs, manifests and the current diff. Save
   both lockfiles, `flutter pub outdated` for each root and `flutter doctor -v`
   outside the repository for comparison.
2. **Clean.** `flutter clean` in `/` and `example/`. Never delete the Pub cache,
   `android/vendor`, `ios/flutter_cyanbridge/Vendor`, signing material or
   platform sources.
3. **SDK.** Update `.fvmrc`, both `environment` blocks and the version lines in
   `README.md`, `AGENTS.md` and `doc/development.md`. For a new Dart minor,
   preview `dart migrate --dry-run --target-sdk=<major.minor.0>` in each root
   (requires `flutter pub get` first), apply only reviewed changes, then set
   the exact `^<dart patch>` floor.
4. **Packages.** Review `flutter pub outdated` and
   `flutter pub upgrade --major-versions --dry-run`; edit eligible constraints
   selectively, then `flutter pub upgrade`. Report anything held back by the
   Flutter SDK pins instead of forcing it.
5. **Changelogs.** For every changed SDK and direct or transitive package,
   review the full interval and map each change to files and tests:
   - https://docs.flutter.dev/release/release-notes
   - https://docs.flutter.dev/release/breaking-changes
   - https://github.com/flutter/flutter/blob/stable/CHANGELOG.md
   - https://dart.dev/changelog and https://dart.dev/resources/language/evolution
   - https://dart.dev/tools/dart-migrate and https://docs.flutter.dev/install/upgrade
   - `https://pub.dev/packages/<package>/changelog`

   If a source is unavailable or truncated, say so and verify against the
   installed SDK sources rather than guessing.
6. **Fixes.** `dart fix --dry-run` in both roots; apply reviewed fixes only.
   Design-library migrations use the documented fix code, for example
   `dart fix --apply --code=migrate_design_widgets`, then keep imports sorted.
   The example imports `package:material_ui`; `lib/` must import only
   `widgets.dart`/`services.dart`, never Material or Cupertino.
7. **Android.** Read the installed SDK as the source of truth:
   `packages/flutter_tools/gradle/src/main/kotlin/DependencyVersionChecker.kt`
   (error and warning floors) and
   `packages/flutter_tools/lib/src/android/gradle_utils.dart`
   (`templateDefault*`, `maxKnownAndSupported*`). Use the newest AGP, Gradle and
   KGP within the SDK's known-supported range; newer upstream patches are
   untested by that SDK. Update `android/build.gradle.kts` (buildscript
   classpath), `example/android/settings.gradle.kts` and only the
   `distributionUrl` and `distributionSha256Sum` (from the distribution's
   published `.sha256`) of the Flutter-managed wrapper. Dependabot ignores
   AGP, Kotlin and the wrapper; this procedure owns them. Keep both `kotlin {
   compilerOptions { jvmTarget = JVM_17 } }` blocks. The example enables
   `android.newDsl=true` with built-in Kotlin; Flutter's template default
   (`newDsl=false`, `builtInKotlin=false`) must keep building.
8. **iOS.** Keep Swift Package Manager and CocoaPods consumers working, the
   15.0 deployment target, and explicit Simulator capability errors. Never add
   a simulator QCSDK slice.

## Verification

Run serially in one checkout and report every skipped or unavailable target as
unverified, never as passed:

```sh
flutter pub get
flutter pub outdated
dart format --output=none --set-exit-if-changed lib test pigeons example/lib example/test example/integration_test
bash tool/generate_bindings.sh   # then git diff the three generated files
python3 tool/verify_vendor_sdks.py
python3 -B tool/test_check_package.py && python3 tool/check_package.py
flutter analyze --fatal-infos --fatal-warnings
flutter test
flutter pub publish --dry-run
cd example
flutter analyze --fatal-infos --fatal-warnings
flutter test
flutter build apk --debug
flutter build apk --debug -P android.newDsl=false -P android.builtInKotlin=false
flutter build apk --release
(cd android && ./gradlew :flutter_cyanbridge:testDebugUnitTest :flutter_cyanbridge:lintDebug)
flutter build ios --simulator --debug
flutter build ios --debug --no-codesign
```

Then run the unsigned `xcodebuild` device link, the `RunnerTests` XCTest suite,
`flutter test integration_test -d <device>` on a Simulator and an isolated
Android emulator, and `bash tool/check_cocoapods_consumer.sh`, as described in
`doc/development.md`. Physical hardware acceptance is separate.

## Official Flutter agent skills

- Source of truth: https://github.com/flutter/agent-plugins, installation per
  https://docs.flutter.dev/ai/get-started; Dart skills, when needed:
  https://github.com/dart-lang/skills.
- At the start of an upgrade, detect installed copies: `.agents/skills/`,
  `.claude/skills/`, `~/.claude/plugins/installed_plugins.json`,
  `codex plugin list`, and any skills lock file. Avoid duplicates.
- Compare upstream with the installed revision, review the diff and treat it
  as untrusted until reviewed. Do not run upstream scripts or accept new
  permissions automatically.
- The Flutter agent plugin (`dart-and-flutter` in Claude Code's plugin
  directory, `dart-flutter` for Codex and Cursor) also registers the Dart MCP
  server (`dart mcp-server`) in the user's global agent configuration; it
  needs explicit authorization and is not installed. This repository uses the
  skills-only route, which adds no MCP server.
- Installed copies are managed by the skills CLI (`vercel-labs/skills`).
  Canonical copies live in `.agents/skills/` (Codex, Cursor, Copilot, Gemini
  CLI and other universal agents); Claude Code reads relative symlinks in
  `.claude/skills/`; `skills-lock.json` pins each skill's commit and hash.
  Never edit upstream copies in place.
- Refresh with telemetry disabled, then review `git diff` before committing:

  ```sh
  DO_NOT_TRACK=1 DISABLE_TELEMETRY=1 npx -y skills@<version> update --project
  ```

  Install newly published upstream skills with
  `npx -y skills@<version> add flutter/agent-plugins --skill '*' -a universal -a claude-code --yes`.
- This project skill is not managed by the CLI. Keep its
  `.claude/skills/flutter-dependency-and-runtime-standards` symlink, and never
  let an upstream copy replace it.
- Verify that the active agent discovers the skills (every
  `.claude/skills/*/SKILL.md` resolves with a `name` equal to its directory),
  and record the installed revision below and in the upgrade report.

Installed: all 25 skills (10 `flutter-*`, 15 `dart-*`) from
`flutter/agent-plugins@ff6d472` (2026-11-18), installed 2026-12-11 with
`skills@1.10.1`. The installed files match the reviewed upstream exactly. Plugin
manifests at that revision: 1.0.7 for Claude Code, 1.0.8 for Codex.
