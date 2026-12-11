## Unreleased

- Requires Flutter 3.50.3 / Dart 3.14.3 (`sdk: ^3.14.3`, `flutter: '>=3.50.3'`);
  `.fvmrc` pins Flutter 3.50.3.
- Android builds with AGP 9.3.1, Gradle 9.5.0 and Kotlin 2.4.20, as Flutter 3.50
  requires AGP 9.1.1+ and Gradle 9.3.1+.
- The plugin declares a Kotlin JVM target of 17, so apps on Flutter's default
  `android.builtInKotlin=false` compile it with Java 17 bytecode.
- The example enables AGP's new DSL and migrates from the deprecated
  `package:flutter/material.dart` to `package:material_ui`.
- Platform bindings are regenerated with Pigeon 30.0.4; the API is unchanged.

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
