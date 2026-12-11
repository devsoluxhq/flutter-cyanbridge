## Unreleased

- CyanBridge source and documentation are now licensed under MIT instead of
  Apache-2.0. The bundled HeyCyan Android SDK and QCSDK keep their own terms.
- Requires Flutter 3.50.3 / Dart 3.14.3 (`sdk: ^3.14.3`, `flutter: '>=3.50.3'`);
  `.fvmrc` pins Flutter 3.50.3.
- Android builds with AGP 9.3.1, Gradle 9.5.0 and Kotlin 2.4.20, as Flutter 3.50
  requires AGP 9.1.1+ and Gradle 9.3.1+.
- The plugin declares a Kotlin JVM target of 17, so apps on Flutter's default
  `android.builtInKotlin=false` compile it with Java 17 bytecode.
- The example enables AGP's new DSL and migrates from the deprecated
  `package:flutter/material.dart` to `package:material_ui`.
- Platform bindings are regenerated with Pigeon 30.0.4; the API is unchanged.

### Fixes

- Android no longer crashes on API 24-32: `WifiP2pManager.Channel.close()`,
  `IpPrefix(InetAddress, int)` and `NetworkRequest.Builder.clearCapabilities()`
  are replaced or guarded, and plugin lint runs in CI.
- Android 12/12L can grant media permissions: the plugin declares and requests
  `ACCESS_COARSE_LOCATION` with `ACCESS_FINE_LOCATION`.
- Android mode commands and transfer exit are acknowledged by the echoed mode.
  The supplied SDK parses no status for stop-video, find-device, speaking,
  stop-translation or transfer exit, so these no longer always fail, and ending a
  transfer no longer disconnects Bluetooth.
- Android recording-setting writes are confirmed by a readback.
- Android ignores the SDK's malformed `p2pIp`, rejects ambiguous Wi-Fi Direct
  peers, bypasses proxies for device URLs, stores media in no-backup storage and
  sweeps partial downloads left by a killed process.
- OTA flash stages re-arm their inactivity, overall and (Android) wake-lock
  deadlines while progress advances, so a slow healthy flash is not aborted.
- iOS re-checks the glasses network before the manifest and each download,
  bypasses proxies, returns a retryable `busy` without disconnecting, clears
  stale peripherals after a Bluetooth reset, and no longer leaks early-ending
  previews or emits duplicate disconnect events.
- Device IPv4 endpoints must be canonical on both platforms.
- `FirmwareUpdateSession.start()` can be retried after a rejected start such as
  `busy`; malformed prepare/preview replies release the native session.
- `startScan`/`connect` report invalid arguments through their Future; blank
  recovery, preview-exit and profile IDs throw `ArgumentError`; unknown native
  events become `BridgeFailure(invalid_response)`.

### Supply chain

- Vendor integrity verification covers every bundled Android file, including
  the POM, and runs first in both CI jobs.
- CI validates the Gradle wrapper jar, the wrapper pins `distributionSha256Sum`,
  the example resolves with `--enforce-lockfile`, and Dependabot tracks Gradle
  dependencies outside the Flutter-managed AGP/Kotlin/wrapper range.
- Publishing and git ignore signing material; `make github-push` no longer
  deletes another process's git lock.

## 1.0.0

Initial release.

- Typed Android/iOS HeyCyan API backed by the bundled Android SDK and QCSDK.
- Explicit permissions, discovery, connection, SDK lifecycle and shared events.
- Device information, battery, time, capture, recording, thumbnails, media counts,
  volume, recording settings, voice wakeup and wearing detection.
- Diagnostic MAC, find-device and recognition/playback/translation modes;
  capability-aware iOS Bluetooth controls, voice heartbeat and speaking hints.
- Native Wi-Fi media sessions with validated manifests, streamed downloads,
  cancellation, bounded operations and persistent app-private files.
- Paired Wi-Fi OTA/BLE DFU with explicit start, artifact staging, power checks,
  durable recovery journals and fresh two-chip version verification.
- Passive H264 RTSP/TCP preview textures with decoded-frame readiness and
  separate acknowledgement of validated external exit.
- Native acceptance gates for exact physical units and versions; no approved
  profiles supplied. iOS Simulator reports vendor transport unavailable.
- Android/iOS example with API controls, settings readback, compatibility matrix,
  manual physical-validation reports and explicit maintenance review.
- Swift Package Manager and CocoaPods support, generated platform bindings,
  regression coverage and Android/iOS CI.
