// SPDX-License-Identifier: Apache-2.0
// Synthetic native boundary, used only by widget tests. No hardware is connected.

import 'package:flutter/services.dart';
import 'package:flutter_cyanbridge/src/generated/cyan_bridge.g.dart';
import 'package:flutter_cyanbridge_example/main.dart';
import 'package:flutter_test/flutter_test.dart';

class NativeHost {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  static const diagnostic = MethodChannel('com.devsolux.cyanbridge/methods');
  static const prefix =
      'dev.flutter.pigeon.flutter_cyanbridge.CyanBridgeHostApi.';
  final installed = <String>{};
  final calls = <({String method, List<Object?> args})>[];
  final commands = <NativeCommandRequest>[];
  NativeMaintenanceStatus? journal;
  List<String> profiles = [];
  bool ios = true, supported = true;

  NativeAvailability get availability => NativeAvailability(
    sdkAvailable: supported,
    bluetoothState: supported ? 'poweredOn' : 'unsupported',
    missingPermissions: [],
    commands: !supported
        ? []
        : NativeCommand.values
              .where(
                (c) =>
                    ios ||
                    ![
                      NativeCommand.getDeviceBluetoothEnabled,
                      NativeCommand.setDeviceBluetoothEnabled,
                      NativeCommand.sendVoiceHeartbeat,
                      NativeCommand.setAiSpeakMode,
                    ].contains(c),
              )
              .toList(),
    mediaTransfer: supported,
    reason: supported ? null : 'Physical iOS device required.',
  );
  void host(String method, Future<Object?> Function(List<Object?>) callback) {
    installed.add(method);
    messenger.setMockDecodedMessageHandler<Object?>(
      BasicMessageChannel<Object?>(
        '$prefix$method',
        CyanBridgeHostApi.pigeonChannelCodec,
      ),
      (message) async {
        final args = message as List<Object?>? ?? [];
        calls.add((method: method, args: args));
        try {
          return <Object?>[await callback(args)];
        } on PlatformException catch (error) {
          return <Object?>[error.code, error.message, error.details];
        }
      },
    );
  }

  int count(String method) => calls.where((c) => c.method == method).length;
  void emit(NativeEvent event) => ServicesBinding.instance.channelBuffers.push(
    'dev.flutter.pigeon.flutter_cyanbridge.CyanBridgeFlutterApi.onEvent',
    CyanBridgeFlutterApi.pigeonChannelCodec.encodeMessage([event]),
    (_) {},
  );
  void connection(NativeConnectionState value) =>
      emit(NativeEvent(kind: NativeEventKind.connection, connection: value));
  void install() {
    messenger.setMockMethodCallHandler(
      diagnostic,
      (_) async => ios ? 'iOS 27.0' : 'Android 16',
    );
    host('getAvailability', (_) async => availability);
    host('getRecoveryStatus', (_) async => journal);
    host('getValidationProfiles', (_) async => profiles);
    host('requestPermissions', (_) async => availability);
    host('initialize', (_) async => null);
    host('dispose', (_) async => null);
    host('startScan', (_) async {
      emit(
        NativeEvent(
          kind: NativeEventKind.discovered,
          device: NativeDevice(
            id: 'test-unit',
            name: 'Test bench unit',
            rssi: -40,
          ),
        ),
      );
      return null;
    });
    host('stopScan', (_) async {
      emit(NativeEvent(kind: NativeEventKind.scanStopped));
      return null;
    });
    host('connect', (_) async {
      connection(NativeConnectionState.connected);
      return null;
    });
    host('disconnect', (_) async {
      connection(NativeConnectionState.disconnected);
      return null;
    });
    host('execute', (args) async {
      final request = args.single! as NativeCommandRequest;
      commands.add(request);
      return reply(request.command);
    });
  }

  NativeCommandReply reply(NativeCommand command) => switch (command) {
    NativeCommand.deviceInfo => NativeCommandReply(
      info: NativeDeviceInfo(
        hardware: 'test-hw',
        firmware: 'test-ble',
        wifiHardware: 'test-wifi-hw',
        wifiFirmware: 'test-wifi',
      ),
    ),
    NativeCommand.battery => NativeCommandReply(
      battery: NativeBattery(percent: 80, charging: true),
    ),
    NativeCommand.deviceMacAddress => NativeCommandReply(
      address: '02:00:00:00:00:01',
    ),
    NativeCommand.mediaSummary => NativeCommandReply(
      media: NativeMediaSummary(photos: 1, videos: 2, audio: 3),
    ),
    NativeCommand.thumbnail => NativeCommandReply(
      image: Uint8List.fromList([1, 2, 3]),
    ),
    NativeCommand.getVolume => NativeCommandReply(
      volume: NativeVolume(
        mode: 1,
        musicMin: 0,
        musicMax: 10,
        music: 3,
        callMin: 0,
        callMax: 8,
        call: 2,
        systemMin: 0,
        systemMax: 6,
        system: 1,
      ),
    ),
    NativeCommand.getVideoSettings => NativeCommandReply(
      recording: NativeRecordingSettings(durationSeconds: 60, angle: 1),
    ),
    NativeCommand.getAudioSettings => NativeCommandReply(
      recording: NativeRecordingSettings(
        durationSeconds: 120,
        angle: ios ? 2 : null,
      ),
    ),
    NativeCommand.getVoiceWakeup ||
    NativeCommand.getWearingDetection ||
    NativeCommand.getDeviceBluetoothEnabled => NativeCommandReply(
      enabled: true,
    ),
    _ => NativeCommandReply(),
  };
  void uninstall() {
    messenger.setMockMethodCallHandler(diagnostic, null);
    for (final method in installed) {
      messenger.setMockDecodedMessageHandler<Object?>(
        BasicMessageChannel<Object?>(
          '$prefix$method',
          CyanBridgeHostApi.pigeonChannelCodec,
        ),
        null,
      );
    }
  }

  Future<void> connectedApp(WidgetTester tester) async {
    await tester.pumpWidget(const CyanBridgeExampleApp());
    await tester.pumpAndSettle();
    await tapText(tester, 'Scan');
    await tapText(tester, 'Test bench unit');
  }
}

Future<void> tapText(WidgetTester tester, String label) async {
  final finder = find.text(label).first;
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> tapFinder(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

NativeMaintenanceStatus status(
  String phase, {
  bool recovery = false,
  bool cancellable = false,
  int? progress,
}) => NativeMaintenanceStatus(
  id: 'test-operation',
  profileId: 'test-profile',
  deviceId: 'test-unit',
  phase: phase,
  requiresRecovery: recovery,
  cancellable: cancellable,
  progress: progress,
);
