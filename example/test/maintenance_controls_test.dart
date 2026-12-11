// SPDX-License-Identifier: Apache-2.0
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_cyanbridge/src/generated/cyan_bridge.g.dart';
import 'package:flutter_cyanbridge_example/maintenance_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/native_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NativeHost host;
  setUp(() {
    host = NativeHost()..install();
  });
  tearDown(() => host.uninstall());
  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: MaintenancePage()));
    host.connection(NativeConnectionState.connected);
    await tester.pumpAndSettle();
  }

  Future<void> confirm(WidgetTester tester) async {
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Confirm operator action'),
          )
          .onPressed,
      isNull,
    );
    await tapFinder(tester, find.byType(CheckboxListTile));
    await tapText(tester, 'Confirm operator action');
  }

  Future<void> prepare(WidgetTester tester) async {
    await tester.enterText(
      find.widgetWithText(TextField, 'Approved Wi-Fi .swu absolute local path'),
      '/test-private/approved.swu',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Approved BLE .bin absolute local path'),
      '/test-private/approved.bin',
    );
    await tapText(tester, 'Validate and prepare firmware');
  }

  for (final ios in [false, true]) {
    testWidgets(
      'unapproved ${ios ? 'iOS' : 'Android'} disables firmware and preview',
      (tester) async {
        host.ios = ios;
        await open(tester);
        for (final label in [
          'Validate and prepare firmware',
          'Start paired Wi-Fi and BLE update',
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
        expect(host.count('prepareFirmwareUpdate'), 0);
        expect(host.count('beginPreview'), 0);
      },
    );
  }
  testWidgets(
    'paired start requires review, no stage percentage grants completion',
    (tester) async {
      host.profiles = ['test-profile'];
      host.host(
        'prepareFirmwareUpdate',
        (_) async => status('prepared', cancellable: true),
      );
      final started = Completer<NativeMaintenanceStatus>();
      host.host('startFirmwareUpdate', (_) => started.future);
      await open(tester);
      await prepare(tester);
      expect(host.count('startFirmwareUpdate'), 0);
      await tapText(tester, 'Start paired Wi-Fi and BLE update');
      expect(find.text('Review paired firmware update'), findsOneWidget);
      await tapText(tester, 'Cancel');
      expect(host.count('startFirmwareUpdate'), 0);
      await tapText(tester, 'Start paired Wi-Fi and BLE update');
      await tapFinder(tester, find.byType(CheckboxListTile));
      await tester.tap(find.text('Confirm operator action'));
      await tester.pump();
      expect(host.count('startFirmwareUpdate'), 1);
      host.emit(
        NativeEvent(
          kind: NativeEventKind.maintenance,
          maintenance: status('wifi_flashing', recovery: true, progress: 100),
        ),
      );
      await tester.pump();
      expect(find.textContaining('stage progress 100%'), findsOneWidget);
      expect(find.textContaining('Native result: completed'), findsNothing);
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Cancel prepared update'),
            )
            .onPressed,
        isNull,
      );
      host.journal = status('interrupted', recovery: true);
      started.completeError(PlatformException(code: 'hardware_disconnected'));
      await tester.pumpAndSettle();
      expect(find.textContaining('hardware_disconnected'), findsOneWidget);
      expect(find.textContaining('Native phase: interrupted'), findsOneWidget);
      expect(host.count('cancelFirmwareUpdate'), 0);
      expect(host.count('confirmFirmwareRecovery'), 0);
    },
  );
  for (final code in ['busy', 'foreground_required']) {
    testWidgets('$code start rejection keeps the prepared session', (
      tester,
    ) async {
      host.profiles = ['test-profile'];
      host.host(
        'prepareFirmwareUpdate',
        (_) async => status('prepared', cancellable: true),
      );
      host.host('startFirmwareUpdate', (_) async {
        if (host.count('startFirmwareUpdate') == 1) {
          throw PlatformException(code: code, message: 'No update started.');
        }
        return status('completed');
      });
      await open(tester);
      await prepare(tester);
      await tapText(tester, 'Start paired Wi-Fi and BLE update');
      await confirm(tester);
      expect(find.textContaining('CyanBridgeException($code)'), findsOneWidget);
      for (final label in [
        'Start paired Wi-Fi and BLE update',
        'Cancel prepared update',
      ]) {
        expect(
          tester
              .widget<OutlinedButton>(
                find.widgetWithText(OutlinedButton, label),
              )
              .onPressed,
          isNotNull,
          reason: label,
        );
      }
      await tapText(tester, 'Start paired Wi-Fi and BLE update');
      await confirm(tester);
      expect(host.count('startFirmwareUpdate'), 2);
      expect(find.textContaining('Native result: completed'), findsOneWidget);
      expect(host.count('cancelFirmwareUpdate'), 0);
    });
  }
  testWidgets('a preflight finishing after disposal is cancelled', (
    tester,
  ) async {
    host.profiles = ['test-profile'];
    final prepared = Completer<NativeMaintenanceStatus>();
    host.host('prepareFirmwareUpdate', (_) => prepared.future);
    host.host('cancelFirmwareUpdate', (_) async => status('cancelled'));
    await open(tester);
    await tester.enterText(
      find.widgetWithText(TextField, 'Approved Wi-Fi .swu absolute local path'),
      '/test-private/approved.swu',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Approved BLE .bin absolute local path'),
      '/test-private/approved.bin',
    );
    await tester.ensureVisible(find.text('Validate and prepare firmware'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Validate and prepare firmware'));
    await tester.pump();
    expect(host.count('prepareFirmwareUpdate'), 1);
    await tester.pumpWidget(const SizedBox());
    prepared.complete(status('prepared', cancellable: true));
    await tester.pumpAndSettle();
    expect(
      host.calls.singleWhere((c) => c.method == 'cancelFirmwareUpdate').args,
      ['test-operation'],
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets('a preview attaching after disposal is closed', (tester) async {
    host.profiles = ['test-profile'];
    final attached = Completer<NativePreview>();
    host.host('beginPreview', (_) => attached.future);
    host.host('endPreview', (_) async => null);
    await open(tester);
    await tester.enterText(
      find.widgetWithText(
        TextField,
        'Hotspot password (iOS; empty for open network)',
      ),
      'test-only-password',
    );
    await tapText(tester, 'Attach live preview');
    await tapFinder(tester, find.byType(CheckboxListTile));
    await tester.tap(find.text('Confirm operator action'));
    await tester.pump();
    await tester.pump();
    expect(host.count('beginPreview'), 1);
    final reads = host.count('getRecoveryStatus');
    await tester.pumpWidget(const SizedBox());
    attached.complete(NativePreview(id: 'test-preview', textureId: 1));
    await tester.pumpAndSettle();
    expect(host.calls.singleWhere((c) => c.method == 'endPreview').args, [
      'test-preview',
    ]);
    expect(host.count('getRecoveryStatus'), reads);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'prepared cancellation is explicit and reconciles the native lock',
    (tester) async {
      host.profiles = ['test-profile'];
      host.host(
        'prepareFirmwareUpdate',
        (_) async => status('prepared', cancellable: true),
      );
      host.host('cancelFirmwareUpdate', (_) async => status('cancelled'));
      await open(tester);
      await prepare(tester);
      await tapText(tester, 'Cancel prepared update');
      expect(host.count('cancelFirmwareUpdate'), 1);
      expect(host.count('startFirmwareUpdate'), 0);
      expect(
        find.text('No native recovery lock currently reported.'),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'recovery acknowledgement needs performed-procedure confirmation',
    (tester) async {
      host.journal = status('interrupted', recovery: true);
      host.host('reconcileFirmwareUpdate', (_) async => host.journal!);
      host.host('confirmFirmwareRecovery', (_) async {
        host.journal = null;
        return status('recovered');
      });
      await open(tester);
      await tapText(tester, 'Reconcile interrupted firmware');
      expect(host.count('reconcileFirmwareUpdate'), 1);
      expect(host.count('confirmFirmwareRecovery'), 0);
      await tapText(tester, 'I completed the validated firmware recovery');
      await tapText(tester, 'Cancel');
      expect(host.count('confirmFirmwareRecovery'), 0);
      await tapText(tester, 'I completed the validated firmware recovery');
      await confirm(tester);
      expect(
        host.calls
            .singleWhere((c) => c.method == 'confirmFirmwareRecovery')
            .args
            .single,
        'test-operation',
      );
      expect(
        find.text('No native recovery lock currently reported.'),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'preview close preserves exit journal and acknowledgement is separate',
    (tester) async {
      host.profiles = ['test-profile'];
      host.host(
        'beginPreview',
        (_) async => NativePreview(id: 'test-preview', textureId: 1),
      );
      host.host('endPreview', (_) async {
        host.journal = status('preview_external_exit_required', recovery: true);
        return null;
      });
      host.host('confirmPreviewExit', (_) async {
        host.journal = null;
        return status('preview_exited');
      });
      await open(tester);
      await tester.enterText(
        find.widgetWithText(
          TextField,
          'Hotspot password (iOS; empty for open network)',
        ),
        'test-only-password',
      );
      await tapText(tester, 'Attach live preview');
      expect(host.count('beginPreview'), 0);
      await confirm(tester);
      expect(find.byType(Texture), findsOneWidget);
      expect(
        tester
            .widget<TextField>(
              find.widgetWithText(
                TextField,
                'Hotspot password (iOS; empty for open network)',
              ),
            )
            .controller!
            .text,
        isEmpty,
      );
      await tapText(tester, 'Close local preview');
      expect(host.count('endPreview'), 1);
      expect(find.byType(Texture), findsNothing);
      expect(
        find.textContaining('Native phase: preview_external_exit_required'),
        findsOneWidget,
      );
      expect(host.count('confirmPreviewExit'), 0);
      await tapText(tester, 'I performed the validated external exit');
      await confirm(tester);
      expect(host.count('confirmPreviewExit'), 1);
      expect(
        find.text('No native recovery lock currently reported.'),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'failed preview attach exposes native exit lock without false idle',
    (tester) async {
      host.profiles = ['test-profile'];
      host.host('beginPreview', (_) async {
        host.journal = status('preview_external_exit_required', recovery: true);
        throw PlatformException(code: 'preview_timeout');
      });
      await open(tester);
      await tapText(tester, 'Attach live preview');
      await confirm(tester);
      expect(find.textContaining('preview_timeout'), findsOneWidget);
      expect(
        find.textContaining('Native phase: preview_external_exit_required'),
        findsOneWidget,
      );
      expect(
        find.text('No native recovery lock currently reported.'),
        findsNothing,
      );
      expect(host.count('confirmPreviewExit'), 0);
    },
  );
  testWidgets(
    'failed prepared cancellation rereads and preserves the recovery lock',
    (tester) async {
      host.profiles = ['test-profile'];
      host.host(
        'prepareFirmwareUpdate',
        (_) async => status('prepared', cancellable: true),
      );
      host.host('cancelFirmwareUpdate', (_) async {
        host.journal = status('interrupted', recovery: true);
        throw PlatformException(code: 'cleanup_failed');
      });
      await open(tester);
      await prepare(tester);
      await tapText(tester, 'Cancel prepared update');
      expect(find.textContaining('cleanup_failed'), findsOneWidget);
      expect(find.textContaining('Native phase: interrupted'), findsOneWidget);
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(
                OutlinedButton,
                'Start paired Wi-Fi and BLE update',
              ),
            )
            .onPressed,
        isNull,
      );
      expect(host.count('startFirmwareUpdate'), 0);
      expect(host.count('confirmFirmwareRecovery'), 0);
    },
  );
  testWidgets(
    'failed local preview cleanup still preserves external exit requirement',
    (tester) async {
      host.profiles = ['test-profile'];
      host.host(
        'beginPreview',
        (_) async => NativePreview(id: 'test-preview', textureId: 1),
      );
      host.host('endPreview', (_) async {
        host.journal = status('preview_external_exit_required', recovery: true);
        throw PlatformException(code: 'cleanup_failed');
      });
      await open(tester);
      await tapText(tester, 'Attach live preview');
      await confirm(tester);
      await tapText(tester, 'Close local preview');
      expect(find.byType(Texture), findsNothing);
      expect(find.textContaining('cleanup_failed'), findsOneWidget);
      expect(
        find.textContaining('Native phase: preview_external_exit_required'),
        findsOneWidget,
      );
      expect(host.count('confirmPreviewExit'), 0);
    },
  );
}
