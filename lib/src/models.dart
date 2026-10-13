// SPDX-License-Identifier: Apache-2.0
import 'dart:typed_data';

/// Actions exposed by the native HeyCyan adapters; firmware may reject unsupported actions.
enum DeviceCommand {
  /// Read hardware and firmware versions.
  deviceInfo,

  /// Read battery level and charging state.
  battery,

  /// Synchronize the glasses clock with the phone.
  syncTime,

  /// Read stored photo, video, and audio counts.
  mediaSummary,

  /// Request a photo capture.
  takePhoto,

  /// Start on-glasses video recording.
  startVideo,

  /// Stop on-glasses video recording.
  stopVideo,

  /// Start on-glasses audio recording.
  startAudio,

  /// Stop on-glasses audio recording.
  stopAudio,

  /// Request the device’s AI-photo capture mode.
  takeAiPhoto,

  /// Retrieve a BLE thumbnail.
  thumbnail,

  /// Read device volume settings.
  getVolume,

  /// Set device volume settings.
  setVolume,

  /// Read video duration and angle.
  getVideoSettings,

  /// Set video duration and angle.
  setVideoSettings,

  /// Read audio recording settings.
  getAudioSettings,

  /// Set audio recording settings.
  setAudioSettings,

  /// Read the voice wakeup switch.
  getVoiceWakeup,

  /// Set the voice wakeup switch.
  setVoiceWakeup,

  /// Read the wearing-detection switch.
  getWearingDetection,

  /// Set the wearing-detection switch.
  setWearingDetection,

  /// Read the vendor-reported Bluetooth MAC, distinct from the connection ID.
  deviceMacAddress,

  /// Ask the glasses to signal their location.
  findDevice,

  /// Enter the device's speech-recognition mode.
  startSpeechRecognition,

  /// Leave the device's speech-recognition mode.
  stopSpeechRecognition,

  /// Enter the device's speech-playback mode.
  startSpeaking,

  /// Leave the device's speech-playback mode.
  stopSpeaking,

  /// Enter the device's translation mode.
  startTranslation,

  /// Leave the device's translation mode.
  stopTranslation,

  /// Read the QCSDK Bluetooth switch on iOS.
  getDeviceBluetoothEnabled,

  /// Change the QCSDK Bluetooth switch on iOS; may disconnect the device.
  setDeviceBluetoothEnabled,

  /// Send an acknowledged QCSDK voice heartbeat on iOS.
  sendVoiceHeartbeat,

  /// Set the QCSDK AI speaking-state hint on iOS.
  setAiSpeakMode,
}

/// QCSDK speaking-state hints. These do not implement speech or audio routing.
enum AiSpeakMode {
  /// Speaking started.
  start(1),

  /// Speaking paused.
  hold(2),

  /// Speaking stopped.
  stop(3),

  /// Thinking started.
  thinkingStart(4),

  /// Thinking paused.
  thinkingHold(5),

  /// Thinking stopped.
  thinkingStop(6),

  /// Network unavailable.
  noNetwork(241);

  const AiSpeakMode(this.code);

  /// Vendor-defined wire value.
  final int code;
}

/// Lifecycle of the native BLE control connection.
enum BridgeConnectionState {
  /// No device control session is active.
  disconnected,

  /// Bluetooth and vendor registration are in progress.
  connecting,

  /// The vendor SDK is ready for device commands.
  connected,

  /// The control connection is being released.
  disconnecting,
}

/// A native device, permission, transport, or contract failure.
final class CyanBridgeException implements Exception {
  /// Create an immutable cyan bridge exception value.
  const CyanBridgeException(this.code, this.message, [this.details]);

  /// Stable machine-readable failure code.
  final String code;

  /// Human-readable native diagnostic or state label.
  final String message;

  /// Optional native failure context.
  final Object? details;
  @override
  String toString() => 'CyanBridgeException($code): $message';
}

/// Current permission and Bluetooth state plus native SDK capabilities.
final class BridgeAvailability {
  /// Create an immutable bridge availability value.
  BridgeAvailability({
    required this.sdkAvailable,
    required this.bluetoothState,
    required List<String> missingPermissions,
    required Set<DeviceCommand> commands,
    required this.mediaTransfer,
    this.reason,
  }) : missingPermissions = List.unmodifiable(missingPermissions),
       commands = Set.unmodifiable(commands);

  /// Whether the vendor SDK is usable on this build target.
  final bool sdkAvailable;

