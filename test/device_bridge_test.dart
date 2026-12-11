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
    messenger.setMockDecodedMessageHandler<Object?>(channel, (message) async {
      try {
        return <Object?>[await handler(message)];
      } on PlatformException catch (error) {
        return <Object?>[error.code, error.message, error.details];
      }
    });
  }

  Matcher invalidResponse({Object? details}) => throwsA(
    isA<CyanBridgeException>()
        .having((e) => e.code, 'code', 'invalid_response')
        .having((e) => e.details, 'details', details),
  );
  Future<BridgeEvent> event(NativeEvent value) async {
    final received = bridge.events.first;
    ServicesBinding.instance.channelBuffers.push(
      'dev.flutter.pigeon.flutter_cyanbridge.CyanBridgeFlutterApi.onEvent',
      CyanBridgeFlutterApi.pigeonChannelCodec.encodeMessage([value]),
      (_) {},
    );
    return received;
  }

  NativeVolume volume({int mode = 1, int musicMin = 0, int music = 3}) =>
      NativeVolume(
        mode: mode,
        musicMin: musicMin,
        musicMax: 10,
        music: music,
        callMin: 0,
        callMax: 8,
        call: 2,
        systemMin: 0,
        systemMax: 6,
        system: 1,
      );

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
  test('connection mappings preserve every native connection state', () {
    expect(
      BridgeConnectionState.values.map((v) => v.name),
      NativeConnectionState.values.map((v) => v.name),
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
    final ends = <Object?>[];
    host(
      'beginMediaTransfer',
      (_) async => NativeTransfer(id: 'session', files: ['../one.jpg']),
    );
    host('endMediaTransfer', (message) async {
      ends.add(message);
      return null;
    });
    await expectLater(
      bridge.beginMediaTransfer(),
      throwsA(isA<CyanBridgeException>()),
    );
    expect(ends, [
      ['session'],
    ]);
  });
  test('oversized or anonymous manifests are rejected with cleanup', () async {
    final ends = <Object?>[];
    host('endMediaTransfer', (message) async {
      ends.add(message);
      return null;
    });
    host(
      'beginMediaTransfer',
      (_) async => NativeTransfer(
        id: 'session',
        files: [for (var i = 0; i <= 5000; i++) '$i.jpg'],
      ),
    );
    await expectLater(bridge.beginMediaTransfer(), invalidResponse());
    expect(ends, [
      ['session'],
    ]);
    host('endMediaTransfer', (_) async {
      throw PlatformException(code: 'network_lost');
    });
    await expectLater(
      bridge.beginMediaTransfer(),
      invalidResponse(details: contains('network_lost')),
    );
    host('endMediaTransfer', (message) async {
      fail('No transfer identity can be ended: $message');
    });
    host(
      'beginMediaTransfer',
      (_) async => NativeTransfer(id: '', files: ['one.jpg']),
    );
    await expectLater(bridge.beginMediaTransfer(), invalidResponse());
  });
  test('download replies must match the requested manifest file', () async {
    host(
      'beginMediaTransfer',
      (_) async => NativeTransfer(id: 'session', files: ['one.jpg']),
    );
    host('endMediaTransfer', (_) async => null);
    final transfer = await bridge.beginMediaTransfer();
    for (final reply in [
      NativeMediaFile(name: 'two.jpg', path: '/app/files/two.jpg', bytes: 3),
      NativeMediaFile(name: 'one.jpg', path: '/app/files/one.jpg', bytes: 0),
      NativeMediaFile(name: 'one.jpg', path: '/app/files/one.jpg', bytes: -1),
      NativeMediaFile(name: 'one.jpg', path: '', bytes: 3),
    ]) {
      host('downloadMedia', (_) async => reply);
      await expectLater(transfer.download('one.jpg'), invalidResponse());
    }
    await transfer.close();
  });
  test('scan and connect argument errors arrive through the future', () async {
    for (final start in <Future<void> Function()>[
      () => bridge.startScan(timeout: Duration.zero),
      () => bridge.connect(''),
      () => bridge.connect('  '),
      () => bridge.connect('unit', timeout: const Duration(minutes: 3)),
    ]) {
      late Future<void> pending;
      expect(() => pending = start(), returnsNormally);
      await expectLater(pending, throwsArgumentError);
    }
  });
  test('volume reads reject invalid modes and ranges', () async {
    for (final reply in [
      volume(mode: 0),
      volume(mode: 4),
      volume(musicMin: 11),
      volume(music: 11),
      volume(musicMin: -1),
    ]) {
      host('execute', (_) async => NativeCommandReply(volume: reply));
      await expectLater(bridge.getVolume(), invalidResponse());
    }
    host('execute', (_) async => NativeCommandReply(volume: volume(mode: 3)));
    final value = await bridge.getVolume();
    expect(value.mode, VolumeMode.system);
    expect(value.music.current, 3);
  });
  test('volume writes reject inconsistent ranges before native IO', () async {
    final requests = <NativeCommandRequest>[];
    host('execute', (message) async {
      requests.add((message! as List<Object?>).single! as NativeCommandRequest);
      return NativeCommandReply();
    });
    const range = VolumeRange(min: 0, max: 10, current: 3);
    for (final invalid in const [
      VolumeRange(min: 0, max: 10, current: 11),
      VolumeRange(min: 5, max: 4, current: 4),
      VolumeRange(min: 0, max: 256, current: 3),
    ]) {
      await expectLater(
        bridge.setVolume(
          GlassesVolume(
            mode: VolumeMode.music,
            music: range,
            call: range,
            system: invalid,
          ),
        ),
        throwsArgumentError,
      );
    }
    expect(requests, isEmpty);
    await bridge.setVolume(
      GlassesVolume(
        mode: VolumeMode.call,
        music: range,
        call: range.withCurrent(7),
        system: range,
      ),
    );
    final sent = requests.single;
    expect(sent.command, NativeCommand.setVolume);
    expect(sent.volume!.mode, 2);
    expect(sent.volume!.call, 7);
  });
  test('thumbnails must be non-empty and bounded', () async {
    for (final image in [Uint8List(0), Uint8List(8 * 1024 * 1024 + 1)]) {
      host('execute', (_) async => NativeCommandReply(image: image));
      await expectLater(bridge.getThumbnail(), invalidResponse());
    }
    host(
      'execute',
      (_) async => NativeCommandReply(image: Uint8List(8 * 1024 * 1024)),
    );
    expect(await bridge.getThumbnail(), hasLength(8 * 1024 * 1024));
  });
  test('voice, media and error events decode only valid frames', () async {
    for (final (code, pressed) in [('pressed', true), ('released', false)]) {
      final value = await event(
        NativeEvent(kind: NativeEventKind.voiceButton, code: code),
      );
      expect((value as VoiceButton).pressed, pressed);
    }
    for (final code in [null, '', 'PRESSED', 'held']) {
      final value = await event(
        NativeEvent(kind: NativeEventKind.voiceButton, code: code),
      );
      expect((value as BridgeFailure).error.code, 'invalid_response');
    }
    final media = await event(
      NativeEvent(
        kind: NativeEventKind.mediaChanged,
        media: NativeMediaSummary(photos: 1, videos: 2, audio: 3),
      ),
    );
    expect((media as MediaChanged).summary.total, 6);
    for (final summary in [
      null,
      NativeMediaSummary(photos: -1, videos: 0, audio: 0),
    ]) {
      final value = await event(
        NativeEvent(kind: NativeEventKind.mediaChanged, media: summary),
      );
      expect((value as BridgeFailure).error.code, 'invalid_response');
    }
    final error = await event(
      NativeEvent(
        kind: NativeEventKind.error,
        code: 'network_lost',
        message: 'Device network lost.',
      ),
    );
    expect((error as BridgeFailure).error.code, 'network_lost');
    expect(error.error.message, 'Device network lost.');
    final unnamed = await event(NativeEvent(kind: NativeEventKind.error));
    expect((unnamed as BridgeFailure).error.code, 'native_error');
    expect(unnamed.error.message, 'Native operation failed.');
    final connection = await event(
      NativeEvent(
        kind: NativeEventKind.connection,
        connection: NativeConnectionState.disconnecting,
      ),
    );
    expect(
      (connection as ConnectionChanged).state,
      BridgeConnectionState.disconnecting,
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
