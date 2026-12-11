// SPDX-License-Identifier: Apache-2.0
import 'package:material_ui/material_ui.dart';

/// Offline evidence reference, independent of device and maintenance state.
class CompatibilityPage extends StatelessWidget {
  const CompatibilityPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text(
        'Compatibility matrix',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Heading('Smart glasses compatibility'),
              const Text(
                'flutter_cyanbridge 1.0.0 • Evidence reviewed 2026-10-13\n'
                'This offline reference describes evidence, not detected support. '
                'Sharing the HeyCyan app does not prove compatibility with either SDK.',
              ),
              const _Heading('Physically validated models'),
              const _CompatibilityEntry(
                name: 'No physically validated models',
                android: 'None',
                ios: 'None',
                evidence:
                    'No physical-device acceptance has been recorded with this package. '
                    'Tests, emulators, Simulator runs and upstream reports do not validate glasses. '
                    'The supplied configuration has zero approved OTA/DFU or live preview profiles.',
              ),
              const _Heading('HeyCyan candidates'),
              const Text(
                'Candidate: external evidence associates a model with HeyCyan; '
                'all package-specific features remain unverified on both platforms. '
                'Validation applies to the recorded unit, versions, platform and features, '
                'not every unit with the same retail name.',
              ),
              for (final candidate in _candidates)
                _CompatibilityEntry(
                  name: candidate.name,
                  android: 'Untested candidate',
                  ios: 'Untested candidate; QCSDK compatibility unknown',
                  evidence: candidate.evidence,
                ),
              const _Heading('Unknown rebrands'),
              const _CompatibilityEntry(
                name: 'Other HeyCyan camera glasses / retail rebrands',
                android: 'Unknown',
                ios: 'Unknown',
                evidence:
                    'Identify the exact SKU, hardware and firmware first. Similar appearance, '
                    'Bluetooth name, companion app or firmware-family label does not establish identity or support.',
              ),
              const _Heading('Unsupported devices'),
              const Text(
                'These separate-protocol families have no dedicated integration in this package. '
                'This describes scope; neither native adapter classifies or blocks retail brands. '
                'Other vendor protocols are also unsupported.',
              ),
              for (final device in _unsupported)
                _CompatibilityEntry(
                  name: device.name,
                  android: 'Unsupported',
                  ios: 'Unsupported',
                  evidence: device.evidence,
                ),
              const _Heading('Platform limits'),
              const Text(
                'Android API 24+: bundled HeyCyan AAR 20250723.1; four QCSDK-only commands are omitted.\n\n'
                'Android media needs a matching Wi-Fi Direct network and the BLE-reported IP for HTTP. '
                'requestPermissions(mediaTransfer: true) checks additional permissions; '
                'getAvailability() does not check Android media permissions.\n\n'
                'Physical arm64 iOS 15+: device-only QCSDK; all current command enum values are exposed. '
                'Media uses QCSDK-provided hotspot credentials/IP and HTTP. '
                'Phone permissions, signing and network entitlements are still required; '
                'iOS local-network/hotspot access is resolved during use, not preflighted by the Bluetooth permission query.\n\n'
                'iOS Simulator: vendor transport unavailable (sdk_unavailable). '
                'Commands and media are unavailable. This reference, diagnostics, profile/journal reads '
                'and safe no-op cleanup remain available.\n\n'
                'availability.ready checks SDK, Bluetooth and reported permissions; '
                'it does not establish a connection, media readiness or maintenance approval. '
                'Discovery can show unrelated Bluetooth peripherals. Connection and capability flags '
                'do not identify a retail model or certify any feature.',
              ),
              const _Heading('OTA/DFU and live preview safety'),
              const Text(
                'This page performs no device operations and grants no approvals. '
                'Model names, capability flags, profile IDs and manual reports cannot approve a unit or clear a journal.\n\n'
                'The host reviews physical acceptance evidence; the plugin cannot independently verify that tests occurred. '
                'Native gates require an unexpired profile bundled in the signed host app, matching the platform, SDK hash '
                'and feature. They pin the recorded BLE address (Android) or CoreBluetooth UUID (iOS), '
                'with fresh readback of the exact four hardware/firmware values. '
                'Profile enumeration checks bundle metadata, not expiry or feature acceptance. '
                'The profile model is a report label, not model attestation.\n\n'
                'OTA/DFU pins both images’ hashes/sizes and paired target versions different from their respective base versions. '
                'Host review must establish authenticity and a demonstrated recovery procedure; native code checks power. '
                'Preparation does not flash; '
                '100% stage progress does not prove paired firmware success.\n\n'
                'Preview is passive and requires separately validated external activation, network, '
                'H264 RTSP/TCP decoding and external exit. Basic capture or media transfer does not validate preview. '
                'Android preview needs the matching Wi-Fi Direct network; iOS preview needs the exact profile hotspot SSID. '
                'Closing local preview does not establish external idle. Exclusive sessions, foreground operation and durable recovery '
                'journals remain enforced by native code.',
              ),
              const _Heading('Evidence sources and limits'),
              const Text(
                'Sources establish only the associations above, not current retail availability or purchase advice. '
                'The Kmart association used indexed product text; direct retrieval was unavailable on the review date. '
                'Full matrix and validation procedure: doc/smart-glasses-compatibility.md, '
                'doc/hardware-acceptance.md and doc/ota-preview.md in the project.',
              ),
              for (var i = 0; i < _candidates.length; i++) ...[
                const SizedBox(height: 16),
                Text('[${i + 1}] ${_candidates[i].name}'),
                SelectableText(_candidates[i].source),
              ],
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    ),
  );
}

