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
    messenger.setMockDecodedMessageHandler<Object?>(channel(method), (
      message,
    ) async {
      try {
        return [await handler(message)];
      } on PlatformException catch (error) {
        return [error.code, error.message, error.details];
      }
    });
  }

  NativeMaintenanceStatus status(
    String phase, {
    bool recovery = false,
    String id = 'operation',
    String profileId = 'fixture',
    int? progress,
  }) => NativeMaintenanceStatus(
    id: id,
    profileId: profileId,
    deviceId: 'device',
    phase: phase,
    requiresRecovery: recovery,
    cancellable: phase == 'prepared',
    progress: progress,
  );
  Matcher invalidResponse({Object? details}) => throwsA(
    isA<CyanBridgeException>()
        .having((e) => e.code, 'code', 'invalid_response')
        .having((e) => e.details, 'details', details),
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
  test('a rejected start leaves the prepared session retryable', () async {
    var starts = 0;
    host('prepareFirmwareUpdate', (_) async => status('prepared'));
    host('startFirmwareUpdate', (message) async {
      expect(message, ['operation']);
      if (++starts == 1) {
        throw PlatformException(
          code: 'busy',
          message: 'QCSDK is busy; no update was started.',
        );
      }
      return status('completed');
    });
    final update = await bridge.prepareFirmwareUpdate(
      profileId: 'fixture',
      wifiPath: '/approved.swu',
      blePath: '/approved.bin',
    );
    final first = update.start();
    expect(identical(first, update.start()), isTrue);
    await expectLater(
      first,
      throwsA(isA<CyanBridgeException>().having((e) => e.code, 'code', 'busy')),
    );
    expect(starts, 1);
    final retry = update.start();
    expect(identical(retry, first), isFalse);
    expect((await retry).phase, 'completed');
    expect(identical(update.start(), retry), isTrue);
    expect(starts, 2);
  });
  test('malformed prepare replies release the native session', () async {
    final cancels = <Object?>[];
    host('cancelFirmwareUpdate', (message) async {
      cancels.add(message);
      return status('cancelled');
    });
    for (final reply in [
      status('prepared', profileId: ''),
      status('prepared', progress: 101),
    ]) {
      host('prepareFirmwareUpdate', (_) async => reply);
      await expectLater(
        bridge.prepareFirmwareUpdate(
          profileId: 'fixture',
          wifiPath: '/a.swu',
          blePath: '/b.bin',
        ),
        invalidResponse(),
      );
    }
    expect(cancels, [
      ['operation'],
      ['operation'],
    ]);
    host('cancelFirmwareUpdate', (_) async {
      throw PlatformException(code: 'cancellation_unsafe');
    });
    await expectLater(
      bridge.prepareFirmwareUpdate(
        profileId: 'fixture',
        wifiPath: '/a.swu',
        blePath: '/b.bin',
      ),
      invalidResponse(details: contains('cancellation_unsafe')),
    );
    host('cancelFirmwareUpdate', (message) async {
      fail('No operation identity can be cancelled: $message');
    });
    host(
      'prepareFirmwareUpdate',
      (_) async => status('prepared', id: '', profileId: ''),
    );
    await expectLater(
      bridge.prepareFirmwareUpdate(
        profileId: 'fixture',
        wifiPath: '/a.swu',
        blePath: '/b.bin',
      ),
      invalidResponse(),
    );
  });
  test('malformed preview replies end the native session', () async {
    final ends = <Object?>[];
    host('endPreview', (message) async {
      ends.add(message);
      return null;
    });
    host(
      'beginPreview',
      (_) async => NativePreview(id: 'preview', textureId: -1),
    );
    await expectLater(
      bridge.beginPreview(profileId: 'fixture'),
      invalidResponse(),
    );
    expect(ends, [
      ['preview'],
    ]);
    host('endPreview', (_) async {
      throw PlatformException(code: 'cleanup_failed');
    });
    await expectLater(
      bridge.beginPreview(profileId: 'fixture'),
      invalidResponse(details: contains('cleanup_failed')),
    );
    host('endPreview', (message) async {
      fail('No preview identity can be ended: $message');
    });
    host('beginPreview', (_) async => NativePreview(id: '', textureId: 1));
    await expectLater(
      bridge.beginPreview(profileId: 'fixture'),
      invalidResponse(),
    );
  });
  test('blank maintenance identities fail before native IO', () async {
    for (final method in [
      'prepareFirmwareUpdate',
      'confirmFirmwareRecovery',
      'beginPreview',
      'confirmPreviewExit',
    ]) {
      host(method, (message) async => fail('$method reached native'));
    }
    for (final id in ['', '  ']) {
      await expectLater(
        bridge.prepareFirmwareUpdate(
          profileId: id,
          wifiPath: '/a.swu',
          blePath: '/b.bin',
        ),
        throwsArgumentError,
      );
      await expectLater(
        bridge.confirmFirmwareRecovery(id),
        throwsArgumentError,
      );
      await expectLater(
        bridge.beginPreview(profileId: id),
        throwsArgumentError,
      );
      await expectLater(bridge.confirmPreviewExit(id), throwsArgumentError);
    }
  });
  test('stage progress beyond 100 is a contract failure', () async {
    host(
      'startFirmwareUpdate',
      (_) async => status('wifi_flashing', recovery: true, progress: 101),
    );
    host('prepareFirmwareUpdate', (_) async => status('prepared'));
    final update = await bridge.prepareFirmwareUpdate(
      profileId: 'fixture',
      wifiPath: '/a.swu',
      blePath: '/b.bin',
    );
    await expectLater(update.start(), invalidResponse());
    final event = bridge.events.first;
    ServicesBinding.instance.channelBuffers.push(
      'dev.flutter.pigeon.flutter_cyanbridge.CyanBridgeFlutterApi.onEvent',
      CyanBridgeFlutterApi.pigeonChannelCodec.encodeMessage([
        NativeEvent(
          kind: NativeEventKind.maintenance,
          maintenance: status('ble_flashing', recovery: true, progress: 101),
        ),
      ]),
      (_) {},
    );
    expect((await event as BridgeFailure).error.code, 'invalid_response');
  });
}
