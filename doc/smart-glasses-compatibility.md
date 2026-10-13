# Smart glasses compatibility

Applies to `flutter_cyanbridge` 1.0.0. Evidence reviewed: **2026-10-13**.

The [example app](../example/README.md) displays this matrix through **Smart
glasses compatibility**, the table icon in its app bar. The offline page works on
Android, physical iOS and iOS Simulator without permissions or a connection. It
does not probe models, perform device operations, grant approvals or clear journals.
When compatibility evidence changes, update both this guide and the example's
reference text. Widget tests compare each model's Android/iOS statuses with both
this guide and the README, check source links and SDK/platform configuration, and
exercise browsing during pending commands and firmware/preview recovery locks.
The page explains platform-specific media networks/permissions and unexpired
native host-bundled approvals; those descriptions never grant execution authority.

The Android adapter uses the bundled HeyCyan AAR `20250723.1`; the physical iOS
adapter uses the bundled device-only QCSDK. Compatibility depends on the
actual unit, both chips' hardware and firmware, and the phone/platform setup.
The [capability matrix](capabilities.md) describes implemented APIs and platform
differences; it does not certify a retail model. Sharing the HeyCyan companion app
does not prove compatibility with either bundled SDK, or equivalence between them.

## Status definitions

| Status | Meaning |
| --- | --- |
| Candidate | Cited evidence associates this model with HeyCyan. This is an external lead for testing; behavior with either bundled SDK remains unverified. |
| Unknown | No evidence identifies an exact unit/protocol combination to assess. No compatibility claim is made. |
| Physically validated | Reviewed observations from real glasses using this package establish the recorded features on a specific platform, unit and version combination. This does not approve every unit sold under that model name. |
| Unsupported | This package has no dedicated integration for the listed separate-protocol device family. This is a scope statement, not a runtime brand denylist. |

## Physically validated models

**None.** Physical-device acceptance has not been run with this package on
Android or iOS. Automated tests, native builds, emulator/Simulator runs and
upstream owner reports do not change that status. There are **zero approved
OTA/DFU or live-preview profiles** in the supplied configuration.

## HeyCyan candidates

Every row below is untested with this package on both platforms. An association
with the HeyCyan app is a reason to investigate, not proof of compatibility with
the bundled SDK version. Do not infer that all commands, media transfer, OTA/DFU
or preview work on these models.

