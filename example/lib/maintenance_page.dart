// SPDX-License-Identifier: Apache-2.0
import 'dart:async';

import 'package:flutter_cyanbridge/flutter_cyanbridge.dart';
import 'package:material_ui/material_ui.dart';

/// Native app-bundled profiles remain the only hardware approval authority.
class MaintenancePage extends StatefulWidget {
  const MaintenancePage({
    this.initialConnection = BridgeConnectionState.disconnected,
    super.key,
  });
  final BridgeConnectionState initialConnection;
  @override
  State<MaintenancePage> createState() => _MaintenancePageState();
}

class _MaintenancePageState extends State<MaintenancePage> {
  static const _bridge = CyanBridge();
  final _wifi = TextEditingController(), _ble = TextEditingController();
  final _ssid = TextEditingController(), _password = TextEditingController();
  StreamSubscription<BridgeEvent>? _events;
  List<String> _profiles = [];
  String? _profile, _error, _busy, _result;
  BridgeAvailability? _availability;
  bool _recordsKnown = false;
  bool _reviewing = false;
  MaintenanceStatus? _status;
  FirmwareUpdateSession? _update;
  PreviewSession? _preview;
  late BridgeConnectionState _connection = widget.initialConnection;
  int _connectionRevision = 0, _availabilityRevision = 0, _journalRevision = 0;
  bool get _ready =>
      _connection == BridgeConnectionState.connected &&
      _availability?.ready == true;
  bool get _holdsSession =>
      _preview != null || (_update != null && _status?.cancellable == true);

  @override
  void initState() {
    super.initState();
    _events = _bridge.events.listen((event) {
      if (!mounted) return;
      if (event is ConnectionChanged) {
        setState(() {
          _connectionRevision++;
          _connection = event.state;
        });
      }
      if (event is BluetoothChanged) {
        setState(() {
          _availabilityRevision++;
          _availability = null;
        });
      }
      if (event is MaintenanceChanged && mounted) {
        setState(() {
          _journalRevision++;
          _status = event.status;
          if ([
            'failed',
            'cancelled',
            'interrupted',
            'completed',
          ].contains(event.status.phase)) {
            _update = null;
          }
          if (event.status.phase == 'preview_external_exit_required') {
            _preview = null;
            _password.clear();
          }
        });
      }
    });
    unawaited(_run('Reading validation records', _refresh));
  }

  Future<void> _refresh() async {
    if (mounted) setState(() => _recordsKnown = false);
    final availabilityRevision = _availabilityRevision;
    final journalRevision = _journalRevision;
    final availability = await _bridge.getAvailability();
    final profiles = await _bridge.getValidationProfiles();
    final status = await _bridge.getRecoveryStatus();
    if (mounted) {
      setState(() {
        if (availabilityRevision == _availabilityRevision) {
          _availability = availability;
        }
        _profiles = profiles;
        if (!profiles.contains(_profile)) _profile = profiles.firstOrNull;
        // Events observed during the read take precedence over its older snapshot.
        if (journalRevision == _journalRevision) _status = status;
        _recordsKnown = journalRevision == _journalRevision;
      });
    }
  }

