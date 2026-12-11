# Contributing

Thank you for helping improve CyanBridge. Bug reports, documentation fixes and
focused pull requests are welcome.

## Before you start

- Open an [issue](https://github.com/devsoluxhq/flutter-cyanbridge/issues) for
  larger changes so the approach can be agreed first.
- Use Flutter 3.50.3 stable (Dart 3.14.3), as pinned in `.fvmrc`.
- Read [architecture](doc/architecture.md) and [capabilities](doc/capabilities.md)
  before changing device behavior, and [OTA/preview](doc/ota-preview.md) before
  touching maintenance code.

## Ground rules

- `lib/` owns the public Dart API and `pigeons/cyan_bridge.dart` the internal
  platform contract. Regenerate all three bindings together with
  `bash tool/generate_bindings.sh`.
- Kotlin and Swift own vendor SDK sessions, permissions, Bluetooth and Wi-Fi.
  Do not add a second Bluetooth stack in Dart.
- Never modify, replace or relicense the bundled vendor binaries. Check them with
  `python3 tool/verify_vendor_sdks.py`.
- Do not claim hardware compatibility or approve maintenance profiles without
  physical evidence collected with [hardware-acceptance.md](doc/hardware-acceptance.md).
- Keep pull requests to one concern and update the docs and changelog when
  behavior changes.

## Verify locally

Run the checks from [doc/development.md](doc/development.md) before opening a pull
request. The core set is:

```sh
flutter pub get
dart format --output=none --set-exit-if-changed lib test pigeons example/lib example/test example/integration_test
bash tool/generate_bindings.sh
python3 tool/verify_vendor_sdks.py
python3 tool/check_package.py
flutter analyze --fatal-infos --fatal-warnings
flutter test
(cd example && flutter analyze --fatal-infos --fatal-warnings && flutter test)
```

For native changes also run the Android unit tests and lint, the iOS XCTest suite,
the example builds and the integration tests described there. GitHub Actions runs
the same checks on pull requests.

## Security issues

Report vulnerabilities privately; see [SECURITY.md](SECURITY.md).
