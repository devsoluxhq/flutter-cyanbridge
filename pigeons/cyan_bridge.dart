// SPDX-License-Identifier: Apache-2.0
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/src/generated/cyan_bridge.g.dart',
    kotlinOut:
        'android/src/main/kotlin/com/devsolux/cyanbridge/CyanBridge.g.kt',
    kotlinOptions: KotlinOptions(package: 'com.devsolux.cyanbridge'),
    swiftOut:
        'ios/flutter_cyanbridge/Sources/flutter_cyanbridge/CyanBridge.g.swift',
    dartPackageName: 'flutter_cyanbridge',
  ),
)
enum NativeCommand {
  deviceInfo,
  battery,
  syncTime,
  mediaSummary,
  takePhoto,
  startVideo,
  stopVideo,
  startAudio,
  stopAudio,
  takeAiPhoto,
  thumbnail,
  getVolume,
  setVolume,
  getVideoSettings,
  setVideoSettings,
  getAudioSettings,
  setAudioSettings,
  getVoiceWakeup,
  setVoiceWakeup,
  getWearingDetection,
  setWearingDetection,
  deviceMacAddress,
  findDevice,
  startSpeechRecognition,
  stopSpeechRecognition,
  startSpeaking,
  stopSpeaking,
  startTranslation,
  stopTranslation,
  getDeviceBluetoothEnabled,
  setDeviceBluetoothEnabled,
  sendVoiceHeartbeat,
  setAiSpeakMode,
}

enum NativeConnectionState {
  disconnected,
  connecting,
  connected,
  disconnecting,
}

enum NativeEventKind {
  discovered,
  scanStopped,
  connection,
  bluetooth,
  battery,
  mediaChanged,
  photoReady,
  voiceButton,
  transferProgress,
  error,
  maintenance,
}

class NativeAvailability {
  NativeAvailability({
    required this.sdkAvailable,
    required this.bluetoothState,
    required this.missingPermissions,
    required this.commands,
    required this.mediaTransfer,
    this.reason,
  });
  bool sdkAvailable;
  String bluetoothState;
  List<String> missingPermissions;
  List<NativeCommand> commands;
  bool mediaTransfer;
  String? reason;
}

class NativeDevice {
  NativeDevice({required this.id, this.name, required this.rssi});
  String id;
  String? name;
  int rssi;
}

class NativeDeviceInfo {
  NativeDeviceInfo({
    required this.hardware,
    required this.firmware,
    required this.wifiHardware,
    required this.wifiFirmware,
  });
  String hardware;
  String firmware;
  String wifiHardware;
  String wifiFirmware;
}

class NativeBattery {
  NativeBattery({required this.percent, required this.charging});
  int percent;
  bool charging;
}

class NativeMediaSummary {
  NativeMediaSummary({
    required this.photos,
    required this.videos,
    required this.audio,
  });
  int photos;
  int videos;
  int audio;
}

class NativeVolume {
  NativeVolume({
    required this.mode,
    required this.musicMin,
    required this.musicMax,
    required this.music,
    required this.callMin,
    required this.callMax,
    required this.call,
    required this.systemMin,
    required this.systemMax,
    required this.system,
  });
  int mode;
  int musicMin;
  int musicMax;
  int music;
  int callMin;
  int callMax;
  int call;
  int systemMin;
  int systemMax;
  int system;
}

class NativeRecordingSettings {
  NativeRecordingSettings({required this.durationSeconds, required this.angle});
  int durationSeconds;
  int? angle;
}

class NativeCommandRequest {
  NativeCommandRequest({
    required this.command,
    this.enabled,
    this.volume,
    this.recording,
    this.aiSpeakMode,
  });
  NativeCommand command;
  bool? enabled;
  NativeVolume? volume;
  NativeRecordingSettings? recording;
  int? aiSpeakMode;
}

class NativeCommandReply {
  NativeCommandReply({
    this.info,
    this.battery,
    this.media,
    this.volume,
    this.recording,
    this.enabled,
    this.image,
    this.address,
  });
  NativeDeviceInfo? info;
  NativeBattery? battery;
  NativeMediaSummary? media;
  NativeVolume? volume;
  NativeRecordingSettings? recording;
  bool? enabled;
  Uint8List? image;
  String? address;
}

class NativeTransfer {
  NativeTransfer({required this.id, required this.files});
  String id;
  List<String> files;
}

class NativeMediaFile {
  NativeMediaFile({
    required this.name,
    required this.path,
    required this.bytes,
  });
  String name;
  String path;
  int bytes;
}

class NativeMaintenanceStatus {
  NativeMaintenanceStatus({
    required this.id,
    required this.profileId,
    required this.deviceId,
    required this.phase,
    required this.requiresRecovery,
    required this.cancellable,
    this.progress,
    this.message,
  });
  String id;
  String profileId;
  String deviceId;
  String phase;
  bool requiresRecovery;
  bool cancellable;
  int? progress;
  String? message;
}

class NativePreview {
  NativePreview({required this.id, required this.textureId});
  String id;
  int textureId;
}

class NativeEvent {
  NativeEvent({
    required this.kind,
    this.device,
    this.connection,
    this.battery,
    this.media,
    this.transferId,
    this.fileName,
    this.bytes,
    this.totalBytes,
    this.code,
    this.message,
    this.maintenance,
    this.image,
  });
  NativeEventKind kind;
  NativeMaintenanceStatus? maintenance;
  NativeDevice? device;
  NativeConnectionState? connection;
  NativeBattery? battery;
  NativeMediaSummary? media;
  String? transferId;
  String? fileName;
  int? bytes;
  int? totalBytes;
  String? code;
  String? message;
  Uint8List? image;
}

@HostApi()
abstract class CyanBridgeHostApi {
  NativeAvailability getAvailability();
  @asyncCallback
  NativeAvailability requestPermissions(bool mediaTransfer);
  void initialize();
  void startScan(int timeoutMillis);
  void stopScan();
  @asyncCallback
  void connect(String deviceId, int timeoutMillis);
  void disconnect();
  @asyncCallback
  NativeCommandReply execute(NativeCommandRequest request);
  @asyncCallback
  NativeTransfer beginMediaTransfer(int timeoutMillis);
  @asyncCallback
  NativeMediaFile downloadMedia(String transferId, String fileName);
  @asyncCallback
  void endMediaTransfer(String transferId);
  List<String> getValidationProfiles();
  @asyncCallback
  NativeMaintenanceStatus prepareFirmwareUpdate(
    String profileId,
    String wifiPath,
    String blePath,
  );
  @asyncCallback
  NativeMaintenanceStatus startFirmwareUpdate(String id);
  @asyncCallback
  NativeMaintenanceStatus cancelFirmwareUpdate(String id);
  NativeMaintenanceStatus? getRecoveryStatus();
  @asyncCallback
  NativeMaintenanceStatus reconcileFirmwareUpdate();
  @asyncCallback
  NativeMaintenanceStatus confirmFirmwareRecovery(String id);
  @asyncCallback
  NativePreview beginPreview(
    String profileId,
    String? ssid,
    String? password,
    int timeoutMillis,
  );
  @asyncCallback
  void endPreview(String id);
  @asyncCallback
  NativeMaintenanceStatus confirmPreviewExit(String id);
  void dispose();
}

@FlutterApi()
abstract class CyanBridgeFlutterApi {
  @asyncCallback
  void onEvent(NativeEvent event);
}
