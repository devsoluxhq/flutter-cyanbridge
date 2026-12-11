// SPDX-License-Identifier: Apache-2.0
import 'package:flutter_cyanbridge/flutter_cyanbridge.dart';
import 'package:flutter_cyanbridge_example/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'offline compatibility navigation preserves native safety gates',
    (tester) async {
      const bridge = CyanBridge();
      final before = await bridge.getAvailability();
      expect(await bridge.getValidationProfiles(), isEmpty);
      expect(await bridge.getRecoveryStatus(), isNull);
      await tester.pumpWidget(const CyanBridgeExampleApp());
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Smart glasses compatibility'));
      await tester.pumpAndSettle();
      expect(find.text('Compatibility matrix'), findsOneWidget);
      expect(find.text('No physically validated models'), findsOneWidget);
      expect(find.text('None'), findsNWidgets(2));
      expect(find.text('Untested candidate'), findsNWidgets(3));
      expect(find.text('Unknown'), findsNWidgets(2));
      expect(find.text('Unsupported'), findsNWidgets(12));
      for (final name in [
        'HeyCyan W610',
        'Blackview BV100',
        'Anko / Kmart Camera Glasses, SKU 43700141',
        'MemoMind / XGIMI',
        'OTA/DFU and live preview safety',
        'Evidence sources and limits',
      ]) {
        await tester.ensureVisible(find.text(name));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: name);
      }
      expect(find.byType(OutlinedButton), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Connection: disconnected'), findsOneWidget);
      final after = await bridge.getAvailability();
      expect(after.sdkAvailable, before.sdkAvailable);
      expect(after.missingPermissions, before.missingPermissions);
      expect(await bridge.getValidationProfiles(), isEmpty);
      expect(await bridge.getRecoveryStatus(), isNull);

      // Deliberately invalid approval IDs are refused before any hardware work.
      final code = after.sdkAvailable
          ? 'hardware_validation_required'
          : 'sdk_unavailable';
      for (final action in <Future<Object?> Function()>[
        () => bridge.prepareFirmwareUpdate(
          profileId: 'unapproved',
          wifiPath: '/unapproved.swu',
          blePath: '/unapproved.bin',
        ),
        () => bridge.beginPreview(profileId: 'unapproved'),
      ]) {
        await expectLater(
          action(),
          throwsA(
            isA<CyanBridgeException>().having((e) => e.code, 'code', code),
          ),
        );
      }
      expect(await bridge.getRecoveryStatus(), isNull);
      expect(tester.takeException(), isNull);
    },
  );
}
