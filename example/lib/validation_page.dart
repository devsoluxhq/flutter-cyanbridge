// SPDX-License-Identifier: Apache-2.0
import 'dart:convert';
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_cyanbridge/flutter_cyanbridge.dart';
import 'package:material_ui/material_ui.dart';

/// Manual observations only. This record never becomes a native approval profile.
class ValidationRun {
  int generation = 0;
  Map<String, Object?>? context;
  final details = <String, String>{};
  final observations = <String, ({String outcome, String notes})>{};

  String report(Map<String, Object?> current) =>
      const JsonEncoder.withIndent('  ').convert({
        'kind': 'cyanbridge-manual-validation',
        'schemaVersion': 1,
        'grantsHardwareApproval': false,
        'exportedAt': DateTime.now().toUtc().toIso8601String(),
        'context': context,
        'currentContext':
            context != null && context!['deviceId'] == current['deviceId']
            ? (Map<String, Object?>.of(current)..remove('events'))
            : null,
        'operatorDetails': details,
        'currentUnitMatchesContext':
            context != null && context!['deviceId'] == current['deviceId'],
        'cases': [
          for (final item in validationCases)
            {
              'id': item.id,
              'title': item.title,
              'outcome': observations[item.id]?.outcome ?? 'not run',
              'notes': observations[item.id]?.notes ?? '',
            },
        ],
        'recentObservations': [
          for (final event
              in (current['events'] as List<Map<String, Object?>>? ?? []))
            if (context != null && event['deviceId'] == context!['deviceId'])
              event,
        ],
        'limitation': 'Self-reported observations require independent review. This report cannot unlock OTA/DFU or preview.',
      });

  void clear() {
    generation++;
    context = null;
    details.clear();
    observations.clear();
  }
}

typedef ValidationCase = ({String id, String title, String steps});
const validationCases = <ValidationCase>[
  (
    id: 'permissions',
    title: 'Permissions and radios',
    steps: 'Deny and regrant Bluetooth/local-network permissions; switch phone radios off and on. Record errors and recovery. No unsolicited prompt or reconnect should occur.',
  ),
  (
    id: 'connection',
    title: 'Discovery and ownership',
    steps: 'Scan named/unnamed peripherals, stop scan, initialize, connect and disconnect. Verify SDK readiness, timeout recovery, dispose/reinitialize, Activity reattachment and a second Flutter engine without stealing ownership.',
  ),
  (
    id: 'identity',
    title: 'Versions, power and identity',
    steps: 'Read all four versions, battery/charging and the diagnostic MAC. Record actual model, physical markings and phone/OS. Keep the scanned connection ID for approval; a diagnostic MAC is not authenticated identity.',
  ),
  (
    id: 'capture',
    title: 'Capture and notifications',
    steps: 'Take photo and AI photo; start/stop video and audio explicitly. Read media counts and thumbnail. Compare iOS direct photo bytes visually; Android may emit readiness only. Observe battery/media and Android voice-button events. An ACK does not establish file completion.',
  ),
  (
    id: 'settings',
    title: 'Settings and readback',
    steps: 'Read before writing volume, video/audio duration and angle, voice wakeup and wearing detection. Verify returned values and actual behavior, then restore the original settings. Android audio angle is unreported and must remain default.',
  ),
  (
    id: 'modes',
    title: 'Find, recognition, playback and translation',
    steps: 'Exercise each start/stop and find-device control. Record ACK, visible/audible behavior and rejection/timeout separately. The host supplies speech, translation and phone audio routing.',
  ),
  (
    id: 'ios_controls',
    title: 'Platform-specific controls',
    steps: 'On physical iOS, read Bluetooth including false, change the switch deliberately, and record disconnect-before-ACK as an error. Exercise one-shot heartbeat and every AI speech hint. Android must show these as unsupported. Restore the switch using the device’s documented procedure.',
  ),
  (
    id: 'media',
    title: 'Media integrity and routing',
    steps: 'Open a media session, inspect its manifest, download individual/all files and close. Compare file sizes and external hashes with device originals, including raw audio. Verify private storage, no source deletion, correct peer/SSID, independent phone Internet and preservation of host-owned Wi-Fi configuration.',
  ),
  (
    id: 'media_failures',
    title: 'Media cancellation and retry',
    steps: 'Cancel preparation and a download; lose BLE/Wi-Fi and retry. Verify one result per call, no partial-file success, preserved completed files, no stale progress, and an actual transfer-exit ACK. Check iOS busy-state refusal and signed hotspot/local-network entitlements.',
  ),
  (
    id: 'maintenance_default',
    title: 'Default maintenance gates',
    steps: 'With this unapproved build, firmware and preview must stay disabled. A manual checklist outcome must not add profiles or remove recovery locks. Simulator must report SDK unavailable.',
  ),
  (
    id: 'firmware',
    title: 'Approved paired OTA/DFU bench test',
    steps: 'Only with a reviewed native profile, exact unit, authentic approved image pair, power policy and demonstrated recovery: prepare both images, review, then explicitly start. Record Wi-Fi-first progression, intermediate pair, BLE DFU and both final target versions. Neither 100% nor teardown is completion. Never use production units for interruption experiments.',
  ),
  (
    id: 'firmware_recovery',
    title: 'Firmware interruption and recovery',
    steps: 'On designated recoverable bench hardware only, follow the reviewed protocol for loss/background/restart at each stage. Preserve the native journal and staged images. Reconnect the same unit, reconcile fresh versions, and acknowledge recovery only after performing the validated procedure. No mid-flash abort, reset or force-clear exists.',
  ),
  (
    id: 'preview',
    title: 'Validated passive live preview',
    steps: 'Perform the approved external activation first. Attach only to the native profile’s exact H264/TCP endpoint and iOS hotspot. Verify first decoded frame, sustained/thermal behavior, orientation, loss and IDR recovery. Close locally, perform the validated external exit, then explicitly acknowledge it. Local close does not prove idle.',
  ),
];