  /// `poweredOn`, `poweredOff`, `unauthorized`, `unsupported`, or `unknown`.
  final String bluetoothState;

  /// Required runtime permissions that are not granted.
  final List<String> missingPermissions;

  /// Commands supported by this native adapter, before firmware-specific checks.
  final Set<DeviceCommand> commands;

  /// Whether this adapter implements Wi-Fi media transfer.
  final bool mediaTransfer;

  /// Explanation when the vendor SDK is unavailable.
  final String? reason;

  /// Whether the SDK, Bluetooth adapter, and requested permissions are ready.
  bool get ready =>
      sdkAvailable &&
      bluetoothState == 'poweredOn' &&
      missingPermissions.isEmpty;
}

/// A discovered Bluetooth peripheral; names are optional.
final class GlassesDevice {
  /// Create an immutable glasses device value.
  const GlassesDevice({
    required this.id,
    required this.name,
    required this.rssi,
  });

  /// Opaque platform identifier. An iOS identifier is not a Bluetooth MAC address.
  final String id;

  /// Advertised peripheral name, when available.
  final String? name;

  /// Discovery signal strength in dBm; zero for an already-connected iOS peripheral.
  final int rssi;
}

/// Versions reported by the connected glasses.
final class GlassesDeviceInfo {
  /// Create an immutable glasses device info value.
  const GlassesDeviceInfo({
    required this.hardware,
    required this.firmware,
    required this.wifiHardware,
    required this.wifiFirmware,
  });

  /// Bluetooth hardware revision.
  final String hardware;

  /// Bluetooth firmware revision.
  final String firmware;

  /// Wi-Fi hardware revision.
  final String wifiHardware;

  /// Wi-Fi firmware revision.
  final String wifiFirmware;
}

/// Device-reported battery level and charging state.
final class GlassesBattery {
  /// Create an immutable glasses battery value.
  const GlassesBattery({required this.percent, required this.charging});

  /// Battery percentage from 0 through 100.
  final int percent;

  /// Whether the glasses report external charging power.
  final bool charging;
}

/// Counts of media stored on the glasses.
final class GlassesMediaSummary {
  /// Create an immutable glasses media summary value.
  const GlassesMediaSummary({
    required this.photos,
    required this.videos,
    required this.audio,
  });

  /// Number of stored photos.
  final int photos;

  /// Number of stored videos.
  final int videos;

  /// Number of stored audio recordings.
  final int audio;

  /// Total number of stored media files.
  int get total => photos + videos + audio;
}

/// Device-reported bounds and current value for one volume channel.
final class VolumeRange {
  /// Create an immutable volume range value.
  const VolumeRange({
    required this.min,
    required this.max,
    required this.current,
  });

  /// Minimum supported value, inclusive.
  final int min;

  /// Maximum supported value, inclusive.
  final int max;

  /// Current device volume value.
  final int current;

  /// Whether the bounds and current value fit the vendor byte representation.
  bool get isValid =>
      min >= 0 && max >= min && current >= min && current <= max && max <= 255;

  /// Return a new range with a requested current value; validity is checked on submission.
  VolumeRange withCurrent(int value) =>
      VolumeRange(min: min, max: max, current: value);
}

/// The active device volume channel.
enum VolumeMode {
  /// Music playback channel.
  music,

  /// Phone-call channel.
  call,

  /// Device system-sound channel.
  system,
}

/// Volume mode and ranges for music, calls, and system sounds.
final class GlassesVolume {
  /// Create an immutable glasses volume value.
  const GlassesVolume({
    required this.mode,
    required this.music,
    required this.call,
    required this.system,
  });

  /// Currently selected volume channel.
  final VolumeMode mode;

  /// Music playback range and current value.
  final VolumeRange music;

  /// Phone-call range and current value.
  final VolumeRange call;

  /// System-sound range and current value.
  final VolumeRange system;
}

/// Device recording duration and angle configuration.
final class RecordingSettings {
  /// Create an immutable recording settings value.
  const RecordingSettings({required this.durationSeconds, this.angle});

  /// Recording duration in seconds, encoded as an unsigned 16-bit value.
  final int durationSeconds;

  /// Vendor-defined angle. Null when not reported (Android audio), or when
  /// requesting the default angle. Android audio writes accept only null or zero.
  final int? angle;
}

/// A completed download stored in the consuming application’s private storage.
final class DownloadedMedia {
  /// Create an immutable downloaded media value.
  const DownloadedMedia({
    required this.name,
    required this.path,
    required this.bytes,
  });