| Glasses / family | Android | Physical iOS | Identification evidence and limits |
| --- | --- | --- | --- |
| HeyCyan W610 | Untested candidate | Untested candidate; QCSDK compatibility unknown | An [upstream owner report](https://github.com/FerSaiyan/Alternative-HeyCyan-App-and-SDK/issues/23) describes Android connection and photo-ready notifications, together with thumbnail failures. It concerns the separate upstream Android app, not this Flutter package or iOS validation. |
| Blackview BV100 | Untested candidate | Untested candidate; QCSDK compatibility unknown | A [Blackview Official Store NL listing on MediaMarkt](https://www.mediamarkt.nl/nl/product/_blackview-bv100-smart-glasses-transparant-176216885.html) identifies the HeyCyan companion app. Exact hardware, firmware and SDK compatibility remain unverified. |
| Anko / Kmart Camera Glasses, SKU 43700141 | Untested candidate | Untested candidate; QCSDK compatibility unknown | The [Kmart product description](https://www.kmart.com.au/product/camera-glasses-43700141/) identifies HeyCyan companion features. No package-specific radio, capture or media results have been recorded. |
| Other HeyCyan camera glasses / retail rebrands | Unknown | Unknown | Identify the exact SKU, hardware and firmware before assessing either SDK. Similar appearance, Bluetooth name, shared companion app or firmware-family label does not establish identity or compatibility. |

Sources establish only the associations stated above. Retail listings can change
or disappear and do not establish current availability. The Kmart association was
checked against indexed product text; direct page retrieval was unavailable on
the review date. These rows are not purchase recommendations.

## Unsupported devices

These separate-protocol device families have **no dedicated integration in this
package on either Android or iOS**. The adapters do not classify or block devices
by these retail names. Different hardware sold under a reused name needs its own
protocol identification; a name alone cannot establish support or rejection.

| Glasses / family | Android | iOS | Boundary |
| --- | --- | --- | --- |
| Ray-Ban Meta / Meta Ray-Ban | Unsupported | Unsupported | Meta DAT integration is outside this plugin. |
| EyeVue | Unsupported | Unsupported | Its separate protocol has no adapter in this plugin. |
| Meizu MYVU / Star Air | Unsupported | Unsupported | Its BLE/RFCOMM/display protocol has no adapter in this plugin. |
| MoYoung / W620 | Unsupported | Unsupported | Its vendor SDK is not integrated. |
| TuneBuds | Unsupported | Unsupported | Its protocol/media transport has no adapter in this plugin. |
| MemoMind / XGIMI | Unsupported | Unsupported | Its transport/display protocol has no adapter in this plugin. |

Other devices using different vendor protocols are also unsupported. The
[architecture](architecture.md) defines the active SDK boundary.

## Platform and feature limits

| Build target | Adapter capability reporting | Media and preview requirements |
| --- | --- | --- |
| Android API 24+ | `sdkAvailable: true`, `mediaTransfer: true`; four QCSDK-only commands are omitted. These values do not probe the glasses or guarantee phone Wi-Fi Direct support. | Media uses BLE mode/IP responses, a matching Wi-Fi Direct peer/network and HTTP. Preview passively uses the matching Wi-Fi Direct network and validated H264 RTSP/TCP endpoint after external activation. |
| Physical arm64 iOS 15+ | `sdkAvailable: true`, `mediaTransfer: true`; all current command enum values are exposed. These values do not attest the glasses model or successful QCSDK registration. | Media uses the QCSDK-provided hotspot credentials/IP and HTTP. Preview uses an externally activated hotspot with the exact profile SSID and validated H264 RTSP/TCP endpoint. Signed host entitlements and local-network configuration are required. |
| iOS Simulator | `sdkAvailable: false`, empty `commands`, `mediaTransfer: false`; QCSDK transport is unavailable. | Initialization, scan/connect, commands, media and maintenance execution return `sdk_unavailable`. Diagnostics, profile/journal reads and no-op stop-scan/disconnect/dispose remain available. |

Use the [host setup](../README.md#host-configuration) for permissions, signing
and network entitlements. OS version alone does not guarantee radio, Wi-Fi,
permission, entitlement or decoder behavior. iOS local-network/hotspot access is
resolved during network use; `requestPermissions(mediaTransfer: true)` does not
preflight every network requirement.

`availability.ready` checks SDK availability, Bluetooth state and the permissions
reported by that query. `getAvailability()` does not include Android's additional
media-transfer permission check; `requestPermissions(mediaTransfer: true)` does.
`availability.commands` and `availability.mediaTransfer` describe adapter
implementation, not per-device feature discovery. Neither field lists or approves
OTA/DFU or preview. Firmware can still reject individual commands. Follow the
per-platform differences in [capabilities](capabilities.md), including notification
and thumbnail semantics.

## What native code actually establishes

There is no retail-model registry, model allowlist, brand denylist or model probe
in either adapter. Both scans can surface unrelated Bluetooth peripherals.
Android connects by BLE address and waits for vendor service discovery; iOS uses
a CoreBluetooth UUID and requires QCSDK registration success. A ready connection
is a prerequisite for commands, not proof of a product SKU or all features.

The maintenance profile's `model` field is a required report label, not a device
measurement. Native checks bind the actual platform connection ID and fresh
`hardware`, `firmware`, `wifiHardware` and `wifiFirmware` values, plus the platform
and bundled SDK hash. Android IDs are BLE MAC addresses; iOS IDs are peripheral
UUIDs. The diagnostic vendor MAC is not a replacement for either approval ID.

`getValidationProfiles()` enumerates IDs from the host bundle after checking its
root structure/platform/SDK hash. It does not validate feature evidence, expiry,
current unit or fresh versions. Those checks occur when the operation is
requested. A listed ID is not proof that a profile currently authorizes firmware
or preview. `getRecoveryStatus()` reads a local journal; it does not observe device
idle or grant approval.

Implementation contracts:

| Contract | Android source | iOS source |
| --- | --- | --- |
| Availability, discovery, connection and operation dispatch | [CyanBridgePlugin.kt](../android/src/main/kotlin/com/devsolux/cyanbridge/CyanBridgePlugin.kt), [DevicePolicy.kt](../android/src/main/kotlin/com/devsolux/cyanbridge/DevicePolicy.kt) | [CyanBridgePlugin.swift](../ios/flutter_cyanbridge/Sources/flutter_cyanbridge/CyanBridgePlugin.swift), [HeyCyanDriver.swift](../ios/flutter_cyanbridge/Sources/flutter_cyanbridge/HeyCyanDriver.swift) |
| Profile enumeration, feature validation, unit and version matching | [MaintenancePolicy.kt](../android/src/main/kotlin/com/devsolux/cyanbridge/MaintenancePolicy.kt) | [MaintenancePolicy.swift](../ios/flutter_cyanbridge/Sources/flutter_cyanbridge/MaintenancePolicy.swift) |
| Media network and passive preview | [HeyCyanMediaTransfer.kt](../android/src/main/kotlin/com/devsolux/cyanbridge/HeyCyanMediaTransfer.kt), [HeyCyanPreview.kt](../android/src/main/kotlin/com/devsolux/cyanbridge/HeyCyanPreview.kt) | [HeyCyanMediaTransfer.swift](../ios/flutter_cyanbridge/Sources/flutter_cyanbridge/HeyCyanMediaTransfer.swift), [HeyCyanPreview.swift](../ios/flutter_cyanbridge/Sources/flutter_cyanbridge/HeyCyanPreview.swift) |

## Recording physical validation

Use the [physical acceptance checklist](hardware-acceptance.md) and the example's
[bench workflow](example-api-coverage.md). Record the exact model/SKU and physical
unit, platform connection ID, all four hardware/firmware version values, vendor
SDK hashes, phone/OS, package version, test date and reviewed evidence reference.
Record observed outcomes, failures and untested features separately for Android
and physical iOS. A result on one platform does not establish the other.

When evidence is reviewed, add only the accepted unit/version/platform and feature
scope to the validated section, with a controlled report reference. Do not publish
private unit identifiers or unredacted logs in the public matrix. Preserve exact
identifiers in controlled acceptance records. A new unit, changed firmware or
changed SDK requires fresh review. The example's manual report explicitly grants
no hardware approval.

## OTA/DFU and live-preview safety gates

This document is descriptive and grants no execution authority. Keep
[OTA/preview requirements](ota-preview.md), the
[validation schema](hardware-validation.schema.json) and native enforcement as
the authority for maintenance. The supplied
[Android](validation/android-empty.json) and [iOS](validation/ios-empty.json)
examples contain empty profile lists.

- OTA/DFU and preview require a reviewed, unexpired native host-bundled profile
  matching the platform, SDK hash, actual physical unit and exact versions.
  A candidate row or a validated basic feature cannot authorize either operation.
- Firmware approval additionally pins the authentic paired Wi-Fi/BLE artifacts,
  sizes/hashes, target versions different from their respective base versions,
  power policy and demonstrated recovery.
  Preparation does not flash; starting the paired update is explicit. Progress
  reaching 100% is not successful paired version readback.
- Preview requires its own evidence for external activation, the approved endpoint,
  actual decoding and external exit. Camera recording or media download does not
  establish live-stream support. Local texture teardown does not confirm device exit.
- Preserve exclusive session ownership, foreground checks and durable interrupted
  update / unconfirmed preview-exit journals. Reconciliation must follow the
  existing fresh-readback and demonstrated-recovery procedures; documentation or
  a manual report cannot bypass them.

With valid caller arguments and no host profile, `prepareFirmwareUpdate` and
`beginPreview` reject with `hardware_validation_required` on Android and physical
iOS before device work. On iOS Simulator they reject with `sdk_unavailable`.
Invalid caller arguments, malformed profiles or other readiness failures can
produce different errors; no error permits a fallback or bypass. Profile/journal
reads and cleanup are not maintenance authorization.
