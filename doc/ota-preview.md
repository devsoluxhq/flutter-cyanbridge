# Firmware updates and passive live preview

The plugin provides paired Wi-Fi OTA/BLE DFU using the HeyCyan vendor SDKs. It
ships **no approved hardware profiles**. Native adapters reject these operations
with `hardware_validation_required` until the host bundles reviewed acceptance
records for the actual physical device, SDK, hardware and firmware pair.

## Authority and validation records

The host owns firmware sourcing, vendor authenticity verification, compatibility
approval, acceptance testing and operator consent. Dart supplies a profile ID and
absolute local file paths; it cannot approve a profile or bypass native checks.
The signed host application bundle is the trust boundary. iOS maintenance requires
both Hotspot Configuration and Access WiFi Information entitlements: a successful
configuration callback is followed by a fresh check of the actual hotspot SSID. These checks protect
against accidental misuse by callers; they do not protect against a malicious
host that edits its own signed application or invokes the vendor SDK directly.

Bundle `cyanbridge-validation.json` in Android's app `src/main/assets/` and in the
iOS application's Copy Bundle Resources. Do not put it in Flutter assets only.
The format is [hardware-validation.schema.json](hardware-validation.schema.json).
The empty platform examples in `validation/` deliberately authorize nothing.
Never replace evidence fields with invented acceptance claims. Each evidence
value identifies a reviewed report in the host's controlled acceptance records;
a nonempty reference is checked by code, but the plugin cannot verify that an
operator actually conducted a physical experiment.

Each profile requires an ID, model, expiry, validation evidence, physical
`deviceIds`, and exact `device` values: `hardware`, `firmware`, `wifiHardware`,
`wifiFirmware`. Android device IDs are scanned BLE MAC addresses; iOS IDs are
CoreBluetooth peripheral UUIDs. Versions alone cannot prove the product SKU, so
this initial implementation permits only recorded physical units. A new unit,
new firmware, changed SDK or expired record needs reviewed acceptance evidence.
The profile's model is a report label; the SDK does not independently attest it.

The root pins the platform and supplied SDK SHA-256:

- Android AAR: `10b88d83b21a97235e264751362605ce94d3d686395f98cd47a9964aff48f8c3`
- iOS QCSDK: `a6b8b9f8158d38de1fe26e8fbd153a6bb6cd6f780d8a2a5903f2cc695b9696a6`

Firmware records additionally pin both artifact SHA-256 hashes, byte sizes,
expected `targetWifi`/`targetBle`, a minimum battery percentage, charging policy,
and recovery, compatibility, authenticity and protocol evidence. iOS also pins
`dfuBandType`: 0 is two-bank, 1 is one-bank, as defined by QCSDK. The plugin checks
bank state and never switches bank modes automatically. The approved digest in
the signed bundle pins the approved artifact; a downloaded file's self-reported
hash alone is not authenticity evidence. BLE images are limited to 12,288,000
bytes by Android's actual vendor implementation; SWU images are capped at 512 MiB.
Both target version labels must differ from their corresponding base labels.
Same-version reflashing is unsupported because these SDK readbacks cannot
distinguish the original pair, intermediate pair and fully updated pair.

## Firmware flow

```dart
const bridge = CyanBridge();
final events = bridge.events.listen((event) {
  if (event is MaintenanceChanged) {
    print('${event.status.phase}: ${event.status.progress}');
  }
});
try {
  // Permissions and connection must already be established.
  final update = await bridge.prepareFirmwareUpdate(
    profileId: approvedProfileId,
    wifiPath: approvedLocalSwuPath,
    blePath: approvedLocalBinPath,
  );
  // Present the exact approved update to the operator before this explicit call.
  final result = await update.start();
  if (result.phase != 'completed') {
    throw StateError('Paired firmware completion was not verified.');
  }
} finally {
  await events.cancel();
}
```

Preparation holds the exclusive native session, reads fresh versions and power,
and copies both approved images into app-private storage while verifying length
and SHA-256. It does not flash. A prepared session expires after 120 seconds.
`update.cancel()` is safe before flashing begins. Starting rechecks versions,
power and profile expiry; it authorizes the paired operation, Wi-Fi first and BLE
second. The phone serves only the staged SWU at one random path, on the verified
local device-network address, to the BLE-reported private peer. There is no public
file server, directory listing, redirect, Internet catalog fetch or process-wide
network binding. Whole-file GET is supported; HTTP ranges are explicitly rejected.
Hardware acceptance must confirm that the device uses this request contract.

