// SPDX-License-Identifier: Apache-2.0
/// Native HeyCyan device control and media transfer for Android and iOS.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import 'src/generated/cyan_bridge.g.dart';
import 'src/models.dart';
export 'src/models.dart';
export 'src/preview_view.dart';

/// Facades in one Flutter engine share one native session and event stream.
/// Subscribe before starting an operation. Reconnects and permission prompts are explicit.
class CyanBridge {
  /// Create a bridge facade sharing this engine’s native session.
  const CyanBridge();
  static const MethodChannel _channel = MethodChannel(
    'com.devsolux.cyanbridge/methods',
  );
  static final CyanBridgeHostApi _host = CyanBridgeHostApi();
  static final _Events _eventHub = _Events();

  /// Broadcast native events. Subscribe before starting device operations.
  Stream<BridgeEvent> get events {
    CyanBridgeFlutterApi.setUp(_eventHub);
    return _eventHub.controller.stream;
  }

  /// Discovery results derived from the shared event stream.
  Stream<GlassesDevice> get discoveredDevices => events
      .where((e) => e is DeviceDiscovered)
      .cast<DeviceDiscovered>()
      .map((e) => e.device);

  /// Connection transitions derived from the shared event stream.
  Stream<BridgeConnectionState> get connectionStates => events
      .where((e) => e is ConnectionChanged)
      .cast<ConnectionChanged>()
      .map((e) => e.state);

  /// Throttled per-file progress, identified by transfer session.
  Stream<TransferProgress> get transferProgress =>
      events.where((e) => e is TransferProgress).cast<TransferProgress>();

  /// Registration diagnostic; does not initialize Bluetooth or request permissions.
  Future<String> getPlatformVersion() async {
    final Object? response = await _channel.invokeMethod<Object?>(
      'getPlatformVersion',
    );
    if (response is! String || response.trim().isEmpty) {
      throw PlatformException(
        code: 'invalid_response',
        message: 'CyanBridge returned an invalid platform version.',
      );
    }
    return response;
  }

  /// Read SDK capability, permission, and Bluetooth state without prompting.
  Future<BridgeAvailability> getAvailability() async =>
      _availability(await _call(_host.getAvailability));

  /// Explicitly request Bluetooth permissions and optionally Wi-Fi transfer permissions.
  Future<BridgeAvailability> requestPermissions({
    /// Include Wi-Fi permissions needed for media transfer.
    bool mediaTransfer = false,
  }) async =>
      _availability(await _call(() => _host.requestPermissions(mediaTransfer)));

  /// Claim the native SDK for this engine after the host grants permissions.
  Future<void> initialize() {
    _eventHub;
    return _call(_host.initialize);
  }

  /// Start discovery with a bounded timeout between one and 120 seconds.
  Future<void> startScan({
    Duration timeout = const Duration(seconds: 15),
  }) async {
    _timeout(timeout);
    _eventHub;
    await _call(() => _host.startScan(timeout.inMilliseconds));
  }

  /// Stop the active discovery operation.
  Future<void> stopScan() => _call(_host.stopScan);

  /// Connect to an opaque discovered identifier and await vendor SDK readiness.
  Future<void> connect(
    String deviceId, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    _timeout(timeout);
    _eventHub;
    if (deviceId.trim().isEmpty) {
      throw ArgumentError.value(deviceId, 'deviceId');
    }
    await _call(() => _host.connect(deviceId, timeout.inMilliseconds));
  }

  /// Cancel operations and disconnect; observe connectionStates before reconnecting.
  Future<void> disconnect() => _call(_host.disconnect);

  /// Read versions from the connected glasses.
  Future<GlassesDeviceInfo> getDeviceInfo() async {
    final v = _required((await _execute(DeviceCommand.deviceInfo)).info);
    return GlassesDeviceInfo(
      hardware: v.hardware,
      firmware: v.firmware,
      wifiHardware: v.wifiHardware,
      wifiFirmware: v.wifiFirmware,
    );
  }

