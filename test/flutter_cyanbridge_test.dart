import 'package:flutter/services.dart';
import 'package:flutter_cyanbridge/flutter_cyanbridge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.devsolux.cyanbridge/methods');
  const bridge = CyanBridge();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'uses the shared channel contract and returns the native version',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'getPlatformVersion');
        expect(call.arguments, isNull);
        return 'Android 16';
      });
      expect(await bridge.getPlatformVersion(), 'Android 16');
    },
  );

  for (final response in <Object?>[null, '', '  ', 42, <String, Object?>{}]) {
    test('rejects invalid native response: $response', () async {
      messenger.setMockMethodCallHandler(channel, (_) async => response);
      await expectLater(
        bridge.getPlatformVersion(),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'invalid_response',
          ),
        ),
      );
    });
  }

  test('preserves native errors', () async {
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(
        code: 'native_failure',
        message: 'Native call failed',
      );
    });
    await expectLater(
      bridge.getPlatformVersion(),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'native_failure',
        ),
      ),
    );
  });

  test('reports missing platform registration', () async {
    await expectLater(
      bridge.getPlatformVersion(),
      throwsA(isA<MissingPluginException>()),
    );
  });
}
