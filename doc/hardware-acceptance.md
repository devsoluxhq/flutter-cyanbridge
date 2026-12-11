# Physical-device acceptance

Status: **no approved physical acceptance records supplied**.
Automated builds and channel tests do not establish radio,
firmware, hotspot, camera or signing behavior.

The [smart glasses compatibility matrix](smart-glasses-compatibility.md) lists
untested candidates separately from physically validated units. Record results
for each platform and feature before updating a model's status; basic validation
does not approve OTA/DFU or live preview.
Retail names, Bluetooth discovery, capability flags and enumerated profile IDs
are not device attestation. Review actual unit IDs, fresh versions and observed
feature outcomes; do not promote a whole model or the other platform from one run.

Use the example’s **Physical validation guide** and
[API coverage/bench workflow](example-api-coverage.md) to record observations.
The local report is self-reported evidence, never hardware approval.

Record glasses model, both chip hardware/firmware versions, phone model, OS version,
vendor SDK hashes and the result of each case on Android and physical iOS:

- Deny/regrant Bluetooth and local/Wi-Fi permissions; turn radios off/on; verify
  actionable errors and no unsolicited prompt/reconnect.
- Scan named and unnamed peripherals; select actual HeyCyan glasses; verify SDK
  readiness, failed/slow connection and disconnect-before-reconnect.
- Read all four versions, battery/charging, media counts, clock and settings.
- Compare the diagnostic vendor MAC with the expected device, while retaining the
  platform connection ID for session and approval checks. Test find-device and
  recognition/playback/translation start/stop, rejection and timeout behavior.
- On Android, confirm each mode response echoes the requested mode, including
  stop-video, find-device, start/stop speaking, stop-translation and transfer exit
  (mode 9), whose status the supplied SDK does not parse. Ending a transfer must not
  disconnect Bluetooth. Request media permissions on Android 12/12L and confirm the
  fine/coarse location prompt.
- On iOS, verify Bluetooth status including `false`, explicit switch changes and
  disconnect-before-acknowledgement. Verify one-shot voice heartbeat and each AI
  speaking-state hint against device behavior; host audio/speech remain separate.
  Android must omit these unacknowledged operations from capabilities.
- Capture photo/AI photo, start/stop video/audio, retrieve BLE thumbnail and validate
  volume/wearing/voice-wakeup changes by reading back from the device.
- Observe battery and media/photo notifications; Android voice button. Do not expect
  undocumented iOS voice-button events.
- Compare iOS `PhotoReady.image` with the captured image. Test readiness-only Android
  events, invalid/oversized payloads, and delayed iOS callbacks after cancellation
  and retry; only the active task may emit progress or finish its download.
- Enter Wi-Fi transfer; verify returned endpoint and correct peer/network on several
  phones, including multi-network/Samsung Android devices. Test iOS signed hotspot
  entitlement and local-network denial separately. Verify Access WiFi Information
  for reuse of a network already configured by the host.
- On iOS, hold QCSDK busy and verify Wi-Fi entry and prepared firmware start return
  `busy`. Retry only after the vendor SDK becomes free; no hidden retry loop runs.
- Download empty, duplicate and large manifests; JPG, MP4 and raw audio. Compare
  downloaded sizes/hashes with the device files; verify no source deletion or
  silent audio conversion and host gallery export only when explicitly requested.
- Cancel during preparation, hotspot dialog, HTTP and transfer exit; unplug/disable
  BLE or Wi-Fi; retry after cleanup; verify one result per call, removed partials,
  preserved completed files and no stale progress reaching another transfer.
- Dispose during scan, connection, command and download; detach/reattach Activity;
  exercise a second Flutter engine and verify singleton ownership isolation.
- Verify a host-owned P2P/hotspot configuration is not removed, and phone Internet
  routing continues independently of transfer connections.

## OTA/DFU and passive live preview

Use the exact per-platform, per-unit procedure in [ota-preview.md](ota-preview.md).
No record is approved until physical recovery, paired readback, network isolation,
interruption and preview external-exit acceptance are demonstrated and reviewed.
Both target chip version labels must differ from their base labels. Verify that
the Wi-Fi-updated/BLE-original intermediate pair never reports completion. Test
incomplete H264 pictures/fragments and confirm decoding resumes only at a new IDR.
