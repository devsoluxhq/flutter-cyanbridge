import 'package:flutter/services.dart';
import 'package:flutter_cyanbridge/flutter_cyanbridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:flutter_cyanbridge_example/main.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('native plugin is registered and returns a platform version', (
    _,
  ) async {
    final version = await const CyanBridge().getPlatformVersion();
    expect(version, matches(RegExp(r'^(Android|iOS) \S+')));
  });

  testWidgets('unknown native methods report not implemented', (_) async {
    const channel = MethodChannel('com.devsolux.cyanbridge/methods');
    await expectLater(
      channel.invokeMethod<Object?>('unknown'),
      throwsA(isA<MissingPluginException>()),
    );
  });

  testWidgets(
    'typed native capability channel is registered without permission prompts',
    (_) async {
      final availability = await const CyanBridge().getAvailability();
      if (!availability.sdkAvailable) {
        expect(availability.reason, isNotEmpty);
        await expectLater(
          const CyanBridge().initialize(),
          throwsA(
            isA<CyanBridgeException>().having(
              (e) => e.code,
              'code',
              'sdk_unavailable',
            ),
          ),
        );
      } else {
        expect(availability.commands, contains(DeviceCommand.deviceInfo));
      }
    },
  );
  testWidgets(
    'maintenance defaults to no approved hardware through native channels',
    (_) async {
      const bridge = CyanBridge();
      expect(await bridge.getValidationProfiles(), isEmpty);
      expect(await bridge.getRecoveryStatus(), isNull);
      final available = await bridge.getAvailability();
      final code = available.sdkAvailable
          ? 'hardware_validation_required'
          : 'sdk_unavailable';
      await expectLater(
        bridge.prepareFirmwareUpdate(
          profileId: 'unapproved',
          wifiPath: '/unapproved.swu',
          blePath: '/unapproved.bin',
        ),
        throwsA(isA<CyanBridgeException>().having((e) => e.code, 'code', code)),
      );
      await expectLater(
        bridge.beginPreview(profileId: 'unapproved'),
        throwsA(isA<CyanBridgeException>().having((e) => e.code, 'code', code)),
      );
      if (!available.sdkAvailable) {
        for (final action in <Future<Object?> Function()>[
          bridge.getDeviceMacAddress,
          bridge.findDevice,
          bridge.startSpeechRecognition,
          bridge.startSpeaking,
          bridge.startTranslation,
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
                'sdk_unavailable',
              ),
            ),
          );
        }
        await expectLater(
          bridge.confirmFirmwareRecovery('unapproved'),
          throwsA(
            isA<CyanBridgeException>().having(
              (e) => e.code,
              'code',
              'sdk_unavailable',
            ),
          ),
        );
      }
    },
  );
  testWidgets(
    'example reads native capabilities and offers manual validation without approval',
    (tester) async {
      await tester.pumpWidget(const CyanBridgeExampleApp());
      await tester.pumpAndSettle();
      expect(find.textContaining('Running on '), findsOneWidget);
      expect(find.text('Connection: disconnected'), findsOneWidget);
      final availability = await const CyanBridge().getAvailability();
      if (!availability.sdkAvailable) {
        expect(
          tester
              .widget<OutlinedButton>(
                find.widgetWithText(OutlinedButton, 'Scan'),
              )
              .onPressed,
          isNull,
        );
      }
      await tester.tap(find.byTooltip('Physical validation guide'));
      await tester.pumpAndSettle();
      expect(find.text('Manual bench observations'), findsOneWidget);
      expect(find.textContaining('No unit context captured'), findsOneWidget);
      expect(await const CyanBridge().getValidationProfiles(), isEmpty);
      expect(await const CyanBridge().getRecoveryStatus(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Firmware and live preview'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('No approved hardware profiles'),
        findsOneWidget,
      );
      for (final label in [
        'Validate and prepare firmware',
        'Attach live preview',
      ]) {
        expect(
          tester
              .widget<OutlinedButton>(
                find.widgetWithText(OutlinedButton, label),
              )
              .onPressed,
          isNull,
        );
      }
      expect(tester.takeException(), isNull);
    },
  );
}