  /// Original filename reported by the device manifest.
  final String name;

  /// Persistent app-private file. The consuming app owns retention and gallery export.
  final String path;

  /// Number of downloaded bytes.
  final int bytes;
}

/// An asynchronous native device or transfer event.
sealed class BridgeEvent {
  /// Create an immutable bridge event value.
  const BridgeEvent();
}

/// A discovery result, identified by a platform-specific identifier.
final class DeviceDiscovered extends BridgeEvent {
  /// Create an immutable device discovered value.
  const DeviceDiscovered(this.device);

  /// The peripheral reported by discovery.
  final GlassesDevice device;
}

/// The current scan stopped or reached its deadline.
final class ScanStopped extends BridgeEvent {
  /// Create an immutable scan stopped value.
  const ScanStopped();
}

/// The native control connection entered a new state.
final class ConnectionChanged extends BridgeEvent {
  /// Create an immutable connection changed value.
  const ConnectionChanged(this.state);

  /// The new native connection or Bluetooth state.
  final BridgeConnectionState state;
}

/// The system Bluetooth adapter changed availability.
final class BluetoothChanged extends BridgeEvent {
  /// Create an immutable bluetooth changed value.
  const BluetoothChanged(this.state);

  /// The new native connection or Bluetooth state.
  final String state;
}

/// An unsolicited or requested battery report.
final class BatteryChanged extends BridgeEvent {
  /// Create an immutable battery changed value.
  const BatteryChanged(this.battery);

  /// The device battery report.
  final GlassesBattery battery;
}

/// The device reported updated stored-media counts.
final class MediaChanged extends BridgeEvent {
  /// Create an immutable media changed value.
  const MediaChanged(this.summary);

  /// The updated stored-media counts.
  final GlassesMediaSummary summary;
}

/// A device notification; it does not imply that a file was downloaded.
final class PhotoReady extends BridgeEvent {
  /// Create an immutable photo ready value.
  const PhotoReady({this.image});

  /// Bounded image bytes when supplied directly by QCSDK on iOS.
  /// Android's readiness notification has no image payload.
  final Uint8List? image;
}

/// The device reported a voice-button press or release.
final class VoiceButton extends BridgeEvent {
  /// Create an immutable voice button value.
  const VoiceButton(this.pressed);

  /// True for a press, false for a release.
  final bool pressed;
}

/// Progress of a single file download; delivery is throttled by native code.
final class TransferProgress extends BridgeEvent {
  /// Create an immutable transfer progress value.
  const TransferProgress({
    required this.transferId,
    required this.fileName,
    required this.bytes,
    required this.totalBytes,
  });

  /// Identifier of the owning transfer session.
  final String transferId;

  /// The manifest filename being downloaded.
  final String fileName;

  /// Number of downloaded bytes.
  final int bytes;

  /// Null when the device did not send Content-Length.
  final int? totalBytes;

  /// Downloaded fraction when the total size is known.
  double? get fraction => totalBytes != null && totalBytes! > 0
      ? (bytes / totalBytes!).clamp(0.0, 1.0)
      : null;
}

/// An asynchronous native error that was not returned by a pending method.
final class BridgeFailure extends BridgeEvent {
  /// Create an immutable bridge failure value.
  const BridgeFailure(this.error);

  /// The reported native failure.
  final CyanBridgeException error;
}

/// Native maintenance state; phase values can grow without changing this API.
final class MaintenanceStatus {
  /// Create an immutable status.
  const MaintenanceStatus({
    required this.id,
    required this.profileId,
    required this.deviceId,
    required this.phase,
    required this.requiresRecovery,
    required this.cancellable,
    this.progress,
    this.message,
  });

  /// Operation identity, retained across app restarts when recovery is needed.
  final String id;

  /// Exact hardware validation record.
  final String profileId;

  /// Selected device identity.
  final String deviceId;

  /// Current native stage; completed is the only verified update-success phase.
  final String phase;

  /// Device reconciliation or an explicit external exit is required.
  final bool requiresRecovery;

  /// Whether a verified safe cancellation is currently available.
  final bool cancellable;

  /// Stage progress only; 100 does not establish update success.
  final int? progress;

  /// Diagnostic context, including uncertain/partial outcomes.
  final String? message;
}

/// State changes from the native update/preview owner.
final class MaintenanceChanged extends BridgeEvent {
  /// Create an immutable event.
  const MaintenanceChanged(this.status);

  /// Native state and operation identity.
  final MaintenanceStatus status;
}
