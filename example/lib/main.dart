// SPDX-License-Identifier: Apache-2.0
import 'dart:async';
import 'dart:typed_data';

import 'compatibility_page.dart';
import 'device_settings.dart';
import 'maintenance_page.dart';
import 'validation_page.dart';

import 'package:flutter_cyanbridge/flutter_cyanbridge.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const CyanBridgeExampleApp());
}

class CyanBridgeExampleApp extends StatelessWidget {
  const CyanBridgeExampleApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'CyanBridge Example',
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: Colors.cyan),
      useMaterial3: true,
    ),
    darkTheme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: Colors.cyan,
        brightness: Brightness.dark,
      ),
      useMaterial3: true,
    ),
    home: const BridgePage(),
  );
}

class BridgePage extends StatefulWidget {
  const BridgePage({super.key});
  @override
  State<BridgePage> createState() => _BridgePageState();
}

class _BridgePageState extends State<BridgePage> {
  final _bridge = const CyanBridge();
  final _devices = <String, GlassesDevice>{};
  final _downloads = <DownloadedMedia>[];
  final _subscriptions = <StreamSubscription<Object?>>[];
  final _validation = ValidationRun();
  final _log = <Map<String, Object?>>[];
  BridgeAvailability? _availability;
  BridgeConnectionState _connection = BridgeConnectionState.disconnected;
  String? _platform;
  String? _busy;
  String? _error;
  String _status = 'Grant permissions, scan, and select your HeyCyan glasses.';
  GlassesBattery? _battery;
  bool _scanning = false;
  MediaTransfer? _transfer;
  TransferProgress? _progress;
  GlassesDeviceInfo? _info;
  String? _deviceId, _mac, _infoReadAt, _imageLabel;
  Uint8List? _image;
  MaintenanceStatus? _recovery;
  int _unitGeneration = 0;
  bool _cancelling = false;
  bool _recoveryKnown = false;
  int _availabilityRevision = 0, _recoveryRevision = 0;

  @override
  void initState() {
    super.initState();
    _subscriptions.add(_bridge.events.listen(_event));
    _subscriptions.add(
      _bridge.discoveredDevices.listen((device) {
        if (mounted) setState(() => _devices[device.id] = device);
      }),
    );
    _subscriptions.add(
      _bridge.connectionStates.listen((state) {
        if (!mounted) return;
        setState(() {
          _connection = state;
          if (state == BridgeConnectionState.connected) _scanning = false;
          if (state == BridgeConnectionState.disconnected) _clearUnit();
        });
      }),
    );
    _subscriptions.add(
      _bridge.transferProgress.listen((progress) {
        if (mounted && !_cancelling && _transfer?.id == progress.transferId) {
          setState(() => _progress = progress);
        }
      }),
    );
    unawaited(_run('Reading native setup', _load));
  }

  Future<void> _load() async {
    if (mounted) setState(() => _recoveryKnown = false);
    final revision = _availabilityRevision;
    final platform = await _bridge.getPlatformVersion();
    final availability = await _bridge.getAvailability();
    if (mounted) {
      setState(() {
        _platform = platform;
        // A radio event arriving during this read is newer than its snapshot.
        if (revision == _availabilityRevision) _availability = availability;
        if (revision == _availabilityRevision && !availability.sdkAvailable) {
          _status = 'Run this example on a supported physical device to connect to glasses.';
        }
      });
    }
    await _refreshRecovery();
  }

