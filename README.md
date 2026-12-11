# flutter-cyanbridge

HeyCyan smart glasses control and media transfer for Flutter on Android and iOS.
The plugin uses the bundled HeyCyan Android AAR and QCSDK iOS framework, with a
typed Dart API and native lifecycle management.

- Package: `flutter_cyanbridge` · version `1.0.0`
- Native namespace: `com.devsolux.cyanbridge`
- Flutter `3.50.3` stable / Dart `3.14.3`, pinned in `.fvmrc`
- Android API 24+; iOS 15+ on a physical arm64 device

The vendor SDKs retain their own terms; see [LICENSING.md](LICENSING.md).

## Smart glasses compatibility

The implemented adapters target the HeyCyan/QCSDK protocol. **No glasses model
has been physically validated with this Flutter package on Android or iOS.**
Candidate means worth testing, not confirmed compatibility or feature support.
The candidate list is based on external HeyCyan associations; the native adapters
have no retail-model allowlist or model-detection API.

| Glasses / family | Evidence for candidate status | Android with this package | Physical iOS with this package |
| --- | --- | --- | --- |
| HeyCyan W610 | Upstream Android owner report, including thumbnail failures | Untested candidate | Untested candidate; QCSDK compatibility unknown |
| Blackview BV100 | Retail listing identifies the HeyCyan app | Untested candidate | Untested candidate; QCSDK compatibility unknown |
| Anko / Kmart Camera Glasses, SKU 43700141 | Retail description identifies the HeyCyan app | Untested candidate | Untested candidate; QCSDK compatibility unknown |
| Other HeyCyan camera glasses / retail rebrands | Exact unit/protocol must be identified first | Unknown | Unknown |

**Unsupported on both platforms:** Ray-Ban Meta / Meta Ray-Ban, EyeVue, Meizu MYVU / Star Air,
MoYoung / W620, TuneBuds and MemoMind / XGIMI. These separate vendor protocols
have no dedicated adapter here. A Bluetooth scan result or use of the HeyCyan app
does not establish compatibility. This list describes missing integrations;
it is not a native brand denylist.

`availability.ready`, `availability.commands` and `availability.mediaTransfer`
report adapter/radio/permission state, not model acceptance or maintenance approval.
Android media transfer needs the matching Wi-Fi Direct network; iOS needs the
QCSDK hotspot and signed host configuration. BLE capture alone does not validate
either media path.

**OTA/DFU and live preview are blocked by default for every candidate.** There
are zero approved hardware profiles. Basic capture or media validation does not
approve firmware updates or live preview; each operation needs its own reviewed
acceptance evidence under the existing native safety gates.

See the [detailed compatibility matrix and sources](doc/smart-glasses-compatibility.md),
[physical acceptance checklist](doc/hardware-acceptance.md) and
[OTA/preview requirements](doc/ota-preview.md).

## Use locally

```yaml
dependencies:
  flutter_cyanbridge:
    path: /absolute/path/to/flutter-cyanbridge
```

Subscribe before starting operations. Permission prompts and reconnection are explicit:

```dart
final bridge = const CyanBridge();
final subscription = bridge.events.listen((event) {
  // Update your UI from DeviceDiscovered, ConnectionChanged, BatteryChanged, etc.
});

try {
  final availability = await bridge.requestPermissions(mediaTransfer: true);
  if (!availability.ready) return; // Present the permission/Bluetooth state.
  await bridge.startScan();
  // Select a GlassesDevice.id from discoveredDevices; Android and iOS IDs differ.
  await bridge.connect(selectedDeviceId);
  final battery = await bridge.getBattery();
  await bridge.takePhoto(); // Acknowledgement; the file may become ready later.

  final transfer = await bridge.beginMediaTransfer();
  Object? failure;
  try {
    for (final name in transfer.files) {
      final file = await transfer.download(name);
      // file.path is persistent app-private storage; export/share in the host app.
    }
  } catch (error) {
    failure = error;
    rethrow;
  } finally {
    try {
      await transfer.close();
    } on CyanBridgeException {
      if (failure == null) rethrow; // Keep the original failure.
    }
  }
} finally {
  try {
    await bridge.dispose();
  } finally {
    await subscription.cancel();
  }
}
```

Always close a media session, but do not let a close error replace the original
failure: after native ends the session itself (for example on `network_lost` or
`disconnected`), `close()` reports `invalid_transfer`.

`getAvailability()` and the compatible `getPlatformVersion()` diagnostic do not
request permissions. Device failures throw `CyanBridgeException` with a stable
`code`, message and optional details. Invalid caller inputs throw `ArgumentError`.
A command/transfer conflict returns `busy`; commands have bounded timeouts. After
a command timeout, reconnect before retrying. Wait for the `disconnected` event
before connecting again. All facades within one engine share a session; the vendor
singleton can be owned by only one Flutter engine per process.

## Device API

Both physical platforms implement discovery, connect/disconnect, device versions,
battery, time synchronization, photo/AI-photo capture, video and audio start/stop,
media counts, a BLE thumbnail, volume, recording duration/angle, voice wakeup,
wearing detection, Wi-Fi media manifest/download/cancellation and disposal.
They also expose a diagnostic vendor MAC, find-device and recognition, playback
and translation device modes. The host owns speech services and phone audio routing.
QCSDK Bluetooth status/switch, one-shot voice heartbeat and AI speaking-state hints
are iOS-only; inspect `availability.commands` before using them.

