// SPDX-License-Identifier: Apache-2.0
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_cyanbridge/flutter_cyanbridge.dart';
import 'package:flutter_cyanbridge/src/generated/cyan_bridge.g.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const bridge = CyanBridge();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const prefix = 'dev.flutter.pigeon.flutter_cyanbridge.CyanBridgeHostApi.';
  final channels = <String>{};
  void host(String name, Future<Object?> Function(Object?) handler) {
    final channel = BasicMessageChannel<Object?>(
      '$prefix$name',
      CyanBridgeHostApi.pigeonChannelCodec,
    );
    channels.add(name);
    messenger.setMockDecodedMessageHandler<Object?>(
      channel,
      (message) async => <Object?>[await handler(message)],
    );
  }

  tearDown(() {
    for (final name in channels) {
      messenger.setMockDecodedMessageHandler<Object?>(
        BasicMessageChannel<Object?>(
          '$prefix$name',
          CyanBridgeHostApi.pigeonChannelCodec,
        ),
        null,
      );
    }
    channels.clear();
  });
  test('command mappings preserve every supported native command', () {
    expect(
      DeviceCommand.values.map((v) => v.name),
      NativeCommand.values.map((v) => v.name),
    );
  });
  test(
    'permission prompts require the explicit API and report denied grants',
    () async {
      var permissionsCalled = false;
      host(
        'getAvailability',
        (_) async => NativeAvailability(
          sdkAvailable: true,
          bluetoothState: 'unauthorized',
          missingPermissions: ['bluetooth'],
          commands: NativeCommand.values,
          mediaTransfer: true,
        ),
      );
      host('requestPermissions', (message) async {
        expect(message, [true]);
        permissionsCalled = true;
        return NativeAvailability(
          sdkAvailable: true,
          bluetoothState: 'unauthorized',
          missingPermissions: ['bluetooth'],
          commands: NativeCommand.values,
          mediaTransfer: true,
        );
      });
      expect((await bridge.getAvailability()).ready, isFalse);
      expect(permissionsCalled, isFalse);
      expect(
        (await bridge.requestPermissions(mediaTransfer: true))
            .missingPermissions,
        ['bluetooth'],
      );
      expect(permissionsCalled, isTrue);
    },
  );
  test('reads real command fields through the generated codec', () async {
    host('execute', (message) async {
      final request =
          (message! as List<Object?>).single! as NativeCommandRequest;
      expect(request.command, NativeCommand.deviceInfo);
      return NativeCommandReply(
        info: NativeDeviceInfo(
          hardware: 'H1',
          firmware: 'F1',
          wifiHardware: 'WH1',
          wifiFirmware: 'WF1',
        ),
      );
    });
    final info = await bridge.getDeviceInfo();
    expect(info.firmware, 'F1');
    expect(info.wifiFirmware, 'WF1');
  });
  test(
    'missing response fields and invalid battery data fail explicitly',
    () async {
      host('execute', (_) async => NativeCommandReply());
      await expectLater(
        bridge.getBattery(),
        throwsA(
          isA<CyanBridgeException>().having(
            (e) => e.code,
            'code',
            'invalid_response',
          ),
        ),
      );
      host(
        'execute',
        (_) async => NativeCommandReply(
          battery: NativeBattery(percent: 255, charging: false),
        ),
      );
      await expectLater(
        bridge.getBattery(),
        throwsA(isA<CyanBridgeException>()),
      );
    },
  );
  test('native busy and timeout errors remain typed errors', () async {
    final channel = BasicMessageChannel<Object?>(
      '${prefix}execute',
      CyanBridgeHostApi.pigeonChannelCodec,
    );
    channels.add('execute');
    for (final code in ['busy', 'timeout', 'not_connected']) {
      messenger.setMockDecodedMessageHandler<Object?>(
        channel,
        (_) async => <Object?>[code, 'native failure', null],
      );
      await expectLater(
        bridge.takePhoto(),
        throwsA(isA<CyanBridgeException>().having((e) => e.code, 'code', code)),
      );
    }
  });
  test('invalid caller inputs never reach the native channel', () async {
    expect(() => bridge.connect(''), throwsArgumentError);
    expect(() => bridge.startScan(timeout: Duration.zero), throwsArgumentError);
    await expectLater(
      bridge.setVideoSettings(const RecordingSettings(durationSeconds: 0)),
      throwsArgumentError,
    );
  });
  test('transfer validates manifest membership and closes only once', () async {
    var closes = 0;
    host(
      'beginMediaTransfer',
      (_) async => NativeTransfer(id: 'session', files: ['one.jpg']),
    );
    host('downloadMedia', (message) async {
      expect(message, ['session', 'one.jpg']);
      return NativeMediaFile(
        name: 'one.jpg',
        path: '/app/files/one.jpg',
        bytes: 3,
      );
    });
    host('endMediaTransfer', (message) async {
      expect(message, ['session']);
      closes++;
      return null;
    });
    final transfer = await bridge.beginMediaTransfer();
    await expectLater(transfer.download('../one.jpg'), throwsArgumentError);
    expect((await transfer.download('one.jpg')).bytes, 3);
    await transfer.close();
    await transfer.close();
    expect(closes, 1);
    await expectLater(transfer.download('one.jpg'), throwsStateError);
  });
  test('unsafe native manifest is rejected', () async {
    host(
      'beginMediaTransfer',
      (_) async => NativeTransfer(id: 'session', files: ['../one.jpg']),
    );
    await expectLater(
      bridge.beginMediaTransfer(),
      throwsA(isA<CyanBridgeException>()),
    );
  });
  test('concurrent close callers await the same native cleanup', () async {
    host('beginMediaTransfer', (_) async => NativeTransfer(id: 's', files: []));
    final cleanup = Completer<void>();
    var closes = 0;
    host('endMediaTransfer', (_) async {
      closes++;
      await cleanup.future;
      return null;
    });
    final transfer = await bridge.beginMediaTransfer();
    final first = transfer.close();
    final second = transfer.close();
    expect(identical(first, second), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(closes, 1);
    cleanup.complete();
    await Future.wait([first, second]);
  });
  test(
    'native events arrive across subscriptions and invalid frames are visible',
    () async {
      Future<BridgeEvent> event(NativeEvent value) async {
        final received = bridge.events.first;
        ServicesBinding.instance.channelBuffers.push(
          'dev.flutter.pigeon.flutter_cyanbridge.CyanBridgeFlutterApi.onEvent',
          CyanBridgeFlutterApi.pigeonChannelCodec.encodeMessage([value]),
          (_) {},
        );
        return received;
      }

      expect(
        await event(
          NativeEvent(
            kind: NativeEventKind.discovered,
            device: NativeDevice(id: 'one', rssi: -50),
          ),
        ),
        isA<DeviceDiscovered>(),
      );
      expect(
        await event(
          NativeEvent(
            kind: NativeEventKind.battery,
            battery: NativeBattery(percent: 101, charging: false),
          ),
        ),
        isA<BridgeFailure>(),
      );
      expect(
        await event(
          NativeEvent(
            kind: NativeEventKind.transferProgress,
            transferId: 's',
            fileName: '../escape',
            bytes: -1,
          ),
        ),
        isA<BridgeFailure>(),
      );
    },
  );
  test('progress remains suitable for a bounded UI indicator', () {
    expect(
      const TransferProgress(
        transferId: 's',
        fileName: 'a.jpg',
        bytes: 101,
        totalBytes: 100,
      ).fraction,
      1,
    );
    expect(
      const TransferProgress(
        transferId: 's',
        fileName: 'a.jpg',
        bytes: 0,
        totalBytes: null,
      ).fraction,
      isNull,
    );
  });
  test(
    'unreported Android audio angle remains unknown through the codec',
    () async {
      host(
        'execute',
        (_) async => NativeCommandReply(
          recording: NativeRecordingSettings(durationSeconds: 60, angle: null),
        ),
      );
      final settings = await bridge.getAudioSettings();
      expect(settings.durationSeconds, 60);
      expect(settings.angle, isNull);
    },
  );
}
