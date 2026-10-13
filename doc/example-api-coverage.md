# Example API coverage and physical validation

The Android/iOS example is an interactive bench workbench for the implemented
`CyanBridge` API. Device actions are explicit, capability-aware and serialized.
It uses the actual plugin; synthetic replies exist only in widget tests.
A command acknowledgement is not proof of physical behavior or media completion.

The app bar's **Smart glasses compatibility** opens an offline reference on both
platforms, including iOS Simulator. It shows Android/physical iOS status for three
untested candidates, unknown rebrands, six unsupported families and no physically
validated models, with source references and safety limits. This navigation uses
no plugin API and remains available during pending setup, denied permissions and
maintenance locks. It cannot approve a unit or mutate sessions/journals. See the
[compatibility matrix](smart-glasses-compatibility.md) before selecting bench hardware.

## API inventory

| Public API | Example entry and observable result |
| --- | --- |
| `getPlatformVersion`, `getAvailability` | Startup, **Refresh capabilities**, error/retry and expandable capabilities panel; neither requests permissions |
| `requestPermissions(mediaTransfer: true)` | **Grant permissions**; missing permissions and radio state |
| `initialize`, `dispose` | **Initialize SDK**, **Dispose SDK**; explicit release and reinitialization |
| `startScan`, `stopScan`, `connect`, `disconnect` | **Scan / Stop scan**, discovered-unit row, **Disconnect**; SDK-ready connection transitions |
| `events`, `discoveredDevices`, `connectionStates`, `transferProgress` | Shared native hub subscriptions populate discovery, state, notification observations and per-file progress; no second BLE implementation |
| `getDeviceInfo` | **Versions** displays Bluetooth hardware/firmware and Wi-Fi hardware/firmware; captures read timestamp |
| `getBattery`, `syncTime`, `getMediaSummary` | **Battery**, **Sync time**, **Media counts**; compare readback with the unit |
| `takePhoto`, `takeAiPhoto`, `getThumbnail` | **Take photo**, **Take AI photo**, **Read thumbnail**; inspect real bytes or an explicit decode error |
| `startVideoRecording`, `stopVideoRecording`, `startAudioRecording`, `stopAudioRecording` | Separate **Start/Stop video/audio** buttons; no guessed recording-state toggle |
| `getDeviceMacAddress`, `findDevice` | **Diagnostic MAC**, **Find device**; MAC is diagnostic and never substitutes for scanned approval identity |
| `startSpeechRecognition`, `stopSpeechRecognition` | **Start/Stop recognition**; host speech processing remains separate |
| `startSpeaking`, `stopSpeaking` | **Start/Stop speaking**; host supplies audio/routing |
| `startTranslation`, `stopTranslation` | **Start/Stop translation**; host supplies translation |
| `getVolume`, `setVolume` | **Read volume**, actual native ranges/channel selection, **Apply volume and read back** |
| `getVideoSettings`, `setVideoSettings`, `getAudioSettings`, `setAudioSettings` | Read, edit valid duration/angle, apply and fresh readback; Android unreported audio angle stays null/default |
| `getVoiceWakeup`, `setVoiceWakeup`, `getWearingDetection`, `setWearingDetection` | Read before changing each switch; every write performs fresh readback |
| `getDeviceBluetoothEnabled`, `setDeviceBluetoothEnabled` | Physical iOS **Read device bluetooth** and switch; disabling requires deliberate confirmation and may fail before ACK due to disconnect |
| `sendVoiceHeartbeat`, `setAiSpeakMode` | Physical iOS one-shot heartbeat and explicitly chosen hint (1–6/241); no heartbeat timer or speech service |
| `beginMediaTransfer`, `MediaTransfer.files`, `download`, `close` | **Open media session**, manifest rows, individual download/retry, **Close / cancel media session**; **Download media** downloads all with cleanup in `finally` |
| `DownloadedMedia` | Completed filename, byte count and persistent app-private path; no source deletion/gallery export/audio conversion |
| `getValidationProfiles`, `getRecoveryStatus` | Maintenance profile selector and native journal details; main workbench also reads the lock before enabling ordinary controls |
| `prepareFirmwareUpdate`, `FirmwareUpdateSession.preflight`, `cancel` | Approved absolute local paths, **Validate and prepare firmware**, preflight status and **Cancel prepared update**; no flashing during preparation |
| `FirmwareUpdateSession.start` | **Start paired Wi-Fi and BLE update**, concrete unit/profile/operation review and operator checkbox, then native validation/flash |
| `reconcileFirmwareUpdate`, `confirmFirmwareRecovery` | Fresh version reconciliation; distinct acknowledgement only after performing the demonstrated recovery procedure |
| `beginPreview`, `PreviewSession.textureId`, `CyanBridgePreview`, `PreviewSession.close` | Operator-reviewed external activation, **Attach live preview**, native decoded texture, **Close local preview** |
| `confirmPreviewExit` | Separate operator acknowledgement after validated external exit; local close never establishes idle |

