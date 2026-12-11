import 'package:flutter/services.dart';
import 'package:flutter_cyanbridge/src/generated/cyan_bridge.g.dart';
import 'package:flutter_cyanbridge_example/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const diagnostic = MethodChannel('com.devsolux.cyanbridge/methods');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const prefix = 'dev.flutter.pigeon.flutter_cyanbridge.CyanBridgeHostApi.';
  const eventChannel =
      'dev.flutter.pigeon.flutter_cyanbridge.CyanBridgeFlutterApi.onEvent';
  final installed = <String>{};
  NativeAvailability availability({bool supported = true}) =>
      NativeAvailability(
        sdkAvailable: supported,
        bluetoothState: supported ? 'poweredOn' : 'unsupported',
        missingPermissions: [],
        commands: supported ? NativeCommand.values : [],
        mediaTransfer: supported,
        reason: supported ? null : 'Physical iOS device required.',
      );
  void host(String method, Future<Object?> Function(Object?) callback) {
    installed.add(method);
    messenger.setMockDecodedMessageHandler<Object?>(
      BasicMessageChannel<Object?>(
        '$prefix$method',
        CyanBridgeHostApi.pigeonChannelCodec,
      ),
      (message) async => <Object?>[await callback(message)],
    );
  }

  void emit(NativeEvent event) {
    ServicesBinding.instance.channelBuffers.push(
      eventChannel,
      CyanBridgeFlutterApi.pigeonChannelCodec.encodeMessage([event]),
      (_) {},
    );
  }

  setUp(() {
    messenger.setMockMethodCallHandler(diagnostic, (_) async => 'iOS 27.0');
    host('getAvailability', (_) async => availability());
    host('getRecoveryStatus', (_) async => null);
    host('dispose', (_) async => null);
  });
  tearDown(() {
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
    installed.clear();
  });
  testWidgets('maintenance keeps unrecorded hardware disabled', (tester) async {
    host('getValidationProfiles', (_) async => <String>[]);
    host('getRecoveryStatus', (_) async => null);
    await tester.pumpWidget(const CyanBridgeExampleApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Firmware and live preview'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('No approved hardware profiles'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(
              OutlinedButton,
              'Validate and prepare firmware',
            ),
          )
          .onPressed,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'loads capabilities without requesting permission or connecting',
    (tester) async {
      var prompts = 0;
      host('requestPermissions', (_) async {
        prompts++;
        return availability();
      });
      await tester.pumpWidget(const CyanBridgeExampleApp());
      await tester.pumpAndSettle();
      expect(find.text('Running on iOS 27.0'), findsOneWidget);
      expect(find.text('Connection: disconnected'), findsOneWidget);
      expect(prompts, 0);
      await tester.tap(find.text('Grant permissions'));
      await tester.pumpAndSettle();
      expect(prompts, 1);
      expect(find.text('Ready to scan.'), findsOneWidget);
    },
  );
  testWidgets(
    'scan connect battery capture and download use the native contract',
    (tester) async {
      host('startScan', (_) async {
        emit(
          NativeEvent(
            kind: NativeEventKind.discovered,
            device: NativeDevice(id: 'device', name: 'HeyCyan M01', rssi: -40),
          ),
        );
        return null;
      });
      host('connect', (_) async {
        emit(
          NativeEvent(
            kind: NativeEventKind.connection,
            connection: NativeConnectionState.connected,
          ),
        );
        return null;
      });
      host('execute', (message) async {
        final request =
            (message! as List<Object?>).single! as NativeCommandRequest;
        return request.command == NativeCommand.battery
            ? NativeCommandReply(
                battery: NativeBattery(percent: 80, charging: false),
              )
            : NativeCommandReply();
      });
      host(
        'beginMediaTransfer',
        (_) async => NativeTransfer(id: 'transfer', files: ['capture.jpg']),
      );
      host(
        'downloadMedia',
        (_) async => NativeMediaFile(
          name: 'capture.jpg',
          path: '/app/files/capture.jpg',
          bytes: 3,
        ),
      );
      var closed = 0;
      host('endMediaTransfer', (_) async {
        closed++;
        return null;
      });
      await tester.pumpWidget(const CyanBridgeExampleApp());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Scan'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('HeyCyan M01'));
      await tester.pumpAndSettle();
      expect(find.text('Connection: connected'), findsOneWidget);
      await Scrollable.ensureVisible(
        tester.element(find.text('Battery')),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Battery'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Battery: 80%'),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Battery: 80%'), findsOneWidget);
      await Scrollable.ensureVisible(
        tester.element(find.text('Take photo')),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Take photo'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.textContaining('Photo command acknowledged.'),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.textContaining('Photo command acknowledged.'),
        findsOneWidget,
      );
      await Scrollable.ensureVisible(
        tester.element(find.text('Download media')),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Download media'));
      await tester.pumpAndSettle();
      expect(closed, 1);
      await tester.scrollUntilVisible(
        find.textContaining('/app/files/capture.jpg'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('/app/files/capture.jpg'), findsOneWidget);
    },
  );
  testWidgets('simulator clearly reports unavailable vendor transport', (
    tester,
  ) async {
    host('getAvailability', (_) async => availability(supported: false));
    await tester.pumpWidget(const CyanBridgeExampleApp());
    await tester.pumpAndSettle();
    expect(find.text('Physical iOS device required.'), findsOneWidget);
    final scan = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Scan'),
    );
    expect(scan.onPressed, isNull);
  });
  testWidgets('native setup errors are visible and retryable', (tester) async {
    messenger.setMockMethodCallHandler(
      diagnostic,
      (_) async => throw PlatformException(code: 'native_failure'),
    );
    await tester.pumpWidget(const CyanBridgeExampleApp());
    await tester.pumpAndSettle();
    expect(find.textContaining('native_failure'), findsOneWidget);
    messenger.setMockMethodCallHandler(diagnostic, (_) async => 'Android 16');
    await tester.tap(find.text('Retry setup'));
    await tester.pumpAndSettle();
    expect(find.text('Running on Android 16'), findsOneWidget);
  });
  testWidgets('supports narrow screens and large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(3)),
          child: child!,
        ),
        home: const BridgePage(),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