  /// Read battery percentage and charging state.
  Future<GlassesBattery> getBattery() async =>
      _battery(_required((await _execute(DeviceCommand.battery)).battery));

  /// Read the vendor-reported Bluetooth MAC address.
  /// Android reports its Classic Bluetooth address. This is diagnostic data,
  /// not the opaque connection ID or authority for hardware acceptance.
  Future<String> getDeviceMacAddress() async {
    final value = _required(
      (await _execute(DeviceCommand.deviceMacAddress)).address,
    );
    if (!RegExp(r'^[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}$').hasMatch(value)) {
      throw const CyanBridgeException(
        'invalid_response',
        'Invalid device MAC.',
      );
    }
    return value.toUpperCase();
  }

  /// Ask the glasses to signal their location; the host chooses when to do so.
  Future<void> findDevice() async {
    await _execute(DeviceCommand.findDevice);
  }

  /// Enter the glasses' recognition mode. Host speech processing is separate.
  Future<void> startSpeechRecognition() async {
    await _execute(DeviceCommand.startSpeechRecognition);
  }

  /// Leave the glasses' recognition mode.
  Future<void> stopSpeechRecognition() async {
    await _execute(DeviceCommand.stopSpeechRecognition);
  }

  /// Enter the glasses' playback mode; this does not route phone audio.
  Future<void> startSpeaking() async {
    await _execute(DeviceCommand.startSpeaking);
  }

  /// Leave the glasses' playback mode.
  Future<void> stopSpeaking() async {
    await _execute(DeviceCommand.stopSpeaking);
  }

  /// Enter the glasses' translation mode. Host translation is separate.
  Future<void> startTranslation() async {
    await _execute(DeviceCommand.startTranslation);
  }

  /// Leave the glasses' translation mode.
  Future<void> stopTranslation() async {
    await _execute(DeviceCommand.stopTranslation);
  }

  /// Read QCSDK's Bluetooth switch on iOS; distinct from phone radio permission.
  /// Check availability first. Android's supplied SDK has no verified readback.
  Future<bool> getDeviceBluetoothEnabled() async => _required(
    (await _execute(DeviceCommand.getDeviceBluetoothEnabled)).enabled,
  );

  /// Explicitly change QCSDK's Bluetooth switch on iOS. Disabling it can disconnect
  /// before acknowledgement; that outcome is reported as an error.
  Future<void> setDeviceBluetoothEnabled(bool enabled) async {
    await _execute(DeviceCommand.setDeviceBluetoothEnabled, enabled: enabled);
  }

  /// Send one acknowledged voice heartbeat on iOS. The host owns scheduling.
  /// Android's write-only heartbeat cannot provide the same acknowledgement.
  Future<void> sendVoiceHeartbeat() async {
    await _execute(DeviceCommand.sendVoiceHeartbeat);
  }

  /// Send a QCSDK speaking-state hint on iOS; no speech service is started.
  Future<void> setAiSpeakMode(AiSpeakMode mode) async {
    await _execute(DeviceCommand.setAiSpeakMode, aiSpeakMode: mode.code);
  }

  /// Synchronize the connected glasses clock with the current phone time.
  Future<void> syncTime() async {
    await _execute(DeviceCommand.syncTime);
  }

  /// Read counts of media currently stored on the glasses.
  Future<GlassesMediaSummary> getMediaSummary() async =>
      _media(_required((await _execute(DeviceCommand.mediaSummary)).media));

  /// Device acknowledgement does not mean a photo file has been downloaded.
  Future<void> takePhoto() async {
    await _execute(DeviceCommand.takePhoto);
  }

  /// Request AI-photo mode; observe PhotoReady before retrieving a thumbnail.
  Future<void> takeAiPhoto() async {
    await _execute(DeviceCommand.takeAiPhoto);
  }

  /// Request on-glasses video recording and await acknowledgement.
  Future<void> startVideoRecording() async {
    await _execute(DeviceCommand.startVideo);
  }