Controls omitted by native capabilities stay visible and disabled. The four
QCSDK Bluetooth/heartbeat/AI-hint commands have no verified acknowledged Android
equivalent. iOS Simulator reports vendor transport unavailable. SDK capability
means an API exists; it does not certify any model/firmware combination.

Settings drafts belong to one connection and are discarded on disconnect.
A lost connection/cancelled transfer cannot populate the next unit with late
readbacks or downloads. New device work requires native radio/permission readiness;
SDK capability alone does not enable it. After restoring permissions or radios,
explicitly refresh capabilities. Stop-scan, disconnect and local cleanup remain
available when readiness is unknown, subject to the existing maintenance lock.
Ordinary controls are disabled during scanning, active media transfer and
maintenance locks. Recovery read failure keeps them disabled, including on return
from maintenance. Delayed reads cannot overwrite a newer radio or maintenance event.
**Reconnect recovery unit** uses only the exact ID retained by the native journal;
there is no automatic scan, reconnect, reset, resume, flash retry or forced abort.

## Bench workflow

1. Read [host setup](../README.md), [physical acceptance](hardware-acceptance.md)
   and [OTA/preview requirements](ota-preview.md). Use designated recoverable
   bench glasses and Android/iOS phones with the required signing/entitlements.
2. Grant permissions deliberately, initialize/scan/connect, read **Versions**,
   battery and diagnostic MAC. Open **Physical validation guide** in the app bar
   and **Capture current unit**. Enter actual model/SKU/markings, phone/OS,
   operator/evidence reference and verified vendor SDK hashes.
3. Follow the thirteen manual cases. Return to the workbench to execute one
   action at a time. Record ACK, observed physical result and failure recovery
   separately. Read before editing settings, and restore original values.
   Verify all supported APIs on both platforms; record unsupported cases as
   not applicable with a reason. Never infer pass from a returned ACK.
4. For media, compare persistent files against originals using independent
   sizes/hashes, including large video and raw audio. Exercise explicit cancel,
   loss and retry, correct network/peer, host-owned network preservation and
   independent phone Internet. Observe notifications and real thumbnails/photos.
5. **Copy validation report** explicitly exports local JSON to the clipboard.
   Review identity and free-text notes before sharing. Keep passwords, firmware
   URLs and private source out of notes. Notes remain only in process memory;
   copy before terminating the app. **New run** clears manual notes only.

The report starts every case as **not run**. Non-default outcomes require an
observation/evidence reference. Captured identity/versions are retained; a unit
change blocks editing and cannot silently rebind previous observations. Only
recent observations matching the recorded unit are included. The console is
bounded to 100 entries and does not record image payloads or hotspot passwords.
No signing, uploading, approval generation or native journal mutation occurs.
The report explicitly sets `grantsHardwareApproval: false`; its self-reported
outcomes require independent review and cannot establish hardware acceptance.

## Maintenance authority and evidence

This example bundles **zero approved hardware profiles**. Firmware and preview
therefore stay disabled. There is no UI for creating/importing/approving a profile.
An independently reviewed native app-bundled profile is required under the
existing schemas and placement in [ota-preview.md](ota-preview.md). Profile IDs
are not classified by feature in the public API; native code checks whether the
selected profile actually permits the requested operation.

For OTA/DFU, retain exact unit identity, all four base versions, authentic approved
Wi-Fi/BLE images, hashes/sizes, both distinct target versions, power policy and
demonstrated recovery evidence. Use private absolute paths on the **phone**, not
paths on the development Mac. Stage reviewed files with your controlled host/test
setup; the example intentionally adds no firmware catalogue, downloader or file
approval shortcut. Native preparation copies and verifies both artifacts. Start
requires a separate operator review and native checks. Only the native
`completed` phase after both target readbacks denotes verified completion;
100% denotes one stage. There is no mid-flash cancel. Keep staged artifacts and
the durable journal after uncertainty. Reconnect the recorded unit and reconcile;
acknowledge recovery only after physically performing the validated procedure.
Interruption experiments require designated recoverable bench units and the
reviewed protocol; the guide never runs them automatically.
Maintenance device actions require a connected unit and known readiness. A
connection or journal change while a review dialog is open invalidates that
confirmation; reconnect, refresh records and review again. Reading records and
safe local teardown remain available without starting new device work.

Preview requires a validated endpoint/firmware/H264/TCP combination, proven
external activation/exit and, on iOS, the exact hotspot credentials plus signed
entitlements. The attach review is an operator assertion, not proof of activation.
Verify actual first-frame content, sustained operation, thermal behavior,
orientation and loss/IDR recovery. Closing releases the local texture/network;
the native external-exit lock persists until the validated procedure is performed
and separately acknowledged with fresh unit/version checks. Passwords are cleared
from the maintenance form after the attach attempt and are excluded from reports.

Automated UI/codec tests, native-channel checks and consumer builds do not
establish physical radio, camera, Wi-Fi, paired flash/recovery or preview acceptance.
Those checks require actual glasses and reviewed evidence. Reverting source
cannot undo a device action, firmware update or physical setting change.
