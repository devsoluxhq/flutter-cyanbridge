# CyanBridge for Flutter

[![pub package](https://img.shields.io/pub/v/flutter_cyanbridge.svg)](https://pub.dev/packages/flutter_cyanbridge)
[![pub points](https://img.shields.io/pub/points/flutter_cyanbridge)](https://pub.dev/packages/flutter_cyanbridge/score)
[![publisher](https://img.shields.io/pub/publisher/flutter_cyanbridge)](https://pub.dev/packages/flutter_cyanbridge)
[![license](https://img.shields.io/badge/license-MIT%20%2B%20vendor%20SDK%20terms-blue)](LICENSING.md)
[![platforms](https://img.shields.io/badge/platforms-Android%20%7C%20iOS-lightgrey)](#platform-support)

Control HeyCyan smart glasses from Flutter on Android and iOS.
`flutter_cyanbridge` wraps the vendor's HeyCyan Android SDK and QCSDK iOS
framework behind one typed Dart API. It covers discovery, connection, device
commands, capture, settings and Wi-Fi media download. Firmware updates and live
H264 preview are available behind explicit native safety gates.

> **Hardware status:** no glasses model has been physically validated with this
> package yet. The
> adapters target the HeyCyan/QCSDK protocol. Read
> [Smart glasses compatibility](#smart-glasses-compatibility) before relying on a
> specific model.

## Features

- **One typed API.** A single `CyanBridge` facade with immutable models, a sealed
  `BridgeEvent` hierarchy and `CyanBridgeException` errors with stable codes.
  Generated Pigeon bindings carry every platform call.
- **Discovery and connection.** Explicit permission requests, bounded scan and
  connect timeouts, and connection-state events. Your app decides when to
  reconnect.
- **Device control.** Versions, battery, time sync, photo and AI-photo capture,
  video and audio recording, media counts, a BLE thumbnail, volume, recording
  duration and angle, voice wakeup and wearing detection.
- **Media transfer.** Native code switches the glasses to transfer mode, joins
  their network (Wi-Fi Direct on Android, the QCSDK hotspot on iOS), validates
  the manifest and streams files into persistent app-private storage with
  progress events.
- **Gated maintenance.** Paired Wi-Fi OTA / BLE DFU firmware updates and passive
  H264 RTSP preview textures. Both require a host-bundled hardware validation
  profile, durable recovery journals and explicit operator acknowledgement. The
  package ships no approved profiles, so both are disabled by default.
- **Native build support.** Swift Package Manager and CocoaPods on iOS. AGP 9 and
  Kotlin 2.4 on Android, including Flutter's default Kotlin and DSL settings.

## Platform support

| Platform | Minimum | Support | Automated verification |
| --- | --- | --- | --- |
| Android | API 24 (Android 7.0) | Full vendor transport | Kotlin unit tests, lint, debug and release (R8) builds, emulator registration tests |
| iOS device | iOS 15.0, arm64 | Full vendor transport | Unsigned device build and link |
| iOS Simulator | iOS 15.0 | Builds; device APIs fail with `sdk_unavailable` | XCTest and integration tests |
| Web, macOS, Windows, Linux | — | Not supported | — |

Requires Flutter 3.50.3 or later (Dart 3.14.3 or later). Automated tests cover
plugin registration, platform contracts and safety gates. They do not exercise
physical glasses.

## Installation

```sh
flutter pub add flutter_cyanbridge
```

Or add it to `pubspec.yaml` yourself:

```yaml
dependencies:
  flutter_cyanbridge: ^1.0.0
```

Then complete the [host configuration](#host-configuration) for each platform you
ship.

## Quick start

Listen to events before starting any operation. Every `CyanBridge` instance in
one Flutter engine shares a single native session and event stream.

```dart
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_cyanbridge/flutter_cyanbridge.dart';

const bridge = CyanBridge();

StreamSubscription<BridgeEvent> listenToGlasses() =>
    bridge.events.listen((event) {
      switch (event) {
        case DeviceDiscovered(:final device):
          debugPrint('Found ${device.name ?? device.id} at ${device.rssi} dBm');
        case ConnectionChanged(:final state):
          debugPrint('Connection: ${state.name}');
        case BatteryChanged(:final battery):
          debugPrint('Battery: ${battery.percent}%');
        case BridgeFailure(:final error):
          debugPrint('Native failure ${error.code}: ${error.message}');
        default:
          break;
      }
    });

/// Returns false when the user still has to enable Bluetooth or grant
/// permissions. Show `bluetoothState` and `missingPermissions` in that case.
Future<bool> startDiscovery() async {
  final availability = await bridge.requestPermissions(mediaTransfer: true);
  if (!availability.ready) return false;
  await bridge.initialize();
  await bridge.startScan(timeout: const Duration(seconds: 15));
  return true;
}

/// Connects to a device the user picked from `DeviceDiscovered` events.
Future<void> connectAndCapture(GlassesDevice device) async {
  await bridge.stopScan();
  await bridge.connect(device.id);
  final info = await bridge.getDeviceInfo();
  final battery = await bridge.getBattery();
  debugPrint('Firmware ${info.firmware}, battery ${battery.percent}%');
  // The glasses acknowledge the capture; the file becomes available later.
  await bridge.takePhoto();
}
```

### Download media

A media transfer owns the device session until you close it. Always close it,
but do not let a close error hide the original failure: if the native side has
already ended the session (for example after `network_lost` or `disconnected`),
`close()` reports `invalid_transfer`.

```dart
Future<List<DownloadedMedia>> downloadAll() async {
  final transfer = await bridge.beginMediaTransfer();
  final downloaded = <DownloadedMedia>[];
  Object? failure;
  try {
    for (final name in transfer.files) {
      downloaded.add(await transfer.download(name));
    }
  } catch (error) {
    failure = error;
    rethrow;
  } finally {
    try {
      await transfer.close();
    } on CyanBridgeException {
      if (failure == null) rethrow;
    }
  }
  return downloaded;
}
```

`DownloadedMedia.path` points to persistent app-private storage that is excluded
from device backup. Downloads keep the device's bytes as they are, including raw
`.opus` recordings. The plugin never deletes media on the glasses or writes to
the phone gallery: playback, sharing, export and deletion belong to your app.
Follow per-file progress with `bridge.transferProgress`.

### Handle errors and clean up

Device failures throw `CyanBridgeException` with a stable `code`, a message and
optional details. Invalid arguments throw `ArgumentError`.

```dart
Future<GlassesBattery?> readBattery() async {
  try {
    return await bridge.getBattery();
  } on CyanBridgeException catch (error) {
    switch (error.code) {
      case 'busy':
        return null; // A command or transfer owns the session; retry later.
      case 'timeout':
        await bridge.disconnect(); // Reconnect before retrying.
        return null;
      default:
        rethrow; // Keep unknown codes visible.
    }
  }
}

Future<void> shutDown(StreamSubscription<BridgeEvent> subscription) async {
  try {
    await bridge.dispose();
  } finally {
    await subscription.cancel();
  }
}
```

- Commands have bounded timeouts. After a command timeout, reconnect before
  retrying.
- Wait for the `disconnected` connection state before connecting again.
- `getAvailability()` and `getPlatformVersion()` never prompt for permissions.
- The vendor SDK is a process-wide singleton: only one Flutter engine per
  process can own it (`bridge_in_use`).
- Avoid exhaustive switches that discard unknown codes. The
  [capability reference](doc/capabilities.md) lists the common ones.

## API overview

| Area | Methods |
| --- | --- |
| Setup | `getAvailability`, `requestPermissions`, `initialize`, `dispose`, `getPlatformVersion` |
| Discovery and connection | `startScan`, `stopScan`, `connect`, `disconnect`, `events`, `discoveredDevices`, `connectionStates` |
| Device information | `getDeviceInfo`, `getBattery`, `getMediaSummary`, `getDeviceMacAddress`, `syncTime` |
| Capture | `takePhoto`, `takeAiPhoto`, `startVideoRecording`, `stopVideoRecording`, `startAudioRecording`, `stopAudioRecording`, `getThumbnail` |
| Settings | `getVolume`, `setVolume`, `getVideoSettings`, `setVideoSettings`, `getAudioSettings`, `setAudioSettings`, `getVoiceWakeup`, `setVoiceWakeup`, `getWearingDetection`, `setWearingDetection` |
| Device modes | `findDevice`, `startSpeechRecognition`, `stopSpeechRecognition`, `startSpeaking`, `stopSpeaking`, `startTranslation`, `stopTranslation` |
| iOS-only controls | `getDeviceBluetoothEnabled`, `setDeviceBluetoothEnabled`, `sendVoiceHeartbeat`, `setAiSpeakMode` |
| Media transfer | `beginMediaTransfer`, `MediaTransfer.download`, `MediaTransfer.close`, `transferProgress` |
| Maintenance | `getValidationProfiles`, `prepareFirmwareUpdate`, `FirmwareUpdateSession`, `getRecoveryStatus`, `reconcileFirmwareUpdate`, `confirmFirmwareRecovery`, `beginPreview`, `CyanBridgePreview`, `confirmPreviewExit` |

Check `availability.commands` before calling platform-specific controls. Events
cover discovery, scan completion, connection, Bluetooth state, battery, media
counts, photo readiness, voice button (Android only), transfer progress,
maintenance state and asynchronous failures. `PhotoReady.image` carries image
bytes only when QCSDK supplies them on iOS. The plugin runs no speech, AI or
translation service: `takeAiPhoto()` and the device-mode commands only switch the
glasses' mode. See the [capability matrix](doc/capabilities.md) for
per-platform behavior.

## Host configuration

### Android

The plugin declares the Bluetooth, Wi-Fi Direct, network and version-scoped
location permissions it needs. Call `requestPermissions(mediaTransfer: true)`
from a foreground activity before transferring media. Older Android versions
also need Location services turned on for discovery. The user must enable
Bluetooth and Wi-Fi.

The glasses serve plain HTTP on a dynamic private address, so the host app must
allow that traffic in its network security policy. The example app ships a
`network_security_config.xml` with `cleartextTrafficPermitted="true"`; review
the scope for your app. The plugin never changes your cleartext policy or binds
the whole process to the device network. It opens transfer connections on the
matching Wi-Fi Direct network only, and rejects existing Wi-Fi Direct groups,
which their owner must close.

### iOS

Add usage descriptions to the host app's `Info.plist`:

```xml
<key>NSBluetoothAlwaysUsageDescription</key>
<string>Connect to your HeyCyan glasses.</string>
<key>NSLocalNetworkUsageDescription</key>
<string>Download media from your glasses over Wi-Fi.</string>
<key>NSAppTransportSecurity</key>
<dict><key>NSAllowsLocalNetworking</key><true/></dict>
```

Enable the **Hotspot Configuration** capability
(`com.apple.developer.networking.HotspotConfiguration`) in the host's signing
profile and entitlements. The plugin joins the hotspot with the SSID, password
and IP that QCSDK returns, using `joinOnce`, and removes only the configuration it
created. If the host app already configured that SSID, join the network before
starting a transfer and enable **Access WiFi Information**
(`com.apple.developer.networking.wifi-info`) so the plugin can verify the current
SSID. Firmware updates and live preview always require Access WiFi Information.
The example app includes both entitlements.

QCSDK ships only an iOS-device arm64 slice. Simulator builds compile and run, but
report `sdkAvailable: false`, empty `commands` and `mediaTransfer: false`, and
device operations fail with `sdk_unavailable`.

## Smart glasses compatibility

The candidate list comes from external HeyCyan associations. The native adapters
have no retail-model allowlist or model detection.

| Glasses / family | Evidence | Android | Physical iOS |
| --- | --- | --- | --- |
| HeyCyan W610 | Upstream Android owner report, including thumbnail failures | Untested candidate | Untested candidate; QCSDK compatibility unknown |
| Blackview BV100 | Retail listing names the HeyCyan app | Untested candidate | Untested candidate; QCSDK compatibility unknown |
| Anko / Kmart Camera Glasses, SKU 43700141 | Retail description names the HeyCyan app | Untested candidate | Untested candidate; QCSDK compatibility unknown |
| Other HeyCyan camera glasses / retail rebrands | Identify the exact unit and protocol first | Unknown | Unknown |

**Unsupported on both platforms:** Ray-Ban Meta / Meta Ray-Ban, EyeVue,
Meizu MYVU / Star Air, MoYoung / W620, TuneBuds and MemoMind / XGIMI. These
families use separate vendor protocols with no adapter here. Finding a device in
a Bluetooth scan, or seeing it pair with the HeyCyan app, does not establish
compatibility.

`availability.ready`, `availability.commands` and `availability.mediaTransfer`
describe the adapter, radios and permissions, not whether a model is accepted.
See the [compatibility matrix and sources](doc/smart-glasses-compatibility.md)
and the [physical acceptance checklist](doc/hardware-acceptance.md).

## Firmware updates and live preview

OTA/DFU and live preview are native, explicitly gated APIs. The package bundles
no approved hardware profiles, so both stay blocked for every device until your
app supplies a reviewed profile. A firmware update needs an exact recorded
physical unit, an approved image pair, a power policy and a demonstrated recovery
procedure. A preview needs validated external activation and exit. Progress of
100% is stage progress, not proof of a successful update. Read
[OTA and preview requirements](doc/ota-preview.md) before using these APIs.

## Example app

The [example](example/) is an Android/iOS bench app that exercises every
implemented API with capability-aware controls, settings readback, media
sessions, maintenance review and a local manual-validation report. Its
**Smart glasses compatibility** screen works offline, without permissions or a
connection, including on iOS Simulator.

```sh
cd example
flutter run
```

See [API coverage and bench workflow](doc/example-api-coverage.md).

## Documentation

- [Architecture](doc/architecture.md): ownership, data flow and failure behavior
- [Capabilities](doc/capabilities.md): per-platform behavior, limits and error codes
- [OTA and preview](doc/ota-preview.md): validation profiles and recovery
- [Hardware acceptance](doc/hardware-acceptance.md): physical test checklist
- [Development](doc/development.md): native builds and verification
- [API reference](https://pub.dev/documentation/flutter_cyanbridge/latest/)

## Contributing

Bug reports and pull requests are welcome in the
[issue tracker](https://github.com/devsoluxhq/flutter-cyanbridge/issues). Read
[CONTRIBUTING.md](CONTRIBUTING.md) for the local verification steps.

## Security

Report vulnerabilities privately as described in [SECURITY.md](SECURITY.md).

## License

CyanBridge source code and documentation are licensed under the
[MIT License](LICENSE). The bundled HeyCyan Android SDK and QCSDK iOS framework
are not MIT-licensed: DevSolux redistributes them with the vendor's written
permission, under the vendor's own terms. See [LICENSING.md](LICENSING.md) and
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Developed by [DevSolux](https://devsolux.com/).