  /// Request stopping on-glasses video recording.
  Future<void> stopVideoRecording() async {
    await _execute(DeviceCommand.stopVideo);
  }

  /// Request on-glasses audio recording and await acknowledgement.
  Future<void> startAudioRecording() async {
    await _execute(DeviceCommand.startAudio);
  }

  /// Request stopping on-glasses audio recording.
  Future<void> stopAudioRecording() async {
    await _execute(DeviceCommand.stopAudio);
  }

  /// A bounded BLE thumbnail. Download original media over Wi-Fi.
  Future<Uint8List> getThumbnail() async {
    final image = _required((await _execute(DeviceCommand.thumbnail)).image);
    if (image.isEmpty || image.length > 8 * 1024 * 1024) {
      throw const CyanBridgeException(
        'invalid_response',
        'Invalid thumbnail size.',
      );
    }
    return image;
  }

  /// Read the device volume mode and all supported channel ranges.
  Future<GlassesVolume> getVolume() async {
    final v = _required((await _execute(DeviceCommand.getVolume)).volume);
    if (v.mode < 1 || v.mode > 3) {
      throw const CyanBridgeException(
        'invalid_response',
        'Invalid volume mode.',
      );
    }
    final result = GlassesVolume(
      mode: VolumeMode.values[v.mode - 1],
      music: VolumeRange(min: v.musicMin, max: v.musicMax, current: v.music),
      call: VolumeRange(min: v.callMin, max: v.callMax, current: v.call),
      system: VolumeRange(
        min: v.systemMin,
        max: v.systemMax,
        current: v.system,
      ),
    );
    if (!result.music.isValid ||
        !result.call.isValid ||
        !result.system.isValid) {
      throw const CyanBridgeException(
        'invalid_response',
        'Invalid native volume ranges.',
      );
    }
    return result;
  }

  /// Pass the ranges from [getVolume] unchanged and change only `mode` or
  /// `current`. Dart checks only that each range is internally consistent
  /// (`0 <= min <= current <= max <= 255`) and throws [ArgumentError] otherwise;
  /// it cannot verify that the ranges match the device.
  Future<void> setVolume(GlassesVolume volume) async {
    _checkVolume(volume);
    await _execute(
      DeviceCommand.setVolume,
      volume: NativeVolume(
        mode: volume.mode.index + 1,
        musicMin: volume.music.min,
        musicMax: volume.music.max,
        music: volume.music.current,
        callMin: volume.call.min,
        callMax: volume.call.max,
        call: volume.call.current,
        systemMin: volume.system.min,
        systemMax: volume.system.max,
        system: volume.system.current,
      ),
    );
  }

  /// Read the connected device’s video recording settings.
  Future<RecordingSettings> getVideoSettings() =>
      _getSettings(DeviceCommand.getVideoSettings);

  /// Read the connected device’s audio recording settings.
  Future<RecordingSettings> getAudioSettings() =>
      _getSettings(DeviceCommand.getAudioSettings);

  /// Set video duration and angle within the vendor encoding limits.
  Future<void> setVideoSettings(RecordingSettings settings) =>
      _setSettings(DeviceCommand.setVideoSettings, settings);

  /// Set audio settings. Android accepts only the default (null/zero) angle.
  Future<void> setAudioSettings(RecordingSettings settings) =>
      _setSettings(DeviceCommand.setAudioSettings, settings);

  /// Read whether the glasses voice wakeup feature is enabled.
  Future<bool> getVoiceWakeup() async =>
      _required((await _execute(DeviceCommand.getVoiceWakeup)).enabled);

  /// Enable or disable the glasses voice wakeup feature.
  Future<void> setVoiceWakeup(bool enabled) async {
    await _execute(DeviceCommand.setVoiceWakeup, enabled: enabled);
  }

  /// Read whether wearing detection is enabled.
  Future<bool> getWearingDetection() async =>
      _required((await _execute(DeviceCommand.getWearingDetection)).enabled);