Wi-Fi OTA must report success. Routing is then torn down, BLE reconnects to the
same device, and fresh versions must show the target Wi-Fi image and original BLE
image before DFU begins. Android reuses the actual `DfuHandle` adapter. iOS calls
QCSDK's DFU start, parameters, 1 KiB packets with verified serial acknowledgements,
file verification and finalization. Fresh reconnect/readback must show **both**
exact target versions before `completed`. Progress 100% is never success.

The adapter owns only these bounded verification reconnects. The host retains
ordinary reconnect policy. Both platforms require foreground operation; Android
holds a bounded partial wake lock and temporarily keeps the Activity screen on;
iOS temporarily disables idle sleep. Previous screen/idle settings are restored. App
backgrounding, engine/activity loss, network loss or an unsafe-stage error ends
local ownership and retains a recovery journal. These measures cannot guarantee
power or prevent OS termination.

Every stage has a deadline. While a flash stage reports new progress, the plugin
re-arms that stage's deadline as an inactivity limit (Wi-Fi 300 s, Android BLE
180 s; iOS BLE also requires each 1 KiB packet acknowledgement within 15 s), the
590 s overall deadline and, on Android, the wake lock. A slow but healthy flash of
a large validated image is therefore not aborted mid-write by a fixed budget, while
a stalled flash still fails and keeps its recovery journal.

No verified mid-flash abort exists in the supplied Android SDK. Cancellation after
entering OTA fails with `cancellation_unsafe`. Disconnecting, killing the app or
losing permissions is an interruption, not a safe cancellation. Cleanup never
uses DFU finalization as an abort or sends guessed reset/restart/exit commands.

## Interruption and recovery

Native atomic journals are persisted before device transitions, excluded from
backup, and survive engine/app restarts. A pending journal blocks commands, media
and preview; connection to a device is allowed for recovery. Read it with
`getRecoveryStatus()`, reconnect the **same** device, then call
`reconcileFirmwareUpdate()`. This reads fresh versions and accepts only the exact
original pair or complete target pair. An unsafe interrupted original pair remains
locked with `recovery_confirmation_required`: versions alone do not prove flashing
stopped. Perform the profile's validated recovery procedure and independently
observe the device settled, then call `confirmFirmwareRecovery(journal.id)` as an
explicit operator acknowledgement. Native identity/profile/version checks run
again. This acknowledgement does not independently observe idle. A safe preflight
journal or complete target pair can reconcile without it. Nothing replays a flash. A partial pair,
unknown versions, mismatched identity, invalid journal or expired profile remains
blocked for the documented vendor recovery procedure. Keep staged artifacts and
the journal for diagnosis. The API deliberately has no unconditional force-clear.
An unreadable journal requires host-maintainer intervention after independently
verified hardware recovery; deleting a journal is not device recovery.

## Preview flow and limits

A preview record additionally requires `activation: "external"`, `codec: "H264"`,
`transport: "tcp"`, one validated RTSP path/port, and activation, external-exit and
network evidence. iOS also requires the exact validated `ssid`; its credentials
are supplied at runtime and must not be committed or logged.

```dart
// Perform the recorded external activation procedure first.
final preview = await bridge.beginPreview(
  profileId: approvedPreviewProfileId,
  ssid: validatedSsid,       // iOS; Android uses matching Wi-Fi Direct discovery.
  password: hotspotPassword,
);
Object? failure;
try {
  // Place CyanBridgePreview(session: preview) in a bounded layout. Complete
  // `stopped` when the operator stops, or with a BridgeFailure's error when
  // native ends the session.
  await stopped;
} catch (error) {
  failure = error;
  rethrow;
} finally {
  try {
    await preview.close();
  } on CyanBridgeException {
    if (failure == null) rethrow; // Keep the original failure.
  }
}
// Perform the recorded external exit procedure, reconnect if necessary, then:
await bridge.confirmPreviewExit(preview.id);
```

Native background, network, decode or stall failures end the session themselves,
report the original code as a `BridgeFailure` and then a `MaintenanceChanged` with
`preview_external_exit_required`. A later `close()` reports `invalid_preview`; do
not let it replace the original failure. The exit journal remains either way.