  void _event(BridgeEvent event) {
    if (!mounted) return;
    setState(() {
      switch (event) {
        case DeviceDiscovered():
          _appendLog(
            'Discovered ${event.device.name ?? 'unnamed device'} (${event.device.id}).',
          );
        case ScanStopped():
          _scanning = false;
          _appendLog('Scan stopped.');
        case ConnectionChanged():
          _appendLog('Connection: ${event.state.name}.');
        case BluetoothChanged():
          _availabilityRevision++;
          _status = 'Bluetooth: ${event.state}';
          _appendLog(_status);
          _availability =
              null; // Refresh before relying on cached radio/permission state.
        case BatteryChanged():
          _battery = event.battery;
          _appendLog(
            'Battery: ${event.battery.percent}%, charging ${event.battery.charging}.',
          );
        case MediaChanged():
          _status =
              'On glasses: ${event.summary.photos} photos, ${event.summary.videos} videos, ${event.summary.audio} audio.';
          _appendLog(_status);
        case PhotoReady():
          _image = event.image;
          _imageLabel = event.image == null
              ? null
              : 'QCSDK direct photo (${event.image!.length} bytes)';
          _status = event.image == null
              ? 'The glasses reported a photo ready. Retrieve its thumbnail or download media.'
              : 'QCSDK supplied a photo payload. Inspect the image and compare it with the captured scene.';
          _appendLog(
            event.image == null
                ? 'Photo ready; no direct bytes.'
                : 'Photo ready; ${event.image!.length} bytes.',
          );
        case VoiceButton():
          _status = event.pressed
              ? 'Glasses voice button pressed.'
              : 'Glasses voice button released.';
          _appendLog(_status);
        case TransferProgress():
          break; // The derived transferProgress stream owns the progress indicator.
        case MaintenanceChanged():
          _recoveryRevision++;
          _status = event.status.message ?? event.status.phase;
          if (event.status.requiresRecovery) {
            // A reported recovery requirement locks ordinary work at once.
            _recovery = event.status;
            _recoveryKnown = true;
          }
          _appendLog(
            'Maintenance ${event.status.phase}: ${event.status.message ?? ''}',
          );
        case BridgeFailure():
          _error = '${event.error}';
          _appendLog('Native event failure: ${event.error}');
      }
    });
    // Other statuses can follow a cleared journal; a fresh read decides the lock.
    if (event is MaintenanceChanged && !event.status.requiresRecovery) {
      unawaited(_rereadRecovery());
    }
  }