  /// Enable or disable wearing detection.
  Future<void> setWearingDetection(bool enabled) async {
    await _execute(DeviceCommand.setWearingDetection, enabled: enabled);
  }

  /// Enters transfer mode, joins the device network, and retrieves its manifest.
  /// Always close the returned session, but see [MediaTransfer.close] before
  /// letting a close error replace the original failure.
  Future<MediaTransfer> beginMediaTransfer({
    Duration timeout = const Duration(seconds: 60),
  }) async {
    _timeout(timeout);
    _eventHub;
    final value = await _call(
      () => _host.beginMediaTransfer(timeout.inMilliseconds),
    );
    if (value.id.isEmpty ||
        value.files.length > 5000 ||
        value.files.any((name) => !_safeName(name))) {
      return _rejectSession(
        value.id,
        'Invalid transfer manifest.',
        () => _host.endMediaTransfer(value.id),
      );
    }
    return MediaTransfer._(value.id, List.unmodifiable(value.files));
  }

  /// App-bundled validation profile IDs; no profile is approved by the plugin itself.
  Future<List<String>> getValidationProfiles() =>
      _call(_host.getValidationProfiles);

  /// Stage and validate both artifacts against an exact native validation profile.
  /// This holds the device session but sends no flashing commands.
  Future<FirmwareUpdateSession> prepareFirmwareUpdate({
    required String profileId,
    required String wifiPath,
    required String blePath,
  }) async {
    _eventHub;
    if (profileId.trim().isEmpty ||
        !wifiPath.startsWith('/') ||
        !blePath.startsWith('/')) {
      throw ArgumentError(
        'A profile and absolute local artifact paths are required.',
      );
    }
    final value = await _call(
      () => _host.prepareFirmwareUpdate(profileId, wifiPath, blePath),
    );
    final MaintenanceStatus status;
    try {
      status = _maintenance(value);
    } on CyanBridgeException catch (error) {
      return _rejectSession(
        value.id,
        error.message,
        () => _host.cancelFirmwareUpdate(value.id),
      );
    }
    return FirmwareUpdateSession._(status.id, status);
  }

  /// Durable state of an interrupted update or a preview needing external exit.
  Future<MaintenanceStatus?> getRecoveryStatus() async {
    final status = await _call(_host.getRecoveryStatus);
    return status == null ? null : _maintenance(status);
  }

  /// Read fresh versions; an interrupted original pair stays locked until recovery
  /// is explicitly acknowledged. Never replays a flash.
  Future<MaintenanceStatus> reconcileFirmwareUpdate() async =>
      _maintenance(await _call(_host.reconcileFirmwareUpdate));

  /// Explicitly acknowledge performing the profile's validated recovery procedure.
  /// Native checks still require the same operation/device and an exact firmware pair.
  /// Device idle is not independently observed by the SDK.
  Future<MaintenanceStatus> confirmFirmwareRecovery(String id) async {
    if (id.trim().isEmpty) throw ArgumentError.value(id, 'id');
    return _maintenance(await _call(() => _host.confirmFirmwareRecovery(id)));
  }