const _candidates = [
  (
    name: 'HeyCyan W610',
    evidence:
        '[1] An upstream Android owner report describes connection and photo-ready notifications, '
        'together with thumbnail failures. This concerns a separate upstream Android app, '
        'not this package or iOS acceptance.',
    source: 'https://github.com/FerSaiyan/Alternative-HeyCyan-App-and-SDK/issues/23',
  ),
  (
    name: 'Blackview BV100',
    evidence:
        '[2] A Blackview Official Store NL listing on MediaMarkt identifies the HeyCyan app. '
        'Exact hardware, firmware and SDK compatibility remain unverified.',
    source: 'https://www.mediamarkt.nl/nl/product/_blackview-bv100-smart-glasses-transparant-176216885.html',
  ),
  (
    name: 'Anko / Kmart Camera Glasses, SKU 43700141',
    evidence:
        '[3] The Kmart product description identifies HeyCyan companion features. '
        'No package-specific radio, capture or media results are recorded.',
    source: 'https://www.kmart.com.au/product/camera-glasses-43700141/',
  ),
];

const _unsupported = [
  (
    name: 'Ray-Ban Meta / Meta Ray-Ban',
    evidence: 'Meta DAT integration is outside this plugin.',
  ),
  (
    name: 'EyeVue',
    evidence: 'Its separate protocol has no adapter in this plugin.',
  ),
  (
    name: 'Meizu MYVU / Star Air',
    evidence: 'Its BLE/RFCOMM/display protocol has no adapter in this plugin.',
  ),
  (name: 'MoYoung / W620', evidence: 'Its vendor SDK is not integrated.'),
  (
    name: 'TuneBuds',
    evidence: 'Its protocol/media transport has no adapter in this plugin.',
  ),
  (
    name: 'MemoMind / XGIMI',
    evidence: 'Its transport/display protocol has no adapter in this plugin.',
  ),
];

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 12),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleLarge),
    ),
  );
}

class _CompatibilityEntry extends StatelessWidget {
  const _CompatibilityEntry({
    required this.name,
    required this.android,
    required this.ios,
    required this.evidence,
  });
  final String name, android, ios, evidence;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(name, style: Theme.of(context).textTheme.titleMedium),
        ),
        const SizedBox(height: 8),
        Table(
          columnWidths: const {0: FractionColumnWidth(0.3)},
          defaultVerticalAlignment: TableCellVerticalAlignment.top,
          children: [
            for (final row in [('Android', android), ('Physical iOS', ios)])
              TableRow(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 12, bottom: 8),
                    child: Text(row.$1),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(row.$2),
                  ),
                ],
              ),
          ],
        ),
        Text(evidence),
        const SizedBox(height: 8),
        const Divider(),
      ],
    ),
  );
}
