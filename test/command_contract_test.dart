import 'package:flutter/services.dart';
import 'package:flutter_cyanbridge/flutter_cyanbridge.dart';
import 'package:flutter_cyanbridge/src/generated/cyan_bridge.g.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const bridge = CyanBridge();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final channel = BasicMessageChannel<Object?>(
    'dev.flutter.pigeon.flutter_cyanbridge.CyanBridgeHostApi.execute',
    CyanBridgeHostApi.pigeonChannelCodec,
  );
  tearDown(
    () => messenger.setMockDecodedMessageHandler<Object?>(channel, null),
  );

  test(
    'MAC diagnostic preserves vendor address without replacing connection ID',
    () async {
      messenger.setMockDecodedMessageHandler<Object?>(channel, (message) async {
        final request =
            (message! as List<Object?>).single! as NativeCommandRequest;
        expect(request.command, NativeCommand.deviceMacAddress);
        return [NativeCommandReply(address: 'c4:e3:bf:c3:a4:02')];
      });
      expect(await bridge.getDeviceMacAddress(), 'C4:E3:BF:C3:A4:02');
      for (final address in [null, '', 'not-a-MAC', 'C4:E3:BF:C3:A4:02\n']) {
        messenger.setMockDecodedMessageHandler<Object?>(
          channel,
          (_) async => [NativeCommandReply(address: address)],
        );
        await expectLater(
          bridge.getDeviceMacAddress(),
          throwsA(isA<CyanBridgeException>()),
        );
      }
    },
  );

  test(
    'all added non-destructive modes use the exclusive native command API',
    () async {
      final actions = <NativeCommand, Future<void> Function()>{
        NativeCommand.findDevice: bridge.findDevice,
        NativeCommand.startSpeechRecognition: bridge.startSpeechRecognition,
        NativeCommand.stopSpeechRecognition: bridge.stopSpeechRecognition,
        NativeCommand.startSpeaking: bridge.startSpeaking,
        NativeCommand.stopSpeaking: bridge.stopSpeaking,
        NativeCommand.startTranslation: bridge.startTranslation,
        NativeCommand.stopTranslation: bridge.stopTranslation,
      };
      for (final action in actions.entries) {
        messenger.setMockDecodedMessageHandler<Object?>(channel, (
          message,
        ) async {
          final request =
              (message! as List<Object?>).single! as NativeCommandRequest;
          expect(request.command, action.key);
          return [NativeCommandReply()];
        });
        await action.value();
      }
    },
  );

  test('added commands preserve native recovery and busy gates', () async {
    for (final code in ['recovery_required', 'busy', 'device_error']) {
      messenger.setMockDecodedMessageHandler<Object?>(
        channel,
        (_) async => [code, 'Native refusal', null],
      );
      await expectLater(
        bridge.findDevice(),
        throwsA(isA<CyanBridgeException>().having((e) => e.code, 'code', code)),
      );
    }
  });

  test(
    'iOS Bluetooth status preserves false and setters require a result',
    () async {
      for (final enabled in [false, true]) {
        messenger.setMockDecodedMessageHandler<Object?>(channel, (
          message,
        ) async {
          final request =
              (message! as List<Object?>).single! as NativeCommandRequest;
          expect(request.command, NativeCommand.getDeviceBluetoothEnabled);
          return [NativeCommandReply(enabled: enabled)];
        });
        expect(await bridge.getDeviceBluetoothEnabled(), enabled);
        messenger.setMockDecodedMessageHandler<Object?>(channel, (
          message,
        ) async {
          final request =
              (message! as List<Object?>).single! as NativeCommandRequest;
          expect(request.command, NativeCommand.setDeviceBluetoothEnabled);
          expect(request.enabled, enabled);
          return [NativeCommandReply()];
        });
        await bridge.setDeviceBluetoothEnabled(enabled);
      }
      messenger.setMockDecodedMessageHandler<Object?>(
        channel,
        (_) async => [NativeCommandReply()],
      );
      await expectLater(
        bridge.getDeviceBluetoothEnabled(),
        throwsA(isA<CyanBridgeException>()),
      );
    },
  );

  test(
    'voice heartbeat and every vendor AI hint preserve native capabilities',
    () async {
      messenger.setMockDecodedMessageHandler<Object?>(channel, (message) async {
        final request =
            (message! as List<Object?>).single! as NativeCommandRequest;
        expect(request.command, NativeCommand.sendVoiceHeartbeat);
        return [NativeCommandReply()];
      });
      await bridge.sendVoiceHeartbeat();
      expect(AiSpeakMode.values.map((mode) => mode.code), [
        1,
        2,
        3,
        4,
        5,
        6,
        241,
      ]);
      for (final mode in AiSpeakMode.values) {
        messenger.setMockDecodedMessageHandler<Object?>(channel, (
          message,
        ) async {
          final request =
              (message! as List<Object?>).single! as NativeCommandRequest;
          expect(request.command, NativeCommand.setAiSpeakMode);
          expect(request.aiSpeakMode, mode.code);
          return [NativeCommandReply()];
        });
        await bridge.setAiSpeakMode(mode);
      }
      messenger.setMockDecodedMessageHandler<Object?>(
        channel,
        (_) async => ['unsupported', 'Unacknowledged vendor method', null],
      );
      for (final action in <Future<Object?> Function()>[
        bridge.getDeviceBluetoothEnabled,
        () => bridge.setDeviceBluetoothEnabled(false),
        bridge.sendVoiceHeartbeat,
        () => bridge.setAiSpeakMode(AiSpeakMode.stop),
      ]) {
        await expectLater(
          action(),
          throwsA(
            isA<CyanBridgeException>().having(
              (e) => e.code,
              'code',
              'unsupported',
            ),
          ),
        );
      }
    },
  );

  test('photo callback preserves bounded native image bytes and readiness-only events', () async {
    Future<BridgeEvent> event(Uint8List? image) async {
      final received = bridge.events.first;
      ServicesBinding.instance.channelBuffers.push(
        'dev.flutter.pigeon.flutter_cyanbridge.CyanBridgeFlutterApi.onEvent',
        CyanBridgeFlutterApi.pigeonChannelCodec.encodeMessage([
          NativeEvent(kind: NativeEventKind.photoReady, image: image),
        ]),
        (_) {},
      );
      return received;
    }

    final payload = Uint8List.fromList([
      255,
      216,
      255,
      217,
    ]); // Synthetic codec fixture.
    final photo = await event(payload) as PhotoReady;
    expect(photo.image, payload);
    expect(() => photo.image![0] = 0, throwsUnsupportedError);
    expect((await event(null) as PhotoReady).image, isNull);
    for (final invalid in [Uint8List(0), Uint8List(8 * 1024 * 1024 + 1)]) {
      expect(await event(invalid), isA<BridgeFailure>());
    }
  });
}
