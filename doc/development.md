# Development and verification

Use Flutter 3.50.3 / Dart 3.14.3. Regenerate every Pigeon binding together:

```sh
flutter pub get
bash tool/generate_bindings.sh
dart format --output=none --set-exit-if-changed lib test pigeons example/lib example/test example/integration_test
flutter analyze --fatal-infos
flutter test
python3 tool/verify_vendor_sdks.py
python3 tool/check_package.py
python3 -B tool/test_check_package.py
cd example
flutter analyze --fatal-infos
flutter test
flutter build apk --debug
flutter build apk --debug -P android.newDsl=false -P android.builtInKotlin=false
flutter build apk --release
cd android
./gradlew :flutter_cyanbridge:testDebugUnitTest :flutter_cyanbridge:lintDebug
```

Choose Flutter's compatible JDK; the local verification used Android Studio's JBR.
Flutter 3.50 requires AGP 9.1.1+, Gradle 9.3.1+ and, when applied, KGP 2.4.10+;
it warns below AGP 9.3.1, Gradle 9.5.0 and KGP 2.4.20 and does not support AGP 10.
The example enables `android.newDsl=true` with built-in Kotlin. Flutter's app
template still defaults to `android.newDsl=false` and `android.builtInKotlin=false`,
where Flutter applies the Kotlin Android plugin to this plugin, so keep that
configuration building with the `-P` overrides above. The plugin and example
declare a Kotlin JVM target of 17 to match Java 17 bytecode under either setting.
Do not add the separate Kotlin Android plugin alongside built-in Kotlin. The
Gradle wrapper scripts and jar are Flutter's own, and CI validates the jar against
Gradle's published checksums. Change only `distributionUrl` and its
`distributionSha256Sum`, taken from the distribution's published `.sha256` file.
LocalBroadcastManager deprecation warnings come from the vendor callback transport;
replace it only when a vendor SDK offers another transport.

On macOS, verify both iOS build variants:

```sh
cd example
flutter build ios --simulator --debug
flutter build ios --debug --no-codesign
cd ios
xcodebuild -workspace Runner.xcworkspace -scheme Runner -configuration Debug \
  -destination 'platform=iOS Simulator,id=<simulator-id>' \
  -parallel-testing-enabled NO -only-testing:RunnerTests \
  -collect-test-diagnostics never \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO test
```

For direct unsigned device linking, use `-sdk iphoneos -destination
'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build` with
`xcodebuild`. An unsigned build verifies compilation/linking, not entitlements or
installation on physical hardware.

Run real registration integration tests against a running target:

```sh
cd example
flutter test integration_test -d <device-id>
```

Run the whole directory so CI and local verification include both native/default
safety checks and the offline compatibility route. Widget tests additionally
check the matrix against the compatibility docs, denied/pending setup, recovery events
during navigation, semantic headings and narrow-screen/large-text layout. These
checks validate the app, not physical glasses or maintenance approval evidence.

Keep both Swift Package Manager and CocoaPods working. From the repository root,
run `bash tool/check_cocoapods_consumer.sh` on macOS. It creates a temporary path
consumer using the installed Flutter SDK's Podfile template, disables SPM only in
that consumer, and verifies unsigned device and Simulator builds. Successful
consumers are removed; failed consumers are retained at the printed path. The main
example and global Flutter configuration are untouched. Do not manufacture a
simulator QCSDK slice.

The example imports `package:material_ui`; Flutter 3.50 deprecates the in-framework
`package:flutter/material.dart` library. The plugin library depends only on
`widgets.dart` and `services.dart`.

Run Flutter commands serially in one checkout, including analysis/pub operations,
integration tests and normal builds: these regenerate shared plugin registration
and build configuration. After integration testing, a normal build restores
`FLUTTER_TARGET=lib/main.dart`. The XCTest command disables only post-test diagnostic
collection, which previously stalled locally; it does not disable tests.

CI checks package/example/native version consistency and local file targets in
inline Markdown links, including negative fixtures for these checks. It also checks generated
bindings, strict root/example analysis, unit/widget/native
tests, SDK hashes, package dry-run validation, Android debug (built-in Kotlin and
Flutter's default Kotlin/DSL flags)/release and iOS
SPM/CocoaPods device/Simulator builds. Native registration/default-gate integration
runs on both iOS Simulator and an isolated Android API-36 emulator. Android boot
and SDK installation are bounded, and cleanup stops only that job's emulator.
Physical checks use [hardware-acceptance.md](hardware-acceptance.md), separately
from automated results.
`flutter pub publish --dry-run` validates packaging only. Publication, the
`devsolux.com` verified publisher and GitHub releases follow
[flutter-release-and-publishing](../.agents/skills/flutter-release-and-publishing/SKILL.md).