  Future<void> _run(String label, Future<void> Function() action) async {
    if (_busy != null) return;
    setState(() {
      _busy = label;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
      // A failed attach/start can leave a durable journal even without a local session.
      if (mounted && _update == null && _preview == null) {
        try {
          await _refresh();
        } catch (readError) {
          if (mounted) {
            setState(() => _error = '$error\nRecovery read failed: $readError');
          }
        }
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<bool> _review(
    String title,
    String details,
    String confirmation,
  ) async {
    var checked = false;
    final connectionRevision = _connectionRevision;
    final journalRevision = _journalRevision;
    setState(() => _reviewing = true);
    try {
      final accepted =
          await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (context) => StatefulBuilder(
              builder: (context, update) => AlertDialog(
                title: Text(title),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SelectableText(details),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(confirmation),
                        value: checked,
                        onChanged: (value) =>
                            update(() => checked = value == true),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: checked
                        ? () => Navigator.pop(context, true)
                        : null,
                    child: const Text('Confirm operator action'),
                  ),
                ],
              ),
            ),
          ) ??
          false;
      if (accepted &&
          (!_ready ||
              connectionRevision != _connectionRevision ||
              journalRevision != _journalRevision)) {
        throw StateError(
          'Native state changed during review. Reconnect the recorded unit and refresh records before reviewing again.',
        );
      }
      return accepted;
    } finally {
      if (mounted) setState(() => _reviewing = false);
    }
  }

  /// Release a local preview or prepared update before the route pops, so the
  /// workbench's journal read after returning observes the released session.
  Future<void> _releaseAndPop() async {
    await _run('Releasing maintenance session', () async {
      final preview = _preview, update = _update;
      if (preview != null) {
        try {
          await preview.close();
        } finally {
          if (mounted) setState(() => _preview = null);
        }
      }
      if (update != null && _status?.cancellable == true) {
        try {
          await update.cancel();
        } finally {
          if (mounted) setState(() => _update = null);
        }
      }
    });
    // A cleanup error stays visible; the next back gesture leaves the page.
    if (mounted && _error == null && !_holdsSession) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    unawaited(_events?.cancel());
    final preview = _preview, update = _update;
    if (preview != null) {
      unawaited(
        preview.close().catchError((Object e) {
          debugPrint('Preview cleanup: $e');
        }),
      );
    }
    if (update != null && _status?.cancellable == true) {
      unawaited(
        update.cancel().then<void>((_) {}).catchError((Object e) {
          debugPrint('Preflight cleanup: $e');
        }),
      );
    }
    for (final controller in [_wifi, _ble, _ssid, _password]) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final idle = _busy == null;
    final selectable = idle && _update == null && _preview == null;
    final approved = _recordsKnown && _ready && _profile != null;
    Widget button(
      String label,
      Future<void> Function() action, {
      bool enabled = true,
    }) => OutlinedButton(
      onPressed: idle && enabled ? () => _run(label, action) : null,
      child: Text(label),
    );
    return PopScope(
      canPop: idle && !_holdsSession,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && idle && _holdsSession) unawaited(_releaseAndPop());
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Firmware and live preview')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Connect to the exact validated glasses first. Keep this app in the foreground. Firmware updates affect both chips and require a demonstrated recovery procedure.',
                  ),
                  Text('Connection: ${_connection.name}'),
                  if (!_ready)
                    const Text(
                      'Device work requires a connected unit, Bluetooth and granted permissions. Return to the workbench to connect, or refresh records after restoring readiness.',
                    ),
                  if (!_recordsKnown)
                    const Text(
                      'Read current recovery records before device work.',
                    ),
                  if (_availability?.sdkAvailable == false)
                    Text(_availability!.reason ?? 'Vendor SDK unavailable.'),
                  if (_profiles.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        'No approved hardware profiles are bundled. Firmware and preview are disabled. See doc/ota-preview.md for validation requirements.',
                      ),
                    ),
                  const Text(
                    'The example cannot approve hardware, edit profiles, or clear a journal. A manual validation report is evidence for review only.',
                  ),
                  DropdownButtonFormField<String>(
                    key: ValueKey(_profile),
                    initialValue: _profile,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Hardware validation profile',
                    ),
                    items: _profiles
                        .map((p) => DropdownMenuItem(value: p, child: Text(p)))
                        .toList(),
                    onChanged: selectable
                        ? (p) => setState(() => _profile = p)
                        : null,
                  ),
                  TextField(
                    controller: _wifi,
                    enabled: selectable,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: 'Approved Wi-Fi .swu absolute local path',
                    ),
                  ),
                  TextField(
                    controller: _ble,
                    enabled: selectable,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: 'Approved BLE .bin absolute local path',
                    ),
                  ),
                  const Text(
                    'Use authentic, reviewed images in this phone’s private storage. Preparation stages and hashes both files; it sends no flash. Native checks still enforce exact unit, versions, sizes, hashes, power and recovery evidence.',
                  ),
                  button('Validate and prepare firmware', () async {
                    final update = await _bridge.prepareFirmwareUpdate(
                      profileId: _profile!,
                      wifiPath: _wifi.text.trim(),
                      blePath: _ble.text.trim(),
                    );
                    if (!mounted) {
                      // The page was disposed during preflight; release the late session.
                      unawaited(
                        update.cancel().then<void>((_) {}).catchError((
                          Object e,
                        ) {
                          debugPrint('Preflight cleanup: $e');
                        }),
                      );
                      return;
                    }
                    setState(() {
                      _update = update;
                      _status = update.preflight;
                      _result = null;
                    });
                  }, enabled: approved && selectable && _status == null),
                  button(
                    'Start paired Wi-Fi and BLE update',
                    () async {
                      final update = _update!;
                      if (!await _review(
                        'Review paired firmware update',
                        'Unit: ${update.preflight.deviceId}\nProfile: ${update.preflight.profileId}\nOperation: ${update.id}\n\nBoth approved images have been staged by native preflight. Wi-Fi flashes first, then BLE. There is no verified mid-flash abort. Do not disconnect or background the app. Only completed with both target versions is success; 100% is stage progress.',
                        'I verified the physical unit, approved pair, power policy, recovery procedure and bench evidence.',
                      )) {
                        return;
                      }
                      var retained = false;
                      try {
                        final status = await update.start();
                        if (mounted) {
                          setState(() {
                            _status = status;
                            _result =
                                'Native result: ${status.phase}. ${status.message ?? ''}';
                          });
                        }
                      } on CyanBridgeException catch (error) {
                        // These rejections leave the session prepared: keep it
                        // so it can be retried, cancelled, or cancelled on dispose.
                        retained = const {
                          'busy',
                          'foreground_required',
                        }.contains(error.code);
                        rethrow;
                      } finally {
                        if (mounted && !retained) {
                          setState(() => _update = null);
                        }
                      }
                      await _refresh();
                    },
                    enabled:
                        _ready &&
                        _update != null &&
                        _status?.phase == 'prepared',
                  ),
                  button('Cancel prepared update', () async {
                    try {
                      final status = await _update!.cancel();
                      if (mounted) {
                        setState(
                          () => _result = 'Native result: ${status.phase}.',
                        );
                      }
                    } finally {
                      if (mounted) setState(() => _update = null);
                    }
                    await _refresh();
                  }, enabled: _update != null && _status?.cancellable == true),
                  const Divider(height: 32),
                  const Text(
                    'Preview attaches only after the documented external activation procedure. On iOS enter the exact validated hotspot credentials. After closing, perform the external exit procedure before acknowledging it. Local teardown does not establish device idle.',
                  ),
                  TextField(
                    controller: _ssid,
                    enabled: selectable,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      labelText: 'Validated hotspot SSID (iOS)',
                    ),
                  ),
                  TextField(
                    controller: _password,
                    enabled: selectable,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      labelText:
                          'Hotspot password (iOS; empty for open network)',
                    ),
                  ),
                  button('Attach live preview', () async {
                    if (!await _review(
                      'Review passive preview attachment',
                      'Profile: $_profile\n\nThe native profile must validate this exact unit, firmware, H264/TCP endpoint, hotspot and external activation/exit procedure. No preview activation command is sent by this app. Credentials are used locally and are not included in the validation report.',
                      'I performed the validated external activation on the approved bench unit.',
                    )) {
                      return;
                    }
                    try {
                      final preview = await _bridge.beginPreview(
                        profileId: _profile!,
                        ssid: _ssid.text,
                        password: _password.text,
                      );
                      if (!mounted) {
                        // The page was disposed during attach; close the late session.
                        unawaited(
                          preview.close().catchError((Object e) {
                            debugPrint('Preview cleanup: $e');
                          }),
                        );
                        return;
                      }
                      setState(() {
                        _preview = preview;
                        _result = 'Preview attached. Verify decoded frames and actual scene on the device.';
                      });
                    } finally {
                      // The controller is disposed with the page.
                      if (mounted) _password.clear();
                    }
                  }, enabled: approved && selectable && _status == null),
                  if (_preview case final preview?)
                    AspectRatio(
                      aspectRatio: 16 / 9,
                      child: CyanBridgePreview(session: preview),
                    ),
                  button('Close local preview', () async {
                    try {
                      await _preview!.close();
                    } finally {
                      if (mounted) setState(() => _preview = null);
                    }
                    await _refresh();
                  }, enabled: _preview != null),
                  button(
                    'Reconcile interrupted firmware',
                    () async {
                      final status = await _bridge.reconcileFirmwareUpdate();
                      if (mounted) {
                        setState(
                          () => _result =
                              'Reconciliation: ${status.phase}. ${status.message ?? ''}',
                        );
                      }
                      await _refresh();
                    },
                    enabled:
                        _ready &&
                        _recordsKnown &&
                        _status != null &&
                        _status?.phase.startsWith('preview') != true &&
                        _update == null,
                  ),
                  button(
                    'I completed the validated firmware recovery',
                    () async {
                      final status = _status!;
                      if (!await _review(
                        'Acknowledge performed firmware recovery',
                        'Unit: ${status.deviceId}\nProfile: ${status.profileId}\nJournal: ${status.id}\n\nPerform the profile’s demonstrated recovery procedure first. This acknowledgement cannot prove device idle. Native code rereads the exact unit and approved version pair. Preserve the journal if the outcome is uncertain.',
                        'I physically completed the validated recovery procedure for this unit.',
                      )) {
                        return;
                      }
                      await _bridge.confirmFirmwareRecovery(status.id);
                      await _refresh();
                    },
                    enabled:
                        _ready &&
                        _recordsKnown &&
                        _status?.requiresRecovery == true &&
                        _status?.phase.startsWith('preview') != true &&
                        _update == null,
                  ),
                  button(
                    'I performed the validated external exit',
                    () async {
                      final status = _status!;
                      if (!await _review(
                        'Acknowledge performed preview exit',
                        'Unit: ${status.deviceId}\nProfile: ${status.profileId}\nJournal: ${status.id}\n\nClosing the local player does not stop glasses preview mode. Perform the validated external exit first. Native code checks unit and versions before clearing the lock.',
                        'I physically performed the validated external exit for this unit.',
                      )) {
                        return;
                      }
                      await _bridge.confirmPreviewExit(status.id);
                      await _refresh();
                    },
                    enabled:
                        _ready &&
                        _recordsKnown &&
                        _preview == null &&
                        _status?.phase == 'preview_external_exit_required',
                  ),
                  button(
                    'Refresh records and recovery state',
                    _refresh,
                    enabled: _update == null && _preview == null,
                  ),
                  if (_busy != null && !_reviewing) ...[
                    const LinearProgressIndicator(),
                    Text(_busy!),
                  ],
                  if (_status case final status?)
                    Semantics(
                      liveRegion: true,
                      child: SelectableText(
                        'Native phase: ${status.phase}${status.progress == null ? '' : ' · stage progress ${status.progress}%'}\nUnit: ${status.deviceId}\nProfile: ${status.profileId}\nJournal: ${status.id}\nRequires recovery: ${status.requiresRecovery}; safe cancellation: ${status.cancellable}\n${status.message ?? ''}',
                      ),
                    ),
                  if (_recordsKnown && _status == null)
                    const Text('No native recovery lock currently reported.'),
                  if (_result != null)
                    Semantics(liveRegion: true, child: Text(_result!)),
                  if (_error != null)
                    Semantics(liveRegion: true, child: SelectableText(_error!)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