  /// Attach to an externally activated, validated RTSP stream.
  /// iOS requires the validated hotspot's credentials. No mode command is guessed.
  Future<PreviewSession> beginPreview({
    required String profileId,
    String? ssid,
    String? password,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    _timeout(timeout);
    _eventHub;
    if (profileId.trim().isEmpty) {
      throw ArgumentError.value(profileId, 'profileId');
    }
    final preview = await _call(
      () =>
          _host.beginPreview(profileId, ssid, password, timeout.inMilliseconds),
    );
    if (preview.id.isEmpty || preview.textureId < 0) {
      return _rejectSession(
        preview.id,
        'Invalid preview session.',
        () => _host.endPreview(preview.id),
      );
    }
    return PreviewSession._(preview.id, preview.textureId);
  }

  /// Explicit operator acknowledgement after performing the validated external
  /// preview exit procedure. Fresh device identity/versions are checked natively.
  /// This acknowledgement is not an automatic device-mode observation.
  Future<MaintenanceStatus> confirmPreviewExit(String id) async {
    if (id.trim().isEmpty) throw ArgumentError.value(id, 'id');
    return _maintenance(await _call(() => _host.confirmPreviewExit(id)));
  }

  /// Cancels operations, disconnects, and releases this engine's SDK ownership.
  /// Callers also own and should cancel their event subscriptions.
  Future<void> dispose() => _call(_host.dispose);
  Future<NativeCommandReply> _execute(
    DeviceCommand command, {
    bool? enabled,
    NativeVolume? volume,
    NativeRecordingSettings? recording,
    int? aiSpeakMode,
  }) {
    _eventHub;
    return _call(
      () => _host.execute(
        NativeCommandRequest(
          command: NativeCommand.values.byName(command.name),
          enabled: enabled,
          volume: volume,
          recording: recording,
          aiSpeakMode: aiSpeakMode,
        ),
      ),
    );
  }

  Future<RecordingSettings> _getSettings(DeviceCommand command) async {
    final value = _required((await _execute(command)).recording);
    final angle = value.angle;
    if (value.durationSeconds < 1 ||
        value.durationSeconds > 65535 ||
        (command == DeviceCommand.getVideoSettings && angle == null) ||
        (angle != null && (angle < 0 || angle > 255))) {
      throw const CyanBridgeException(
        'invalid_response',
        'Invalid native recording settings.',
      );
    }
    return RecordingSettings(
      durationSeconds: value.durationSeconds,
      angle: value.angle,
    );
  }

  Future<void> _setSettings(
    DeviceCommand command,
    RecordingSettings value,
  ) async {
    final angle = value.angle;
    if (value.durationSeconds < 1 ||
        value.durationSeconds > 65535 ||
        (angle != null && (angle < 0 || angle > 255))) {
      throw ArgumentError('Invalid recording duration or angle.');
    }
    await _execute(
      command,
      recording: NativeRecordingSettings(
        durationSeconds: value.durationSeconds,
        angle: value.angle,
      ),
    );
  }

  static Future<T> _call<T>(Future<T> Function() operation) async {
    try {
      return await operation();
    } on PlatformException catch (e) {
      throw CyanBridgeException(
        e.code,
        e.message ?? 'Native operation failed.',
        e.details,
      );
    }
  }

  /// Reject a malformed reply after best-effort release of the native session it
  /// may have opened; a cleanup failure is attached as details.
  static Future<Never> _rejectSession(
    String id,
    String message,
    Future<Object?> Function() cleanup,
  ) async {
    Object? cleanupError;
    if (id.isNotEmpty) {
      try {
        await _call(cleanup);
      } on CyanBridgeException catch (error) {
        cleanupError = error.toString();
      }
    }
    throw CyanBridgeException('invalid_response', message, cleanupError);
  }

  static void _timeout(Duration value) {
    if (value.inMilliseconds < 1000 || value.inMilliseconds > 120000) {
      throw ArgumentError.value(
        value,
        'timeout',
        'Must be between 1 and 120 seconds.',
      );
    }
  }
}

/// An exclusive Wi-Fi transfer session; always close it when finished.
final class MediaTransfer {
  MediaTransfer._(this.id, this.files);

  /// Opaque platform or transfer-session identifier.
  final String id;

  /// Immutable ordered filenames reported by the device manifest.
  final List<String> files;
  Future<void>? _closing;

  /// Download a filename from this session’s manifest to persistent app-private storage.
  Future<DownloadedMedia> download(String name) async {
    if (_closing != null) throw StateError('Transfer is closed.');
    if (!files.contains(name) || !_safeName(name)) {
      throw ArgumentError.value(
        name,
        'name',
        'Must be a filename from this manifest.',
      );
    }
    final value = await CyanBridge._call(
      () => CyanBridge._host.downloadMedia(id, name),
    );
    if (value.path.isEmpty || value.bytes <= 0 || value.name != name) {
      throw const CyanBridgeException(
        'invalid_response',
        'Invalid downloaded file.',
      );
    }
    return DownloadedMedia(
      name: value.name,
      path: value.path,
      bytes: value.bytes,
    );
  }

