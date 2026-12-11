// SPDX-License-Identifier: Apache-2.0
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_cyanbridge/src/generated/cyan_bridge.g.dart';
import 'package:flutter_cyanbridge_example/main.dart';
import 'package:flutter_cyanbridge_example/maintenance_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/native_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NativeHost host;
  setUp(() => host = NativeHost()..install());
  tearDown(() => host.uninstall());

  OutlinedButton button(WidgetTester tester, String label) =>
      tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, label));
  NativeAvailability unavailable({bool permission = false}) => host.availability
    ..bluetoothState = permission ? 'poweredOn' : 'poweredOff'
    ..missingPermissions = permission ? ['bluetooth'] : [];

  for (final ios in [false, true]) {
    testWidgets('${ios ? 'iOS' : 'Android'} scan requires radio readiness', (
      tester,
    ) async {
      host.ios = ios;
      host.host('getAvailability', (_) async => unavailable());
      await tester.pumpWidget(const CyanBridgeExampleApp());
      await tester.pumpAndSettle();
      expect(button(tester, 'Scan').onPressed, isNull);
      expect(button(tester, 'Grant permissions').onPressed, isNotNull);
      expect(host.count('startScan'), 0);
    });
  }

  testWidgets('known missing permissions disable connected device work', (
    tester,
  ) async {
    await host.connectedApp(tester);
    host.host('getAvailability', (_) async => unavailable(permission: true));
    await tapText(tester, 'Refresh capabilities');
    for (final label in [
      'Take photo',
      'Open media session',
      'Read volume',
      'Read device bluetooth',
    ]) {
      expect(button(tester, label).onPressed, isNull, reason: label);
    }
    expect(button(tester, 'Disconnect').onPressed, isNotNull);
  });

  testWidgets('late availability cannot undo a newer radio event', (
    tester,
  ) async {
    final pending = Completer<NativeAvailability>();
    host.host('getAvailability', (_) => pending.future);
    await tester.pumpWidget(const CyanBridgeExampleApp());
    await tester.pump();
    host.emit(
      NativeEvent(kind: NativeEventKind.bluetooth, message: 'poweredOff'),
    );
    await tester.pump();
    pending.complete(host.availability);
    await tester.pumpAndSettle();
    expect(button(tester, 'Scan').onPressed, isNull);
  });

  testWidgets('late setup journal read preserves newer maintenance lock', (
    tester,
  ) async {
    final pending = Completer<NativeMaintenanceStatus?>();
    host.host('getRecoveryStatus', (_) => pending.future);
    await tester.pumpWidget(const CyanBridgeExampleApp());
    await tester.pump();
    host.emit(
      NativeEvent(
        kind: NativeEventKind.maintenance,
        maintenance: status('interrupted', recovery: true),
      ),
    );
    await tester.pump();
    pending.complete(null);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Maintenance lock: interrupted'),
      findsOneWidget,
    );
    expect(button(tester, 'Scan').onPressed, isNull);
    expect(host.count('confirmFirmwareRecovery'), 0);
  });

  testWidgets('batch cancellation does not request another file', (
    tester,
  ) async {
    host.host(
      'beginMediaTransfer',
      (_) async => NativeTransfer(id: 'batch', files: ['one.jpg', 'two.jpg']),
    );
    final first = Completer<NativeMediaFile>();
    host.host('downloadMedia', (_) => first.future);
    host.host('endMediaTransfer', (_) async => null);
    await host.connectedApp(tester);
    await tester.ensureVisible(find.text('Download media'));
    await tester.tap(find.text('Download media'));
    await tester.pump();
    await tester.ensureVisible(find.text('Close / cancel media session'));
    await tester.tap(find.text('Close / cancel media session'));
    await tester.pump();
    first.complete(
      NativeMediaFile(name: 'one.jpg', path: '/test-private/one.jpg', bytes: 1),
    );
    await tester.pumpAndSettle();
    expect(host.count('downloadMedia'), 1);
    expect(host.count('endMediaTransfer'), 1);
    expect(find.textContaining('/test-private/one.jpg'), findsNothing);
    expect(find.textContaining('Active media session:'), findsNothing);
    expect(find.textContaining('Transfer is closed.'), findsNothing);
  });

  testWidgets('maintenance requires a connected unit even with a profile', (
    tester,
  ) async {
    host.profiles = ['test-profile'];
    await tester.pumpWidget(const MaterialApp(home: MaintenancePage()));
    await tester.pumpAndSettle();
    expect(button(tester, 'Validate and prepare firmware').onPressed, isNull);
    expect(button(tester, 'Attach live preview').onPressed, isNull);
    expect(
      button(tester, 'Refresh records and recovery state').onPressed,
      isNotNull,
    );
  });

  testWidgets('late maintenance journal read cannot report false idle', (
    tester,
  ) async {
    final pending = Completer<NativeMaintenanceStatus?>();
    host.host('getRecoveryStatus', (_) => pending.future);
    await tester.pumpWidget(const MaterialApp(home: MaintenancePage()));
    await tester.pump();
    host.emit(
      NativeEvent(
        kind: NativeEventKind.maintenance,
        maintenance: status('preview_external_exit_required', recovery: true),
      ),
    );
    await tester.pump();
    pending.complete(null);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Native phase: preview_external_exit_required'),
      findsOneWidget,
    );
    expect(
      find.text('No native recovery lock currently reported.'),
      findsNothing,
    );
    expect(host.count('confirmPreviewExit'), 0);
  });

  testWidgets('disconnect during preview review sends no attach', (
    tester,
  ) async {
    host.profiles = ['test-profile'];
    host.host(
      'beginPreview',
      (_) async => NativePreview(id: 'preview', textureId: 1),
    );
    await tester.pumpWidget(const MaterialApp(home: MaintenancePage()));
    host.connection(NativeConnectionState.connected);
    await tester.pumpAndSettle();
    await tapText(tester, 'Attach live preview');
    host.connection(NativeConnectionState.disconnected);
    await tester.pump();
    await tapFinder(tester, find.byType(CheckboxListTile));
    await tapText(tester, 'Confirm operator action');
    expect(host.count('beginPreview'), 0);
    expect(host.count('confirmPreviewExit'), 0);
  });

  testWidgets('stop scan remains available with unknown radio readiness', (
    tester,
  ) async {
    await tester.pumpWidget(const CyanBridgeExampleApp());
    await tester.pumpAndSettle();
    await tapText(tester, 'Scan');
    host.emit(
      NativeEvent(kind: NativeEventKind.bluetooth, message: 'poweredOff'),
    );
    await tester.pumpAndSettle();
    expect(button(tester, 'Stop scan').onPressed, isNotNull);
    expect(
      tester
          .widget<ListTile>(find.widgetWithText(ListTile, 'Test bench unit'))
          .onTap,
      isNull,
    );
    await tapText(tester, 'Stop scan');
    expect(host.count('stopScan'), 1);
    expect(button(tester, 'Scan').onPressed, isNull);
    host.emit(
      NativeEvent(kind: NativeEventKind.bluetooth, message: 'poweredOn'),
    );
    await tester.pumpAndSettle();
    await tapText(tester, 'Refresh capabilities');
    expect(button(tester, 'Scan').onPressed, isNotNull);
    expect(host.count('connect'), 0);
  });

  testWidgets('permission reply cannot restore readiness after a radio event', (
    tester,
  ) async {
    await tester.pumpWidget(const CyanBridgeExampleApp());
    await tester.pumpAndSettle();
    final pending = Completer<NativeAvailability>();
    host.host('requestPermissions', (_) => pending.future);
    await tester.tap(find.text('Grant permissions'));
    await tester.pump();
    host.emit(
      NativeEvent(kind: NativeEventKind.bluetooth, message: 'poweredOff'),
    );
    await tester.pump();
    pending.complete(host.availability);
    await tester.pumpAndSettle();
    expect(button(tester, 'Scan').onPressed, isNull);
    expect(find.text('Ready to scan.'), findsNothing);
  });

  testWidgets(
    'maintenance rejects a stale radio read and permits explicit refresh',
    (tester) async {
      host.profiles = ['test-profile'];
      final pending = Completer<NativeAvailability>();
      host.host('getAvailability', (_) => pending.future);
      await tester.pumpWidget(const MaterialApp(home: MaintenancePage()));
      host.connection(NativeConnectionState.connected);
      await tester.pump();
      host.emit(
        NativeEvent(kind: NativeEventKind.bluetooth, message: 'poweredOff'),
      );
      await tester.pump();
      pending.complete(host.availability);
      await tester.pumpAndSettle();
      expect(button(tester, 'Validate and prepare firmware').onPressed, isNull);
      expect(button(tester, 'Attach live preview').onPressed, isNull);
      host.emit(
        NativeEvent(kind: NativeEventKind.bluetooth, message: 'poweredOn'),
      );
      host.host('getAvailability', (_) async => host.availability);
      await tester.pumpAndSettle();
      await tapText(tester, 'Refresh records and recovery state');
      expect(
        button(tester, 'Validate and prepare firmware').onPressed,
        isNotNull,
      );
      expect(host.count('prepareFirmwareUpdate'), 0);
      expect(host.count('beginPreview'), 0);
    },
  );

  testWidgets('prepared cleanup stays available after radio invalidation', (
    tester,
  ) async {
    host.profiles = ['test-profile'];
    host.host(
      'prepareFirmwareUpdate',
      (_) async => status('prepared', cancellable: true),
    );
    host.host('cancelFirmwareUpdate', (_) async => status('cancelled'));
    await tester.pumpWidget(const MaterialApp(home: MaintenancePage()));
    host.connection(NativeConnectionState.connected);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Approved Wi-Fi .swu absolute local path'),
      '/test-private/pair.swu',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Approved BLE .bin absolute local path'),
      '/test-private/pair.bin',
    );
    await tapText(tester, 'Validate and prepare firmware');
    host.emit(
      NativeEvent(kind: NativeEventKind.bluetooth, message: 'poweredOff'),
    );
    await tester.pumpAndSettle();
    expect(
      button(tester, 'Start paired Wi-Fi and BLE update').onPressed,
      isNull,
    );
    expect(button(tester, 'Cancel prepared update').onPressed, isNotNull);
    await tapText(tester, 'Cancel prepared update');
    expect(host.count('cancelFirmwareUpdate'), 1);
    expect(host.count('startFirmwareUpdate'), 0);
  });

  testWidgets('failed recovery read on return blocks ordinary work', (
    tester,
  ) async {
    await host.connectedApp(tester);
    await tester.tap(find.byTooltip('Firmware and live preview'));
    await tester.pumpAndSettle();
    host.host(
      'getRecoveryStatus',
      (_) async => throw PlatformException(code: 'journal_unreadable'),
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.textContaining('journal_unreadable'), findsOneWidget);
    expect(button(tester, 'Take photo').onPressed, isNull);
    host.host('getRecoveryStatus', (_) async => null);
    await tapText(tester, 'Retry setup');
    expect(button(tester, 'Take photo').onPressed, isNotNull);
    expect(host.commands, isEmpty);
  });

  testWidgets('firmware review cannot start after native interruption', (
    tester,
  ) async {
    host.profiles = ['test-profile'];
    host.host(
      'prepareFirmwareUpdate',
      (_) async => status('prepared', cancellable: true),
    );
    await tester.pumpWidget(const MaterialApp(home: MaintenancePage()));
    host.connection(NativeConnectionState.connected);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Approved Wi-Fi .swu absolute local path'),
      '/test-private/pair.swu',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Approved BLE .bin absolute local path'),
      '/test-private/pair.bin',
    );
    await tapText(tester, 'Validate and prepare firmware');
    await tapText(tester, 'Start paired Wi-Fi and BLE update');
    host.journal = status('interrupted', recovery: true);
    host.emit(
      NativeEvent(kind: NativeEventKind.maintenance, maintenance: host.journal),
    );
    await tester.pump();
    await tapFinder(tester, find.byType(CheckboxListTile));
    await tapText(tester, 'Confirm operator action');
    expect(host.count('startFirmwareUpdate'), 0);
    expect(host.count('cancelFirmwareUpdate'), 0);
    expect(host.count('confirmFirmwareRecovery'), 0);
    expect(find.textContaining('Native phase: interrupted'), findsOneWidget);
  });

  testWidgets('statuses without a recovery flag reread the journal', (
    tester,
  ) async {
    host.journal = status('interrupted', recovery: true);
    await tester.pumpWidget(const CyanBridgeExampleApp());
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Maintenance lock: interrupted'),
      findsOneWidget,
    );
    final reads = host.count('getRecoveryStatus');
    host.journal = null;
    host.emit(
      NativeEvent(
        kind: NativeEventKind.maintenance,
        maintenance: status('reconciled_original'),
      ),
    );
    await tester.pumpAndSettle();
    expect(host.count('getRecoveryStatus'), reads + 1);
    expect(find.textContaining('Maintenance lock'), findsNothing);
    expect(button(tester, 'Scan').onPressed, isNotNull);
    host.journal = status('prepared', cancellable: true);
    host.emit(
      NativeEvent(kind: NativeEventKind.maintenance, maintenance: host.journal),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Maintenance lock: prepared'), findsOneWidget);
    expect(button(tester, 'Scan').onPressed, isNull);
    host.host(
      'getRecoveryStatus',
      (_) async => throw PlatformException(code: 'journal_unreadable'),
    );
    host.emit(
      NativeEvent(
        kind: NativeEventKind.maintenance,
        maintenance: status('cancelled'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('journal_unreadable'), findsOneWidget);
    expect(button(tester, 'Scan').onPressed, isNull);
    expect(host.count('confirmFirmwareRecovery'), 0);
  });

  testWidgets(
    'leaving maintenance cancels a prepared update before rereading',
    (tester) async {
      host.profiles = ['test-profile'];
      host.host('prepareFirmwareUpdate', (_) async {
        host.journal = status('prepared', cancellable: true);
        return host.journal!;
      });
      host.host('cancelFirmwareUpdate', (_) async {
        host.journal = null;
        return status('cancelled');
      });
      await host.connectedApp(tester);
      await tester.tap(find.byTooltip('Firmware and live preview'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(
          TextField,
          'Approved Wi-Fi .swu absolute local path',
        ),
        '/test-private/pair.swu',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Approved BLE .bin absolute local path'),
        '/test-private/pair.bin',
      );
      await tapText(tester, 'Validate and prepare firmware');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(MaintenancePage), findsNothing);
      final methods = host.calls.map((c) => c.method).toList();
      expect(methods.where((m) => m == 'cancelFirmwareUpdate'), hasLength(1));
      expect(
        methods.lastIndexOf('getRecoveryStatus'),
        greaterThan(methods.indexOf('cancelFirmwareUpdate')),
      );
      expect(find.textContaining('Maintenance lock'), findsNothing);
      expect(button(tester, 'Take photo').onPressed, isNotNull);
      expect(host.count('startFirmwareUpdate'), 0);
    },
  );
}
