# Flutter CyanBridge

## Project

- Flutter Android/iOS HeyCyan plugin: `flutter_cyanbridge`, version `1.0.0`.
- Native namespace: `com.devsolux.cyanbridge`; example: `com.devsolux.cyanbridge.example`.
- Flutter `3.50.3` stable / Dart `3.14.3`, pinned in `.fvmrc`.
- SDK, dependency, Gradle and agent-skill upgrades follow
  [flutter-dependency-and-runtime-standards](.agents/skills/flutter-dependency-and-runtime-standards/SKILL.md).
- Releases, pub.dev publishing under the `devsolux.com` verified publisher, tags
  and GitHub releases follow
  [flutter-release-and-publishing](.agents/skills/flutter-release-and-publishing/SKILL.md).
- Official Flutter/Dart agent skills from `flutter/agent-plugins` live in
  `.agents/skills/`, are linked into `.claude/skills/` and are pinned in
  `skills-lock.json`. Refresh them with the skills CLI; never edit them in place.
- Read `doc/architecture.md`, `doc/capabilities.md` and `doc/ota-preview.md` before device changes.

## Boundaries

`lib/` owns the typed public API; `pigeons/cyan_bridge.dart` owns the internal
platform contract. Regenerate all three bindings together with
`bash tool/generate_bindings.sh`, which also normalizes Dart formatting. Kotlin and Swift own
vendor SDK sessions, permissions, BLE and Wi-Fi/file transfer. Do not implement a
second BLE stack in Dart. One process-wide vendor singleton has one engine owner;
one command or transfer owns the active device session.

Vendor binaries and notices retain their upstream terms; never relicense them.
Verify bundled SDKs with `python3 tool/verify_vendor_sdks.py`.

Keep app AI, billing, automation and other-device integrations outside this
HeyCyan transport plugin. Host applications own
UI, signing, permission prompts, reconnect policy, gallery export and media deletion.
Do not bind the entire process to the device network, infer IP from group-owner
address, guess a Wi-Fi password, silently reset devices, or return fake SDK success.
The iOS vendor binary has no simulator variant; preserve explicit capability errors.

## Verification

Run format, strict analysis, Dart/example tests, generated-binding and vendor hash
checks. For native changes run native tests and consuming example builds. Verify
Android release/R8, iOS device linking and Simulator behavior. Keep CocoaPods and
Swift Package Manager consumers working. Physical acceptance is separate; never
claim hardware validation without a connected device. Update capabilities and
host configuration when behavior changes.

Preserve unrelated work. Do not commit, push, publish, deploy or change production
state without explicit authorization. Never install Python packages into the base
Conda environment.

Maintenance owns the same exclusive native session as commands/media. Host-signed
validation profiles pin actual accepted physical units; do not add fake approvals.
Keep interrupted-update and external-preview-exit journals until fresh reconciliation.
Never treat 100% progress, local teardown or callback detachment as hardware success.

## Git

Work on `main` only; do not create or keep other local or remote branches.
When committing is authorized, split work into logical commits (one concern
each, generated files with their source) and push `main` only when authorized.
