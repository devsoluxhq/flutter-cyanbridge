import 'package:flutter/services.dart';
import 'package:flutter_cyanbridge/flutter_cyanbridge.dart';
import 'package:flutter_cyanbridge/src/generated/cyan_bridge.g.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const bridge = CyanBridge();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final installed = <String>{};
  BasicMessageChannel<Object?> channel(String method) => BasicMessageChannel(
    'dev.flutter.pigeon.flutter_cyanbridge.CyanBridgeHostApi.$method',
    CyanBridgeHostApi.pigeonChannelCodec,
  );
  void host(String method, Future<Object?> Function(Object?) handler) {
    installed.add(method);
    messenger.setMockDecodedMessageHandler<Object?>(
      channel(method),
      (message) async => [await handler(message)],
    );
  }

  NativeMaintenanceStatus status(String phase, {bool recovery = false}) =>
      NativeMaintenanceStatus(
        id: 'operation',
        profileId: 'fixture',
        deviceId: 'device',
        phase: phase,
        requiresRecovery: recovery,
        cancellable: phase == 'prepared',
      );
  tearDown(() {
    for (final method in installed) {
      messenger.setMockDecodedMessageHandler<Object?>(channel(method), null);
    }
    installed.clear();
  });
  test('prepare preserves native gates and does not start a flash', () async {
    var starts = 0;
    host('prepareFirmwareUpdate', (message) async {
      expect(message, ['fixture', '/approved.swu', '/approved.bin']);
      return status('prepared');
    });
    host('startFirmwareUpdate', (_) async {
      starts++;
      return status('completed');
    });
    final update = await bridge.prepareFirmwareUpdate(
      profileId: 'fixture',
      wifiPath: '/approved.swu',
      blePath: '/approved.bin',
    );
    expect(update.preflight.phase, 'prepared');
    expect(starts, 0);
    final first = update.start(), second = update.start();
    expect(identical(first, second), isTrue);
    expect((await first).phase, 'completed');
    expect(starts, 1);
  });
  test('preflight rejects relative files before native IO', () async {
    await expectLater(
      bridge.prepareFirmwareUpdate(
        profileId: 'fixture',
        wifiPath: 'relative.swu',
        blePath: '/ok.bin',
      ),
      throwsArgumentError,
    );
  });
  test(
    'native hardware validation errors propagate without fallback',
    () async {
      installed.add('prepareFirmwareUpdate');
      messenger.setMockDecodedMessageHandler<Object?>(
        channel('prepareFirmwareUpdate'),
        (_) async => [
          'hardware_validation_required',
          'Exact record required',
          null,
        ],
      );
      await expectLater(
        bridge.prepareFirmwareUpdate(
          profileId: 'fixture',
          wifiPath: '/a.swu',
          blePath: '/b.bin',
        ),
        throwsA(
          isA<CyanBridgeException>().having(
            (e) => e.code,
            'code',
            'hardware_validation_required',
          ),
        ),
      );
    },
  );
  test(
    'recovery is read separately and reconciliation never starts an update',
    () async {
      host(
        'getRecoveryStatus',
        (_) async => status('interrupted', recovery: true),
      );
      host(
        'reconcileFirmwareUpdate',
        (_) async => status('reconciled_original'),
      );
      expect((await bridge.getRecoveryStatus())!.requiresRecovery, isTrue);
      expect(
        (await bridge.reconcileFirmwareUpdate()).phase,
        'reconciled_original',
      );
    },
  );
  test('preview forwards credentials only to native and closes once', () async {
    var closes = 0;
    host('beginPreview', (message) async {
      expect(message, ['fixture', 'validated-ssid', 'password', 60000]);
      return NativePreview(id: 'preview', textureId: 7);
    });
    host('endPreview', (message) async {
      expect(message, ['preview']);
      closes++;
      return null;
    });
    final preview = await bridge.beginPreview(
      profileId: 'fixture',
      ssid: 'validated-ssid',
      password: 'password',
    );
    expect(preview.textureId, 7);
    await Future.wait([preview.close(), preview.close()]);
    expect(closes, 1);
  });
  test(
    'firmware recovery acknowledgement is explicit and operation-bound',
    () async {
      host('confirmFirmwareRecovery', (message) async {
        expect(message, ['operation']);
        return status('reconciled_original');
      });
      expect(
        (await bridge.confirmFirmwareRecovery('operation')).phase,
        'reconciled_original',
      );
    },
  );
  test('preview exit acknowledgement remains explicit', () async {
    host('confirmPreviewExit', (message) async {
      expect(message, ['preview']);
      return status('preview_exit_acknowledged');
    });
    expect(
      (await bridge.confirmPreviewExit('preview')).phase,
      'preview_exit_acknowledged',
    );
  });
  test('maintenance events preserve uncertain outcomes', () async {
    final event = bridge.events
        .where((e) => e is MaintenanceChanged)
        .cast<MaintenanceChanged>()
        .first;
    ServicesBinding.instance.channelBuffers.push(
      'dev.flutter.pigeon.flutter_cyanbridge.CyanBridgeFlutterApi.onEvent',
      CyanBridgeFlutterApi.pigeonChannelCodec.encodeMessage([
        NativeEvent(
          kind: NativeEventKind.maintenance,
          maintenance: status('interrupted', recovery: true),
        ),
      ]),
      (_) {},
    );
    expect((await event).status.requiresRecovery, isTrue);
  });
}
