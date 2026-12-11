## 1.0.0

Initial stable release.

### Features

- Typed Android/iOS API for HeyCyan smart glasses, backed by the bundled HeyCyan
  Android SDK and QCSDK iOS framework through generated Pigeon bindings.
- Explicit permissions, discovery, connection, SDK lifecycle and one shared
  event stream per Flutter engine.
- Device information, battery, time, photo/AI-photo capture, video and audio
  recording, BLE thumbnails, media counts, volume, recording settings with
  readback, voice wakeup and wearing detection.
- Diagnostic vendor MAC, find-device and recognition/playback/translation modes;
  capability-aware iOS Bluetooth switch, voice heartbeat and speaking hints.
- Native Wi-Fi media sessions (Wi-Fi Direct on Android, QCSDK hotspot on iOS)
  with validated manifests, streamed downloads, progress, cancellation and
  persistent app-private files excluded from backup.
- Paired Wi-Fi OTA/BLE DFU with explicit start, artifact staging, power checks,
  durable recovery journals and fresh two-chip version verification.
- Passive H264 RTSP/TCP preview textures with decoded-frame readiness and
  separate acknowledgement of validated external exit.
- Retryable `busy` and rejected starts, bounded timeouts, and stable
  `CyanBridgeException` codes; unknown native events surface as
  `BridgeFailure(invalid_response)`.
- Android/iOS example app with API controls, settings readback, an offline
  compatibility matrix, manual physical-validation reports and explicit
  maintenance review.

### Platforms and requirements

- Flutter 3.50.3+ / Dart 3.14.3+.
- Android API 24+, compile SDK 36, Java 17 bytecode; builds with AGP 9.3.1,
  Gradle 9.5.0 and Kotlin 2.4.20, under both the new AGP DSL with built-in Kotlin
  and Flutter's default settings.
- iOS 15.0+ on physical arm64 devices, through Swift Package Manager or
  CocoaPods.

### Known limitations

- No glasses model has been physically validated with this package. W610,
  BV100 and the Anko/Kmart SKU 43700141 are untested candidates.
- OTA/DFU and live preview stay blocked until the host app bundles a reviewed
  hardware validation profile; this package ships none.
- QCSDK has no Simulator slice: on iOS Simulator, device operations fail with
  `sdk_unavailable`.
- The Android voice-button event has no iOS equivalent; the iOS Bluetooth switch,
  voice heartbeat and speaking hints are unsupported on Android. Android audio
  settings report no angle.
- Operations require the foreground Flutter engine; background execution and
  automatic reconnection are not provided.

### Licensing

- CyanBridge source and documentation are MIT-licensed. The bundled vendor SDKs
  are redistributed with the vendor's written permission and remain under the
  vendor's terms.
