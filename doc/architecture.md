# Architecture

`flutter_cyanbridge` 1.0.0 exposes the HeyCyan Android SDK and device-only iOS
QCSDK through a typed Flutter API. Native adapters own Bluetooth, device networks,
media files, firmware sessions and preview decoding.

## Responsibilities and data flow

1. The host chooses a device, obtains consent, supplies UI/signing, and decides
   when to reconnect, capture, transfer, export or request maintenance.
2. [`CyanBridge`](../lib/flutter_cyanbridge.dart) validates caller inputs, converts
   typed models and exposes a shared event stream. It does not encode BLE packets
   or own process-wide network routing.
3. [`pigeons/cyan_bridge.dart`](../pigeons/cyan_bridge.dart) defines the internal
   platform contract. Generate Dart, Kotlin and Swift bindings together. The
   generated codecs are implementation details, not public APIs.
4. Each native adapter owns one Flutter engine session and claims the process-wide
   vendor singleton. One command, media transfer or maintenance operation owns
   the device session. Operation identities reject stale callbacks.
5. Android waits for vendor service discovery. iOS connects a CoreBluetooth
   peripheral and requires successful QCSDK registration before device commands.
6. Native media sessions enter transfer mode, obtain the actual device endpoint,
   establish the corresponding network, validate manifests and stream files.
   Completed files become host inputs; the host owns gallery export and deletion.

There is no backend, additional BLE stack, firmware scheduler or automatic
capture, pairing, reset or reconnect policy. Phone audio, speech processing,
translation services and application AI remain host responsibilities.

## Transport and failure behavior

Scan/connection preparation accepts bounded caller timeouts of 1–120 seconds.
Commands use 15 seconds, or 30 for a thumbnail. A timed-out command disconnects
because vendor response slots do not provide transaction identities. An obsolete
callback cannot release a newer operation. Command acknowledgement does not prove
physical capture, media completion or hardware acceptance.

Android uses the BLE-reported private IPv4 endpoint and matching Wi-Fi Direct
peer/network. It never substitutes the phone's group-owner address or binds the
host process to the device network. Existing host P2P groups are rejected.
Transfer close awaits device exit acknowledgement and bounded network cleanup;
cleanup failure is visible and network loss cancels the operation.

iOS uses QCSDK hotspot credentials/IP with temporary `joinOnce` configuration.
It does not overwrite host-owned configuration. Cleanup retains ownership until
a pending OS join callback completes, so cancellation cannot remove a later
session's network. URLSession is ephemeral, rejects redirects, bounds responses
and cancels pending tasks. The host supplies signing, entitlements and consent.

Both platforms verify downloaded bytes/content length and finalize files into
persistent app-private storage that is excluded from device backup (Android
`noBackupFilesDir`, iOS `Documents/cyanbridge` marked excluded from backup).
Failed transfers preserve completed files and remove temporary partials; Android
also sweeps partials a killed process left behind when the next transfer begins. Device bytes, including raw `.opus` recordings, are
retained without guessed container conversion.

Android volume fields follow the vendor's music/call/system min/max/current
ordering. Signed response bytes are normalized. Android's unreported audio angle
remains null; unsupported non-default writes fail explicitly.

## Firmware and preview authority

The plugin ships no approved hardware profiles. The signed host bundle contains
reviewed records for exact physical units, platform SDK hashes and hardware/
firmware values. Native code checks feature evidence references, expiry, fresh
versions, artifact hashes/sizes, power and operation ownership. The host remains
responsible for verifying authenticity and conducting physical acceptance.

Paired updates stage approved artifacts privately and require explicit start.
Wi-Fi OTA precedes BLE DFU, with intermediate readback before DFU and fresh target
readback on both chips before completion. Atomic journals retain interruptions;
there is no blind replay, unconditional force-clear or unverified mid-flash abort.

Passive preview sends no guessed activation command. Android uses Media3 and
network-bound sockets; iOS uses restricted H264 RTSP/TCP, RFC 6184 assembly and
VideoToolbox textures. The host performs validated external entry/exit. Local
teardown does not establish external idle: a durable journal remains until the
separate acknowledgement and fresh identity/version checks succeed.

See [OTA/preview](ota-preview.md), [capabilities](capabilities.md),
[host setup](../README.md#host-configuration) and
[physical acceptance](hardware-acceptance.md) for the full contracts. Automated
tests and builds do not establish physical-device behavior. QCSDK has no Simulator
variant; Simulator transport returns explicit `sdk_unavailable`.
