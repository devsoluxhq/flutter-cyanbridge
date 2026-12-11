// SPDX-License-Identifier: Apache-2.0
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_cyanbridge_example/validation_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/native_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NativeHost host;
  late ValidationRun run;
  late Map<String, Object?> current;
  String? copied;
  setUp(() {
    host = NativeHost()..install();
    run = ValidationRun();
    copied = null;
    current = {
      'deviceId': 'test-unit',
      'platform': 'Android test',
      'connection': 'connected',
      'versions': {
        'hardware': 'test-hw',
        'firmware': 'test-ble',
        'wifiHardware': 'test-wifi-hw',
        'wifiFirmware': 'test-wifi',
      },
      'events': <Map<String, Object?>>[
        {'deviceId': 'test-unit', 'message': 'Observed test ACK.'},
        {'deviceId': 'other-unit', 'message': 'Other unit event.'},
      ],
    };
    host.messenger.setMockMethodCallHandler(SystemChannels.platform, (
      call,
    ) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
  });
  tearDown(() {
    host.messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    host.uninstall();
  });
  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ValidationPage(run: run, snapshot: () => current),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'manual report starts not run, binds unit and cannot grant approval',
    (tester) async {
      await open(tester);
      await tapText(tester, 'Capture current unit');
      await tapText(tester, 'Copy validation report');
      final report = jsonDecode(copied!) as Map<String, dynamic>;
      expect(report['grantsHardwareApproval'], false);
      expect(report['context']['deviceId'], 'test-unit');
      expect(report['context'].containsKey('events'), false);
      expect((report['cases'] as List).length, validationCases.length);
      expect(
        (report['cases'] as List).every((c) => c['outcome'] == 'not run'),
        true,
      );
      expect((report['recentObservations'] as List).length, 1);
      expect(host.commands, isEmpty);
      expect(host.count('prepareFirmwareUpdate'), 0);
      expect(host.count('confirmPreviewExit'), 0);
      expect(host.profiles, isEmpty);
      expect(host.journal, isNull);
    },
  );
  testWidgets(
    'pass needs an observation and copying retains self-reported status',
    (tester) async {
      await open(tester);
      await tapText(tester, 'Capture current unit');
      await tapText(tester, 'Permissions and radios');
      await tapFinder(
        tester,
        find.byWidgetPredicate((w) => w is DropdownButtonFormField),
      );
      await tester.tap(find.text('pass').last);
      await tester.pumpAndSettle();
      await tapText(tester, 'Save observation');
      expect(find.textContaining('Record what you observed'), findsOneWidget);
      expect(run.observations, isEmpty);
      await tester.enterText(
        find.widgetWithText(
          TextFormField,
          'Observed result and evidence reference',
        ),
        'Synthetic widget evidence only; not physical acceptance.',
      );
      await tapText(tester, 'Save observation');
      expect(run.observations['permissions']!.outcome, 'pass');
      await tapText(tester, 'Copy validation report');
      expect(jsonDecode(copied!)['grantsHardwareApproval'], false);
      expect(host.commands, isEmpty);
    },
  );
  testWidgets(
    'unit change during editing cannot save under previous identity',
    (tester) async {
      await open(tester);
      await tapText(tester, 'Capture current unit');
      await tapText(tester, 'Permissions and radios');
      await tester.enterText(
        find.widgetWithText(
          TextFormField,
          'Observed result and evidence reference',
        ),
        'Wrong unit observation',
      );
      current = {...current, 'deviceId': 'other-unit'};
      await tapText(tester, 'Save observation');
      expect(run.observations, isEmpty);
      expect(find.textContaining('Unit changed while editing'), findsOneWidget);
      expect(find.textContaining('current connection differs'), findsOneWidget);
      await tapText(tester, 'Copy validation report');
      final report = jsonDecode(copied!);
      expect(report['context']['deviceId'], 'test-unit');
      expect(report['currentUnitMatchesContext'], false);
      expect(
        (report['recentObservations'] as List).single['deviceId'],
        'test-unit',
      );
    },
  );
  testWidgets('new run confirmation only clears manual notes', (tester) async {
    host.journal = status('interrupted', recovery: true);
    run.details['operator'] = 'Synthetic operator note';
    run.observations['firmware'] = (
      outcome: 'blocked',
      notes: 'No physical unit',
    );
    await open(tester);
    await tapText(tester, 'New run');
    await tapText(tester, 'Keep notes');
    expect(run.observations, isNotEmpty);
    await tapText(tester, 'New run');
    await tapText(tester, 'Clear manual notes');
    expect(run.details, isEmpty);
    expect(run.observations, isEmpty);
    expect(run.context, isNull);
    expect(host.journal!.requiresRecovery, true);
    expect(host.calls, isEmpty);
  });
  testWidgets('guide remains usable with narrow large text', (tester) async {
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
        home: ValidationPage(run: run, snapshot: () => current),
      ),
    );
    await tester.pumpAndSettle();
    await tapText(tester, 'Capture current unit');
    expect(run.context, isNotNull);
    expect(tester.takeException(), isNull);
  });
}
