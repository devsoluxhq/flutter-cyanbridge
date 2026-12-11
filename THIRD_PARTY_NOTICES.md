# Third-party notices

| Component | Active location | Source and terms |
| --- | --- | --- |
| HeyCyan Android SDK, `20250723_v01` | `android/vendor/com/devsolux/vendor/heycyan/20250723.1/heycyan-20250723.1.aar` | Supplied HeyCyan vendor binary, unmodified. Vendor material; outside the MIT grant. |
| QCSDK iOS framework | `ios/flutter_cyanbridge/Vendor/QCSDK.framework/` | Supplied QCSDK vendor framework, including unmodified upstream headers and copyright notices. Vendor material; outside the MIT grant. |
| AndroidX Media3 1.11.1 | Resolved by Gradle | Apache-2.0; used for native Android H264 RTSP/TCP playback. |
| AndroidX Core and LocalBroadcastManager | Resolved by Gradle | Their upstream Apache-2.0 terms apply. LocalBroadcastManager remains necessary for the vendor's internal callback transport. |
| Flutter, Dart and package dependencies | Resolved by Flutter/pub | Each dependency retains its upstream license. Pigeon-generated bindings are kept as internal implementation files. |

`20250723.1` is this repository's local Maven packaging coordinate for the supplied
Android binary, not a claim about the newest vendor release. QCSDK's binary has
only an iOS-device arm64 slice. [SDK hashes](vendor-sdk-provenance.json) identify the
exact bundled files.

DevSolux redistributes both vendor binaries with the vendor's written permission;
they remain under the vendor's terms. See [LICENSING.md](LICENSING.md).