Android uses Media3 1.11.1, a SurfaceProducer texture and sockets pinned to the
verified device network, IP and port. iOS uses Network.framework RTSP/1.0 over
interleaved TCP, RFC 6184 single-NAL/STAP-A/FU-A assembly and VideoToolbox decoding
into a Flutter texture. This restricted iOS player supports one H264 video track,
no audio, authentication, UDP fallback, arbitrary redirects or HEVC. Protocol
buffers, frame dimensions and inactivity are bounded. Packet loss discards
incomplete units and waits for an IDR. Pixels never cross Pigeon.

Both implementations return a session only after a decoded frame, stop on
background/network/decode/stall failures, and release local playback resources.
Android opens only network-bound sockets to the pinned peer/port, with a 15-second
TCP connect deadline. iOS validates the RTSP Session header and sends keepalives
at half the advertised timeout, capped at 20 seconds; malformed negotiation fails
closed. This does not alter the decoded-frame deadline or hardware approval rules.
Local RTSP teardown does not prove the glasses returned to idle. The journal
continues to require the validated external exit procedure and explicit operator
acknowledgement. `confirmPreviewExit` checks fresh identity/base versions; its
result states that idle was **not independently observed**. Do not interpret this
as an automatic device-mode detector. No guessed BLE activation/exit opcode is
exposed: 0x08 is audio recording, 0x0A factory reset and 0x0E restart in the SDK.

Preview is a passive experimental flow. It does not establish a
universal activation contract or verified endpoint for either platform. No lab
candidate IP, port, path or password is silently used by this plugin.

## Physical acceptance required before bundling a record

For each platform, physical unit, SDK and firmware combination, the host's report
must establish:

1. Actual model/SKU, chip hardware/base versions, physical identity, phone/OS,
   vendor SDK hash, approved target pair, original download provenance and vendor
   signature or other independently trusted authenticity evidence.
2. A demonstrated recovery procedure on recoverable hardware, including whether
   rollback is possible, required tools/cables, bank layout and responsibility for
   a failed/partial update. Do not infer recoverability from a successful update.
3. Vendor-approved power/charging thresholds and measured preflight behavior.
   A conservative 50% starting threshold is a recommendation to evaluate, not a
   vendor guarantee; the approved profile controls the actual gate.
4. Wi-Fi request format, peer/interface/SSID selection, OTA callbacks, stage order,
   DFU packet size/serial/checksum/CRC/finalization, reconnect behavior and both
   target-version readbacks. Test repeated requests and delayed/stale callbacks.
5. On designated recoverable bench units only: interruption at each stage, power
   and network loss, app background/termination, permission revocation, process
   restart, partial pair detection and the actual recovery procedure. Preserve
   logs without passwords or firmware URLs. Production units are not test fixtures.
6. Preview's demonstrated external enter/exit, exact endpoint, H264 SDP and TCP
   packetization, first decoded frame, loss/IDR recovery, orientation, sustained
   decoding/thermal behavior, sleep/background/disconnect cleanup and subsequent
   normal device operations. Test both iOS network consent/entitlement behavior
   and Android Wi-Fi Direct ownership conflicts.

Physical acceptance is required before enabling updates or preview.
Simulator tests cannot validate QCSDK transport: the supplied iOS framework is
physical-device arm64 only and returns explicit `sdk_unavailable` in Simulator.
The default empty records intentionally keep flashing and preview gated.

## Firmware sourcing and protocol references

Use the vendor's authenticated, model-specific release channel and independently
verify the approved firmware pair. The bundled vendor SDKs are supplied binaries,
not a claimed latest vendor release.

Media3 1.11.1 was verified against the [official AndroidX release notes](https://developer.android.com/jetpack/androidx/releases/media3).
Its [RTSP documentation](https://developer.android.com/media/media3/exoplayer/rtsp)
describes TCP and custom socket factories. The iOS protocol implementation follows
[RFC 2326](https://www.rfc-editor.org/rfc/rfc2326) and
[RFC 6184](https://www.rfc-editor.org/rfc/rfc6184). Apple documents the temporary
hotspot lifetime in [NEHotspotConfiguration.joinOnce](https://developer.apple.com/documentation/networkextension/nehotspotconfiguration/joinonce).

Source changes do not roll back device firmware. Recovery must follow the approved
unit-specific procedure. Vendor redistribution terms continue to apply.