  /// Stops the transfer, cancels a pending download, and releases the network.
  /// If native already ended the session, for example after `network_lost` or
  /// `disconnected`, this reports `invalid_transfer`. When closing after a
  /// failure, keep that original error instead of the close error.
  Future<void> close() => _closing ??= CyanBridge._call(
    () => CyanBridge._host.endMediaTransfer(id),
  );
}

T _required<T>(T? value) =>
    value ??
    (throw const CyanBridgeException(
      'invalid_response',
      'Missing native response field.',
    ));
bool _safeName(String value) =>
    value.isNotEmpty &&
    utf8.encode(value).length <= 255 &&
    value != '.' &&
    value != '..' &&
    !RegExp(r'[/\\\x00-\x1f\x7f]').hasMatch(value);
void _checkVolume(GlassesVolume value) {
  if (!value.music.isValid || !value.call.isValid || !value.system.isValid) {
    throw ArgumentError(
      'Volume values must lie within their device-reported ranges.',
    );
  }
}

GlassesBattery _battery(NativeBattery value) {
  if (value.percent < 0 || value.percent > 100) {
    throw const CyanBridgeException(
      'invalid_response',
      'Invalid battery percentage.',
    );
  }
  return GlassesBattery(percent: value.percent, charging: value.charging);
}

GlassesMediaSummary _media(NativeMediaSummary value) {
  if (value.photos < 0 || value.videos < 0 || value.audio < 0) {
    throw const CyanBridgeException(
      'invalid_response',
      'Invalid media counts.',
    );
  }
  return GlassesMediaSummary(
    photos: value.photos,
    videos: value.videos,
    audio: value.audio,
  );
}

BridgeAvailability _availability(NativeAvailability value) =>
    BridgeAvailability(
      sdkAvailable: value.sdkAvailable,
      bluetoothState: value.bluetoothState,
      missingPermissions: value.missingPermissions,
      commands: value.commands
          .map((c) => DeviceCommand.values.byName(c.name))
          .toSet(),
      mediaTransfer: value.mediaTransfer,
      reason: value.reason,
    );

final class _Events implements CyanBridgeFlutterApi {
  _Events() {
    CyanBridgeFlutterApi.setUp(this);
  }
  final controller = StreamController<BridgeEvent>.broadcast();
  @override
  Future<void> onEvent(NativeEvent event) async {
    try {
      final BridgeEvent value = switch (event.kind) {
        NativeEventKind.discovered => DeviceDiscovered(
          GlassesDevice(
            id: _required(event.device).id,
            name: event.device!.name,
            rssi: event.device!.rssi,
          ),
        ),
        NativeEventKind.scanStopped => const ScanStopped(),
        NativeEventKind.connection => ConnectionChanged(
          BridgeConnectionState.values.byName(_required(event.connection).name),
        ),
        NativeEventKind.bluetooth => BluetoothChanged(_required(event.message)),
        NativeEventKind.battery => BatteryChanged(
          _battery(_required(event.battery)),
        ),
        NativeEventKind.mediaChanged => MediaChanged(
          _media(_required(event.media)),
        ),
        NativeEventKind.photoReady => _photoReady(event.image),
        NativeEventKind.voiceButton => _voiceButton(event.code),
        NativeEventKind.transferProgress => _progress(event),
        NativeEventKind.maintenance => MaintenanceChanged(
          _maintenance(_required(event.maintenance)),
        ),
        NativeEventKind.error => BridgeFailure(
          CyanBridgeException(
            event.code ?? 'native_error',
            event.message ?? 'Native operation failed.',
          ),
        ),
      };
      controller.add(value);
    } on CyanBridgeException catch (e) {
      controller.add(BridgeFailure(e));
    } on Object catch (e) {
      // An undecodable frame, such as an unknown enum name, must stay visible.
      controller.add(
        BridgeFailure(
          CyanBridgeException(
            'invalid_response',
            'Invalid native event.',
            '$e',
          ),
        ),
      );
    }
  }
}

VoiceButton _voiceButton(String? code) => switch (code) {
  'pressed' => const VoiceButton(true),
  'released' => const VoiceButton(false),
  _ => throw const CyanBridgeException(
    'invalid_response',
    'Invalid voice button state.',
  ),
};

TransferProgress _progress(NativeEvent event) {
  final id = _required(event.transferId);
  final name = _required(event.fileName);
  final bytes = _required(event.bytes);
  if (id.isEmpty ||
      !_safeName(name) ||
      bytes < 0 ||
      (event.totalBytes != null && event.totalBytes! < 0)) {
    throw const CyanBridgeException(
      'invalid_response',
      'Invalid transfer progress.',
    );
  }
  return TransferProgress(
    transferId: id,
    fileName: name,
    bytes: bytes,
    totalBytes: event.totalBytes,
  );
}

PhotoReady _photoReady(Uint8List? image) {
  if (image == null) return const PhotoReady();
  if (image.isEmpty || image.length > 8 * 1024 * 1024) {
    throw const CyanBridgeException(
      'invalid_response',
      'Invalid photo image payload.',
    );
  }
  return PhotoReady(image: image.asUnmodifiableView());
}

/// An exclusive prepared pair. Calling start authorizes the complete two-chip update.
final class FirmwareUpdateSession {
  FirmwareUpdateSession._(this.id, this.preflight);