  Future<void> _rereadRecovery() async {
    try {
      await _refreshRecovery();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = '$error';
          _appendLog('Recovery read failed: $error');
        });
      }
    }
  }

  void _clearUnit() {
    _unitGeneration++;
    _deviceId = null;
    _info = null;
    _infoReadAt = null;
    _mac = null;
    _battery = null;
    _image = null;
    _imageLabel = null;
    _scanning = false;
    _transfer = null;
    _progress = null;
  }

  void _appendLog(String message) {
    _log.add({
      'at': DateTime.now().toUtc().toIso8601String(),
      'deviceId': _deviceId,
      'message': message,
    });
    if (_log.length > 100) _log.removeAt(0);
  }

  void _say(String message) {
    if (mounted) {
      setState(() {
        _status = message;
        _appendLog(message);
      });
    }
  }

  Map<String, Object?> _snapshot() => {
    'capturedAt': DateTime.now().toUtc().toIso8601String(),
    'platform': _platform,
    'deviceId': _deviceId,
    'connection': _connection.name,
    'diagnosticMac': _mac,
    'versionsReadAt': _infoReadAt,
    'versions': _info == null
        ? null
        : {
            'hardware': _info!.hardware,
            'firmware': _info!.firmware,
            'wifiHardware': _info!.wifiHardware,
            'wifiFirmware': _info!.wifiFirmware,
          },
    'battery': _battery == null
        ? null
        : {'percent': _battery!.percent, 'charging': _battery!.charging},
    'commands': _availability?.commands.map((c) => c.name).toList(),
    'maintenance': _recovery == null
        ? null
        : {
            'id': _recovery!.id,
            'profileId': _recovery!.profileId,
            'deviceId': _recovery!.deviceId,
            'phase': _recovery!.phase,
            'requiresRecovery': _recovery!.requiresRecovery,
          },
    'events': List<Map<String, Object?>>.of(_log),
  };

  Future<void> _refreshRecovery() async {
    final revision = _recoveryRevision;
    if (mounted) setState(() => _recoveryKnown = false);
    final value = await _bridge.getRecoveryStatus();
    if (mounted && revision == _recoveryRevision) {
      setState(() {
        _recovery = value;
        _recoveryKnown = true;
      });
    }
  }

  Future<void> _readVersions() async {
    final generation = _unitGeneration;
    final value = await _bridge.getDeviceInfo();
    if (!mounted || generation != _unitGeneration) return;
    setState(() {
      _info = value;
      _infoReadAt = DateTime.now().toUtc().toIso8601String();
    });
    _say(
      'Bluetooth hardware ${value.hardware}; firmware ${value.firmware}; Wi-Fi hardware ${value.wifiHardware}; firmware ${value.wifiFirmware}.',
    );
  }

  Future<void> _run(String label, Future<void> Function() action) async {
    if (_busy != null) return;
    setState(() {
      _busy = label;
      _error = null;
    });
    try {
      await action();
      if (mounted) setState(() => _appendLog('$label returned without error.'));
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _appendLog('$label failed: $e');
        });
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _permissions() async {
    final revision = _availabilityRevision;
    final value = await _bridge.requestPermissions(mediaTransfer: true);
    if (mounted && revision == _availabilityRevision) {
      setState(() {
        _availability = value;
        _status = value.ready
            ? _recoveryKnown && _recovery == null
                  ? 'Ready to scan.'
                  : 'Permissions ready. Inspect the maintenance recovery state before device work.'
            : 'Bluetooth: ${value.bluetoothState}. Missing permissions: ${value.missingPermissions.join(', ')}';
      });
    }
  }

  Future<void> _scan() async {
    if (_scanning) {
      await _bridge.stopScan();
      return;
    }
    setState(() {
      _devices.clear();
      _scanning = true;
    });
    try {
      await _bridge.startScan();
    } catch (_) {
      if (mounted) setState(() => _scanning = false);
      rethrow;
    }
  }

  Future<void> _sync() async {
    final generation = _unitGeneration;
    final transfer = await _bridge.beginMediaTransfer();
    if (!mounted || generation != _unitGeneration) {
      await transfer.close();
      return;
    }
    if (mounted) {
      setState(() {
        _transfer = transfer;
        _status = '${transfer.files.length} media files available.';
      });
    }
    Object? downloadError;
    try {
      for (final name in transfer.files) {
        if (!mounted || _cancelling || _transfer?.id != transfer.id) break;
        final file = await transfer.download(name);
        if (mounted && !_cancelling && _transfer?.id == transfer.id) {
          setState(() {
            _downloads.removeWhere((f) => f.path == file.path);
            _downloads.add(file);
            _status = 'Saved ${file.name} (${file.bytes} bytes).';
          });
        }
      }
    } catch (e) {
      downloadError = e;
      rethrow;
    } finally {
      try {
        await transfer.close();
      } catch (e) {
        if (downloadError == null) rethrow;
        if (mounted) setState(() => _status = 'Transfer cleanup: $e');
      } finally {
        if (mounted && _transfer?.id == transfer.id) {
          setState(() {
            _transfer = null;
            _progress = null;
          });
        }
      }
    }
  }

  Future<void> _openMedia() async {
    final generation = _unitGeneration;
    final transfer = await _bridge.beginMediaTransfer();
    if (!mounted || generation != _unitGeneration) {
      await transfer.close();
      return;
    }
    setState(() {
      _transfer = transfer;
      _progress = null;
    });
    _say(
      '${transfer.files.length} media files available. Close the session before using device controls.',
    );
  }

  Future<void> _download(String name) async {
    final transfer = _transfer!;
    final file = await transfer.download(name);
    if (!mounted || _cancelling || _transfer?.id != transfer.id) return;
    setState(() {
      _downloads.removeWhere((f) => f.path == file.path);
      _downloads.add(file);
    });
    _say('Saved ${file.name} (${file.bytes} bytes).');
  }

  Future<void> _cancel() async {
    if (_cancelling) return;
    setState(() => _cancelling = true);
    try {
      if (_transfer != null) {
        await _transfer!.close();
      } else {
        await _bridge.disconnect();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _appendLog('Cancel / disconnect failed: $e');
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _cancelling = false;
          _transfer = null;
          _progress = null;
        });
      }
    }
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    unawaited(
      _bridge.dispose().catchError((Object error) {
        debugPrint('CyanBridge disposal failed: $error');
      }),
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final connected = _connection == BridgeConnectionState.connected;
    final ready = _availability?.ready == true;
    final enabled =
        connected &&
        ready &&
        _busy == null &&
        !_cancelling &&
        _transfer == null &&
        !_scanning &&
        _recoveryKnown &&
        _recovery == null;
    final theme = Theme.of(context);
    Widget action(
      String label,
      Future<void> Function() callback, {
      bool available = true,
      DeviceCommand? command,
    }) => OutlinedButton(
      onPressed:
          available &&
              _busy == null &&
              !_cancelling &&
              (command == null ||
                  _availability?.commands.contains(command) == true)
          ? () => _run(label, callback)
          : null,
      child: Text(label),
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'CyanBridge Example',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'Smart glasses compatibility',
            icon: const Icon(Icons.table_chart_outlined),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const CompatibilityPage()),
            ),
          ),
          IconButton(
            tooltip: 'Physical validation guide',
            icon: const Icon(Icons.fact_check_outlined),
            onPressed: _busy == null && _transfer == null
                ? () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) =>
                          ValidationPage(run: _validation, snapshot: _snapshot),
                    ),
                  )
                : null,
          ),
          IconButton(
            tooltip: 'Firmware and live preview',
            icon: const Icon(Icons.build_outlined),
            onPressed: _busy == null && _transfer == null && !_scanning
                ? () => _run('Maintenance', () async {
                    await Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) =>
                            MaintenancePage(initialConnection: _connection),
                      ),
                    );
                    if (mounted) await _refreshRecovery();
                  })
                : null,
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'HeyCyan device SDK',
                  style: theme.textTheme.headlineSmall,
                ),
                const SizedBox(height: 12),
                Text(
                  _platform == null
                      ? 'Reading native platform…'
                      : 'Running on $_platform',
                ),
                if (_availability?.sdkAvailable == false)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      _availability!.reason ?? 'Vendor SDK unavailable.',
                    ),
                  ),
                Text('Connection: ${_connection.name}'),
                if (_availability == null)
                  const Text(
                    'Refresh capabilities to read current radio and permission readiness.',
                  )
                else if (!_availability!.ready && _availability!.sdkAvailable)
                  Text(
                    'Bluetooth: ${_availability!.bluetoothState}. Missing permissions: ${_availability!.missingPermissions.join(', ')}',
                  ),
                if (_deviceId != null)
                  SelectableText('Selected unit: $_deviceId'),
                if (_recovery != null)
                  Text(
                    'Maintenance lock: ${_recovery!.phase}. Unit: ${_recovery!.deviceId}; profile: ${_recovery!.profileId}; journal: ${_recovery!.id}. Open Firmware and live preview to inspect or reconcile it.',
                  ),
                if (!_recoveryKnown)
                  const Text(
                    'Recovery state has not been read. Refresh capabilities before using device controls.',
                  ),
                if (_battery != null)
                  Text(
                    'Battery: ${_battery!.percent}%${_battery!.charging ? ' · charging' : ''}',
                  ),
                const SizedBox(height: 12),
                if (_error != null) ...[
                  Semantics(
                    liveRegion: true,
                    child: SelectableText(
                      _error!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                  TextButton(
                    onPressed: _busy == null
                        ? () => _run('Retry setup', _load)
                        : null,
                    child: const Text('Retry setup'),
                  ),
                ],
                Semantics(liveRegion: true, child: Text(_status)),
                if (_busy != null) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                  Text(_busy!),
                ],
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    action(
                      'Grant permissions',
                      _permissions,
                      available: _availability?.sdkAvailable == true,
                    ),
                    action('Refresh capabilities', _load),
                    action(
                      'Initialize SDK',
                      () async {
                        await _bridge.initialize();
                        _say('SDK initialized for this engine.');
                      },
                      available:
                          _availability?.ready == true &&
                          !connected &&
                          !_scanning &&
                          _recoveryKnown &&
                          _recovery == null,
                    ),
                    action(
                      'Dispose SDK',
                      () async {
                        await _bridge.dispose();
                        if (mounted) {
                          setState(() {
                            _clearUnit();
                            _connection = BridgeConnectionState.disconnected;
                          });
                        }
                        await _load();
                        _say(
                          'SDK ownership released. Initialize or scan explicitly to use it again.',
                        );
                      },
                      available:
                          _availability?.sdkAvailable == true &&
                          _transfer == null &&
                          _recoveryKnown &&
                          _recovery == null,
                    ),
                    action(
                      _scanning ? 'Stop scan' : 'Scan',
                      _scan,
                      available:
                          (_scanning || ready) &&
                          _recoveryKnown &&
                          _recovery == null &&
                          _connection == BridgeConnectionState.disconnected,
                    ),
                    if (_recovery != null)
                      action(
                        'Reconnect recovery unit',
                        () async {
                          final id = _recovery!.deviceId;
                          setState(() => _deviceId = id);
                          await _bridge.connect(id);
                        },
                        available:
                            ready &&
                            _recoveryKnown &&
                            _connection == BridgeConnectionState.disconnected,
                      ),
                    OutlinedButton(
                      onPressed:
                          _connection != BridgeConnectionState.disconnected &&
                              _recovery == null &&
                              _recoveryKnown &&
                              !_cancelling
                          ? _cancel
                          : null,
                      child: Text(
                        _transfer != null ? 'Cancel transfer' : 'Disconnect',
                      ),
                    ),
                  ],
                ),
                if (_devices.isNotEmpty) ...[
                  const Divider(height: 32),
                  Text(
                    'Discovered devices',
                    style: theme.textTheme.titleMedium,
                  ),
                  for (final device in _devices.values)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(device.name ?? 'Unnamed device'),
                      subtitle: Text('${device.id}\n${device.rssi} dBm'),
                      isThreeLine: true,
                      onTap:
                          _busy == null &&
                              !_cancelling &&
                              ready &&
                              _recoveryKnown &&
                              _recovery == null &&
                              _connection == BridgeConnectionState.disconnected
                          ? () => _run('Connecting', () async {
                              setState(() => _deviceId = device.id);
                              await _bridge.connect(device.id);
                            })
                          : null,
                    ),
                ],
                const Divider(height: 32),
                Text('Device controls', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    action(
                      'Battery',
                      () async {
                        final generation = _unitGeneration;
                        final value = await _bridge.getBattery();
                        if (mounted && generation == _unitGeneration) {
                          setState(() => _battery = value);
                          _say(
                            'Battery read: ${value.percent}%, charging ${value.charging}.',
                          );
                        }
                      },
                      available: enabled,
                      command: DeviceCommand.battery,
                    ),
                    action(
                      'Versions',
                      _readVersions,
                      available: enabled,
                      command: DeviceCommand.deviceInfo,
                    ),
                    action(
                      'Sync time',
                      () async {
                        await _bridge.syncTime();
                        if (mounted) {
                          setState(
                            () => _status =
                                'Device acknowledged time synchronization.',
                          );
                        }
                      },
                      available: enabled,
                      command: DeviceCommand.syncTime,
                    ),
                    action(
                      'Take photo',
                      () async {
                        await _bridge.takePhoto();
                        if (mounted) {
                          setState(
                            () => _status = 'Photo command acknowledged. Download media to retrieve the file.',
                          );
                        }
                      },
                      available: enabled,
                      command: DeviceCommand.takePhoto,
                    ),
                    action(
                      'Take AI photo',
                      () async {
                        await _bridge.takeAiPhoto();
                        _say(
                          'AI photo command acknowledged. Watch for photo-ready bytes or retrieve the thumbnail.',
                        );
                      },
                      available: enabled,
                      command: DeviceCommand.takeAiPhoto,
                    ),
                    action(
                      'Read thumbnail',
                      () async {
                        final generation = _unitGeneration;
                        final image = await _bridge.getThumbnail();
                        if (mounted && generation == _unitGeneration) {
                          setState(() {
                            _image = image;
                            _imageLabel =
                                'BLE thumbnail (${image.length} bytes)';
                          });
                        }
                      },
                      available: enabled,
                      command: DeviceCommand.thumbnail,
                    ),
                    for (final item
                        in <(String, DeviceCommand, Future<void> Function())>[
                          (
                            'Start video',
                            DeviceCommand.startVideo,
                            _bridge.startVideoRecording,
                          ),
                          (
                            'Stop video',
                            DeviceCommand.stopVideo,
                            _bridge.stopVideoRecording,
                          ),
                          (
                            'Start audio',
                            DeviceCommand.startAudio,
                            _bridge.startAudioRecording,
                          ),
                          (
                            'Stop audio',
                            DeviceCommand.stopAudio,
                            _bridge.stopAudioRecording,
                          ),
                        ])
                      action(
                        item.$1,
                        () async {
                          await item.$3();
                          _say(
                            '${item.$1} acknowledged; verify actual device behavior.',
                          );
                        },
                        available: enabled,
                        command: item.$2,
                      ),
                    action(
                      'Media counts',
                      () async {
                        final value = await _bridge.getMediaSummary();
                        if (mounted) {
                          setState(
                            () => _status =
                                '${value.photos} photos, ${value.videos} videos, ${value.audio} audio files.',
                          );
                        }
                      },
                      available: enabled,
                      command: DeviceCommand.mediaSummary,
                    ),
                    action(
                      'Download media',
                      _sync,
                      available:
                          enabled && _availability?.mediaTransfer == true,
                    ),
                    action(
                      'Open media session',
                      _openMedia,
                      available:
                          enabled && _availability?.mediaTransfer == true,
                    ),
                  ],
                ),
                if (_transfer != null) ...[
                  Text(
                    'Active media session: ${_transfer!.id} · ${_transfer!.files.length} files',
                  ),
                  OutlinedButton(
                    onPressed: !_cancelling ? _cancel : null,
                    child: const Text('Close / cancel media session'),
                  ),
                  for (final name in _transfer!.files)
                    ListTile(
                      title: Text(name),
                      trailing: const Icon(Icons.download_outlined),
                      onTap: _busy == null && !_cancelling
                          ? () => _run('Download $name', () => _download(name))
                          : null,
                    ),
                ],
                if (_image != null) ...[
                  Text(_imageLabel ?? 'Device image'),
                  Semantics(
                    label: _imageLabel,
                    image: true,
                    child: Image.memory(
                      _image!,
                      height: 220,
                      fit: BoxFit.contain,
                      cacheWidth: 1024,
                      errorBuilder: (_, error, stack) => const Text(
                        'Image bytes could not be decoded. Record this result; no replacement image is supplied.',
                      ),
                    ),
                  ),
                ],
                const Divider(height: 32),
                Text('Device modes', style: theme.textTheme.titleMedium),
                const Text(
                  'These commands change glasses modes. Phone audio, speech recognition and translation are host responsibilities. Use explicit stop commands even after an uncertain start.',
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    action(
                      'Diagnostic MAC',
                      () async {
                        final generation = _unitGeneration;
                        final value = await _bridge.getDeviceMacAddress();
                        if (!mounted || generation != _unitGeneration) return;
                        setState(() => _mac = value);
                        _say(
                          'Vendor diagnostic MAC: $value. Keep the scanned connection ID for approval.',
                        );
                      },
                      available: enabled,
                      command: DeviceCommand.deviceMacAddress,
                    ),
                    for (final item
                        in <(String, DeviceCommand, Future<void> Function())>[
                          (
                            'Find device',
                            DeviceCommand.findDevice,
                            _bridge.findDevice,
                          ),
                          (
                            'Start recognition',
                            DeviceCommand.startSpeechRecognition,
                            _bridge.startSpeechRecognition,
                          ),
                          (
                            'Stop recognition',
                            DeviceCommand.stopSpeechRecognition,
                            _bridge.stopSpeechRecognition,
                          ),
                          (
                            'Start speaking',
                            DeviceCommand.startSpeaking,
                            _bridge.startSpeaking,
                          ),
                          (
                            'Stop speaking',
                            DeviceCommand.stopSpeaking,
                            _bridge.stopSpeaking,
                          ),
                          (
                            'Start translation',
                            DeviceCommand.startTranslation,
                            _bridge.startTranslation,
                          ),
                          (
                            'Stop translation',
                            DeviceCommand.stopTranslation,
                            _bridge.stopTranslation,
                          ),
                        ])
                      action(
                        item.$1,
                        () async {
                          await item.$3();
                          _say(
                            '${item.$1} acknowledged; record observed behavior separately.',
                          );
                        },
                        available: enabled,
                        command: item.$2,
                      ),
                  ],
                ),
                const Divider(height: 32),
                DeviceSettings(
                  key: ValueKey(_unitGeneration),
                  bridge: _bridge,
                  commands: _availability?.commands ?? {},
                  enabled: enabled,
                  run: _run,
                  result: _say,
                ),
                if (_progress != null) ...[
                  const SizedBox(height: 12),
                  Text('${_progress!.fileName}: ${_progress!.bytes} bytes'),
                  LinearProgressIndicator(value: _progress!.fraction),
                ],
                if (_downloads.isNotEmpty) ...[
                  const Divider(height: 32),
                  Text('Downloaded files', style: theme.textTheme.titleMedium),
                  for (final file in _downloads)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: SelectableText(
                        '${file.name} · ${file.bytes} bytes\n${file.path}',
                      ),
                    ),
                ],
                const SizedBox(height: 24),
                ExpansionTile(
                  title: const Text('Capabilities and recent observations'),
                  children: [
                    SelectableText(
                      'Bluetooth: ${_availability?.bluetoothState ?? 'refresh required'}\nMissing permissions: ${_availability?.missingPermissions.join(', ') ?? 'unknown'}\nSupported commands: ${_availability?.commands.map((c) => c.name).join(', ') ?? 'unknown'}',
                    ),
                    for (final entry in _log.reversed)
                      ListTile(
                        dense: true,
                        title: Text('${entry['message']}'),
                        subtitle: Text('${entry['at']}'),
                      ),
                  ],
                ),
                const Text(
                  'Files remain in this app’s private storage. No files are deleted from the glasses. Pair Classic Bluetooth audio separately in system settings if needed.',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