class ValidationPage extends StatefulWidget {
  const ValidationPage({required this.run, required this.snapshot, super.key});
  final ValidationRun run;
  final Map<String, Object?> Function() snapshot;
  @override
  State<ValidationPage> createState() => _ValidationPageState();
}

class _ValidationPageState extends State<ValidationPage> {
  String? _message;
  StreamSubscription<BridgeConnectionState>? _connections;
  @override
  void initState() {
    super.initState();
    _connections = const CyanBridge().connectionStates.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    unawaited(_connections?.cancel());
    super.dispose();
  }

  Future<void> _edit(ValidationCase item) async {
    final previous = widget.run.observations[item.id];
    var outcome = previous?.outcome ?? 'not run';
    var notes = previous?.notes ?? '';
    final form = GlobalKey<FormState>();
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(item.title),
        content: SingleChildScrollView(
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(item.steps),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  initialValue: outcome,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Manual outcome',
                  ),
                  items: [
                    for (final value in [
                      'not run',
                      'pass',
                      'fail',
                      'blocked',
                      'not applicable',
                    ])
                      DropdownMenuItem(value: value, child: Text(value)),
                  ],
                  onChanged: (value) => outcome = value!,
                ),
                TextFormField(
                  initialValue: notes,
                  onChanged: (value) => notes = value,
                  minLines: 3,
                  maxLines: 8,
                  decoration: const InputDecoration(
                    labelText: 'Observed result and evidence reference',
                  ),
                  validator: (value) =>
                      outcome != 'not run' && (value?.trim().isEmpty ?? true)
                      ? 'Record what you observed or why this case is blocked.'
                      : null,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(context, true);
            },
            child: const Text('Save observation'),
          ),
        ],
      ),
    );
    if (saved == true && mounted) {
      if (widget.run.context != null &&
          widget.run.context!['deviceId'] != widget.snapshot()['deviceId']) {
        setState(
          () => _message =
              'Unit changed while editing. This observation was not saved.',
        );
        return;
      }
      setState(
        () => widget.run.observations[item.id] = (
          outcome: outcome,
          notes: notes.trim(),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.snapshot();
    final run = widget.run;
    return Scaffold(
      appBar: AppBar(title: const Text('Physical validation guide')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Manual bench observations',
                  style: TextStyle(fontSize: 22),
                ),
                const SizedBox(height: 12),
                const Text(
                  'These notes are self-reported and kept in memory for this app session. Copy the report before closing the app. They never approve hardware or unlock firmware or preview. No test or device command runs automatically.',
                ),
                const SizedBox(height: 16),
                Text(
                  run.context == null
                      ? 'No unit context captured. Connect, read Versions, then capture the current unit.'
                      : 'Recorded unit: ${run.context!['deviceId']}',
                ),
                if (run.context != null &&
                    run.context!['deviceId'] != current['deviceId'])
                  const Text(
                    'The current connection differs from this run. Existing observations stay with the recorded unit. Copy them and start a new run before testing another unit.',
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed:
                          run.context == null &&
                              current['deviceId'] != null &&
                              current['versions'] != null
                          ? () => setState(
                              () =>
                                  run.context = Map.of(widget.snapshot())
                                    ..remove('events'),
                            )
                          : null,
                      child: const Text('Capture current unit'),
                    ),
                    OutlinedButton(
                      onPressed: () async {
                        try {
                          await Clipboard.setData(
                            ClipboardData(text: run.report(widget.snapshot())),
                          );
                          if (mounted) {
                            setState(
                              () => _message = 'Manual report copied locally. Review it before sharing; it includes device identity and your notes.',
                            );
                          }
                        } catch (error) {
                          if (mounted) {
                            setState(
                              () => _message =
                                  'Could not copy the report: $error',
                            );
                          }
                        }
                      },
                      child: const Text('Copy validation report'),
                    ),
                    TextButton(
                      onPressed: () async {
                        final reset = await showDialog<bool>(
                          context: context,
                          builder: (context) => AlertDialog(
                            title: const Text('Start a new validation run?'),
                            content: const Text(
                              'Copy the current report first. This clears only the manual notes; it cannot change native approval records or recovery state.',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(context, false),
                                child: const Text('Keep notes'),
                              ),
                              TextButton(
                                onPressed: () => Navigator.pop(context, true),
                                child: const Text('Clear manual notes'),
                              ),
                            ],
                          ),
                        );
                        if (reset == true && mounted) {
                          setState(() {
                            run.clear();
                            _message = null;
                          });
                        }
                      },
                      child: const Text('New run'),
                    ),
                  ],
                ),
                if (_message != null)
                  Semantics(liveRegion: true, child: Text(_message!)),
                for (final entry in const {
                  'model': 'Actual glasses model / SKU and physical markings',
                  'phone': 'Phone model and exact OS build',
                  'operator': 'Operator / controlled evidence reference',
                  'sdk': 'Verified vendor SDK SHA-256 (see vendor-sdk-provenance.json)',
                  'firmwareApproval': 'Approved target pair / authenticity and recovery evidence (if applicable)',
                }.entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: TextFormField(
                      key: ValueKey('${run.generation}-${entry.key}'),
                      initialValue: run.details[entry.key],
                      decoration: InputDecoration(labelText: entry.value),
                      maxLines: 2,
                      onChanged: (value) => run.details[entry.key] = value,
                    ),
                  ),
                const Divider(height: 32),
                const Text(
                  'Record ACK, observed behavior and failure recovery separately. Keep passwords and firmware download URLs out of notes. Follow doc/hardware-acceptance.md and doc/ota-preview.md for the controlled procedures.',
                ),
                for (final item in validationCases)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                    title: Text(item.title),
                    subtitle: Text(
                      '${run.observations[item.id]?.outcome ?? 'not run'} · ${item.steps}',
                    ),
                    trailing: const Icon(Icons.edit_note),
                    onTap:
                        run.context == null ||
                            run.context!['deviceId'] == current['deviceId']
                        ? () => _edit(item)
                        : null,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