  /// Native operation identity.
  final String id;

  /// Successful validation and staging result.
  final MaintenanceStatus preflight;
  Future<MaintenanceStatus>? _started;

  /// Flash Wi-Fi first, then BLE, and verify both expected target versions.
  /// Cancellation is rejected once an irreversible stage has started.
  /// Concurrent and successful calls share one result. After a failure, such
  /// as `busy` while the session remains prepared, a later call asks native again.
  Future<MaintenanceStatus> start() => _started ??= _start();

  Future<MaintenanceStatus> _start() async {
    try {
      return _maintenance(
        await CyanBridge._call(() => CyanBridge._host.startFirmwareUpdate(id)),
      );
    } catch (_) {
      _started = null;
      rethrow;
    }
  }

  /// Cancel before flashing. A device without a verified abort cannot be cancelled mid-flash.
  Future<MaintenanceStatus> cancel() async => _maintenance(
    await CyanBridge._call(() => CyanBridge._host.cancelFirmwareUpdate(id)),
  );
}

/// Native decoded video texture. The host owns layout and user controls.
final class PreviewSession {
  PreviewSession._(this.id, this.textureId);

  /// Native operation identity.
  final String id;

  /// GPU texture used by CyanBridgePreview.
  final int textureId;
  Future<void>? _closing;

  /// Stop local playback and release networking. The validated external procedure
  /// must still return the glasses to idle; call confirmPreviewExit afterwards.
  /// If native already ended the session after a background, network, decode or
  /// stall failure (reported as a [BridgeFailure]), this reports
  /// `invalid_preview`; keep the original failure instead of the close error.
  Future<void> close() =>
      _closing ??= CyanBridge._call(() => CyanBridge._host.endPreview(id));
}

MaintenanceStatus _maintenance(NativeMaintenanceStatus v) {
  if (v.id.isEmpty ||
      v.profileId.isEmpty ||
      v.deviceId.isEmpty ||
      v.phase.isEmpty ||
      (v.progress != null && (v.progress! < 0 || v.progress! > 100))) {
    throw const CyanBridgeException(
      'invalid_response',
      'Invalid maintenance status.',
    );
  }
  return MaintenanceStatus(
    id: v.id,
    profileId: v.profileId,
    deviceId: v.deviceId,
    phase: v.phase,
    requiresRecovery: v.requiresRecovery,
    cancellable: v.cancellable,
    progress: v.progress,
    message: v.message,
  );
}