Events include discovery, scan completion, connection, Bluetooth state, battery,
media/photo notifications, transfer progress and failures. The voice-button event
is Android-only; QCSDK does not expose an equivalent public callback.
`PhotoReady.image` carries optional read-only image bytes from the QCSDK callback;
Android emits a readiness-only event. A readiness event does not download a file.
Notification coverage differs by firmware. Android audio settings report `angle: null` because that SDK omits the
field; Android audio writes accept the default null/zero angle. `takeAiPhoto()` selects the glasses' capture mode;
the plugin runs no AI service. See [capabilities](doc/capabilities.md).
See the [physical acceptance checklist](doc/hardware-acceptance.md) before
validating a device or enabling maintenance operations.

Media downloads preserve device bytes, including raw `.opus` recordings. They do
not delete media on the glasses, modify the phone gallery, or guess an audio
container. The host owns playback, sharing, gallery export and deletion of its
local files.

## Host configuration

### Android

The library declares Bluetooth, Wi-Fi Direct, network and version-scoped discovery
permissions. Call `requestPermissions(mediaTransfer: true)` from a foreground
Flutter Activity before transferring. Older Android versions also require Location
services for discovery. Bluetooth and Wi-Fi must be enabled by the user.

The glasses serve plain HTTP on a dynamic private address. The host must allow
that traffic in its network security policy. The example includes a
`network_security_config.xml` with `cleartextTrafficPermitted="true"`; review the
scope for your app. The library does not override host cleartext policy or bind
the entire process to a network. It opens transfer connections on the matching
Wi-Fi Direct `Network`. Existing Wi-Fi Direct groups must be closed by their owner.

### iOS

Add meaningful descriptions to the host's `Info.plist`:

```xml
<key>NSBluetoothAlwaysUsageDescription</key>
<string>Connect to your HeyCyan glasses.</string>
<key>NSLocalNetworkUsageDescription</key>
<string>Download media from your glasses over Wi-Fi.</string>
<key>NSAppTransportSecurity</key>
<dict><key>NSAllowsLocalNetworking</key><true/></dict>
```

Enable the **Hotspot Configuration** capability in the host signing profile and
entitlements (`com.apple.developer.networking.HotspotConfiguration`). iOS may
present its network-join and local-network permission dialogs. The plugin uses
the SSID, password and IP returned by QCSDK, with `joinOnce`. It removes only the
configuration it created. If the host already configured the SSID, join that
network before starting transfer and enable **Access WiFi Information**
(`com.apple.developer.networking.wifi-info`) so the plugin can verify the current
SSID. **OTA/DFU and live preview always require Access WiFi Information**, including
when the plugin creates the hotspot configuration: maintenance verifies the exact
current SSID before continuing. The example includes both entitlements. Signing
and physical-device validation must confirm that they are granted to the host app.

Swift Package Manager and CocoaPods consumers are supported. The supplied QCSDK
contains only iOS-device arm64 code. Simulator builds work, but report
`sdkAvailable: false`, empty `commands` and `mediaTransfer: false`. Initialization,
scan/connect, device commands, media and maintenance execution fail with
`sdk_unavailable`. Diagnostics, profile/journal reads and safe no-op lifecycle
cleanup remain available. A genuine vendor simulator variant is needed for
simulator transport.

## Example and verification

```sh
flutter pub get
bash tool/generate_bindings.sh
flutter analyze --fatal-infos
flutter test
cd example
flutter test
flutter run
```

The example's **Smart glasses compatibility** app-bar action shows the offline
matrix and evidence sources on Android and iOS, including Simulator, without
permissions or a connection. It separates candidates and unknown rebrands from
unsupported families and the empty physically validated list; it grants no approvals.

The example covers all implemented APIs with capability-aware controls, settings
readback, media sessions, maintenance operator review and a local manual-validation
report. Follow [API coverage and bench workflow](doc/example-api-coverage.md). Its
app identifier is `com.devsolux.cyanbridge.example`. Manual reports cannot approve
hardware or clear recovery journals.
See [architecture](doc/architecture.md) for ownership and data flow, and
[development](doc/development.md) for native builds, generated-contract checks
and the [hardware acceptance checklist](doc/hardware-acceptance.md).

Android uses AGP `9.3.1`, Gradle `9.5.0`, Kotlin `2.4.20`, compile SDK 36 and
Java 17 bytecode. The example uses AGP's new DSL with built-in Kotlin; consumers
on Flutter's default `android.newDsl=false` and `android.builtInKotlin=false`
are verified separately. Flutter pins some transitive dependencies; newer
incompatible transitive versions are not forced into the project.

OTA/DFU and live H264 RTSP preview are available through native, explicitly gated
APIs. The plugin bundles no approved hardware profiles. Firmware updates require
an exact recorded physical unit, approved image pair, power policy and demonstrated
recovery; preview requires validated external activation and exit. See
[OTA/preview setup and acceptance requirements](doc/ota-preview.md). The example's
Firmware and live preview screen exercises preparation, explicit paired updates,
texture playback and interruption reconciliation.
