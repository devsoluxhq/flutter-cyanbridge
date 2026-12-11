# Capabilities in 1.0.0

This matrix describes implemented adapters, not hardware acceptance. Every device
operation still needs testing against the target glasses model and firmware.
See the [smart glasses compatibility matrix](smart-glasses-compatibility.md) for
untested HeyCyan candidates, the empty validated-model list and unsupported devices.

| Capability | Android | Physical iOS | iOS Simulator |
| --- | --- | --- | --- |
| Platform diagnostic | Yes | Yes | Yes |
| Capability / permission query | Yes | Yes | Returns `sdkAvailable: false`, empty `commands`, `mediaTransfer: false` |
| Explicit permission request | Activity runtime permissions | CoreBluetooth authorization | Reports unavailable |
| Initialize / scan / connect | HeyCyan SDK BLE | CoreBluetooth + QCSDK registration | `sdk_unavailable` |
| Stop scan / disconnect / dispose | Native cleanup | Native cleanup | Safe no-op |
| Versions / battery / clock / media counts | Yes | Yes | `sdk_unavailable` |
| Photo / AI photo / video / audio controls | Yes | Yes | `sdk_unavailable` |
| BLE thumbnail | Vendor latest-thumbnail callback | QCSDK media index 0 | `sdk_unavailable` |
| Volume / recording settings | Yes | Yes | `sdk_unavailable` |
| Voice wakeup / wearing detection | Yes | Yes | `sdk_unavailable` |
| Diagnostic vendor MAC / find-device | Classic Bluetooth MAC / Yes | QCSDK MAC / Yes | `sdk_unavailable` |
| Recognition / playback / translation device modes | Start / stop | Start / stop | `sdk_unavailable` |
| Device Bluetooth switch / voice heartbeat / AI speaking-state hints | `unsupported`; omitted from `commands` | Explicit acknowledged QCSDK APIs | `sdk_unavailable` |
| Media manifest / download / progress / close | Wi-Fi Direct + scoped HTTP | QCSDK hotspot + URLSession | `sdk_unavailable` |
| Battery notification | Vendor notify 0x05 | QCSDK delegate | No device events |
| Photo notification | Vendor notify 0x02; no bytes | QCSDK AI-image callback with bounded `PhotoReady.image` | No device events |
| Media count notification | Query API | QCSDK delegate + query API | No device events |
| Voice button notification | Vendor notify 0x03 | No public QCSDK callback | No device events |
| OTA / BLE DFU | Native paired updater; exact acceptance record required | QCSDK OTA + DFU; exact acceptance record required | `sdk_unavailable` |
| Live preview | Media3 H264 RTSP/TCP texture; validated external mode | Native H264 RTSP/TCP + VideoToolbox texture; validated external mode | `sdk_unavailable` |
| Validation profile IDs / recovery status | Reads host bundle / local journal | Reads host bundle / local journal | Available; does not authorize device work |

`sdkAvailable`, `commands` and `mediaTransfer` report build-target/adapter support,
not a probe of the connected model. There is no retail-model allowlist or brand
denylist. `ready` checks the reported Bluetooth/permission state; it does not
certify a connection, Wi-Fi media path or maintenance approval. A plain
`getAvailability()` excludes additional Android media permissions; request those
explicitly with `requestPermissions(mediaTransfer: true)`. Where Android needs
location (Bluetooth scanning before Android 12, Wi-Fi Direct before Android 13), the
plugin declares and requests `ACCESS_FINE_LOCATION` together with
`ACCESS_COARSE_LOCATION`, both capped at API 32, because Android 12 ignores a
fine-only request; an approximate-only grant leaves those features unavailable.
iOS hotspot/local-network
requirements are checked when using the network. Profile enumeration does not
check feature evidence, expiry or the current unit; operation-time native checks
remain authoritative. OTA/DFU and preview are separate APIs, not `commands` entries.

`commands` reports adapter support; firmware may still reject an individual
command with `device_error`. The thumbnail API has different vendor selection
semantics across platforms; use Wi-Fi media download for complete originals.
Recognition, playback and translation commands change glasses modes; the host owns
speech/translation services and phone audio routing. The MAC is diagnostic data,
not a connection ID or authenticated hardware approval. Heartbeats are one-shot;
the plugin starts no background timer. Disabling the iOS device Bluetooth switch
may disconnect before acknowledgement; that outcome is an error. Check `commands`
before invoking platform-specific controls.
On Android, a mode command counts as acknowledged only when the response echoes the
requested mode. The supplied SDK parses a device status only for capture, recording,
AI photo, recognition and translation-start modes; stop-video, find-device,
speaking and stop-translation responses carry no status, so their acknowledgement is
the echo alone. Recording-setting writes are confirmed by reading the settings back.
Android audio settings return `RecordingSettings.angle == null`, since the supplied
SDK omits that response field. Android audio writes accept only the default
null/zero angle; iOS reports and configures its vendor audio direction. Video angles
and volume bytes are normalized to unsigned values on Android.
A capture acknowledgement is not proof that a file has finished writing. Refresh
media counts/manifest when appropriate; no polling or auto-retry of capture is hidden
inside the plugin.

Common device error codes include `permission_denied`, `bluetooth_unavailable`,
`not_connected`, `busy`, `bridge_in_use`, `timeout`, `device_error`, `invalid_response`,
`invalid_manifest`, `network_in_use`, `network_error`, `network_lost`, `http_error`,
`incomplete_download`, `file_too_large`, `invalid_transfer`, `cancelled` and
`device_exit_unconfirmed`, `unsupported`, `sdk_unavailable`. Configuration, operating-system and I/O errors may also be
reported. Avoid exhaustive switches that discard unknown errors.

Downloads allow at most 2 GiB per file, 1 MiB/5,000 entries per UTF-8 manifest,
and 8 MiB per BLE thumbnail or direct photo event. `PhotoReady.image` is optional,
read-only native image data; a readiness-only event is valid. Transfers accept only filenames from their manifest;
path traversal, redirects and arbitrary user-supplied URLs are rejected. Download
failures leave completed files intact and remove temporary partial files. Files
persist until the host deletes them or its app data is removed.

Operations use the foreground Flutter engine and its native session. Background
execution and automatic reconnection are not guaranteed. The host decides its
application lifecycle policy and must handle disconnection or cancellation when
platform execution is suspended.

See [OTA/preview](ota-preview.md) for artifact, physical-unit, foreground and durable recovery gates. No hardware acceptance records are approved by this package.
