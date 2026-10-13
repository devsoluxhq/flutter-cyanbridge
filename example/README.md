# CyanBridge example

An Android/iOS bench workbench covering the implemented HeyCyan plugin APIs:
permissions, discovery, SDK lifecycle, device commands/settings, capture, media
sessions, gated paired OTA/DFU and passive live preview.

```sh
flutter pub get
flutter run
```

Use a physical Android/iOS phone for vendor transport. iOS Simulator explicitly
reports SDK unavailable. The app identifier is `com.devsolux.cyanbridge.example`.
See [host setup](../README.md) for permissions, signing and network entitlements.
Check the [smart glasses compatibility matrix](../doc/smart-glasses-compatibility.md)
before selecting bench hardware. W610, BV100 and the listed Anko/Kmart model are
untested candidates; unidentified rebrands remain unknown. No model has been
physically validated with this package on either platform. Capability flags and
profile IDs do not approve a unit or maintenance operation.

Open **Smart glasses compatibility** (the table icon in the app bar) for the
offline matrix, Android/physical iOS status, evidence sources and platform limits.
It remains available during setup, with permissions denied, without a connection
and on iOS Simulator. Candidates, unknown rebrands and unsupported families are
separate from the empty physically validated list. Browsing makes no device calls
and cannot approve firmware/preview, clear journals or change a running session.
Read its platform limits before media validation: Android needs matching Wi-Fi
Direct and additional permissions; physical iOS needs the QCSDK hotspot and host
network configuration. Profile enumeration and a model label do not establish
expiry, unit identity or feature acceptance; native operation checks remain required.

Read [API coverage and bench workflow](../doc/example-api-coverage.md). Connect,
read all four versions, then use the app bar’s **Physical validation guide** to
capture unit context and record manual outcomes. Copy the local JSON report before
closing the app; it includes identity/notes and never grants hardware approval.

Read before changing settings; writes perform fresh readback. Restore original
values after testing. Android’s unsupported QCSDK-only controls stay disabled.
Separate recording/mode start and stop buttons avoid guessed device state. An ACK
is not physical acceptance. Completed media paths remain in app-private storage.

**Firmware and live preview** uses only reviewed native app-bundled profiles.
This build includes none, so both remain disabled. The UI cannot approve profiles
or clear journals. Preparation and flashing are separate, 100% is stage progress,
recovery acknowledgement follows the actual demonstrated procedure, and local
preview close still requires external exit. Read [OTA/preview setup](../doc/ota-preview.md)
and [physical acceptance](../doc/hardware-acceptance.md) before bench validation.

```sh
flutter analyze --fatal-infos
flutter test
flutter test integration_test -d <test-phone-or-simulator-id>
```

The integration suite exercises native registration, compatibility navigation
and default gates without requesting permissions or running physical commands.
Widget fixtures are synthetic
and test-only. Tests/builds cannot establish physical camera, radio, recovery or
preview behavior.
