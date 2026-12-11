// SPDX-License-Identifier: Apache-2.0
// NativeHost is a synthetic, test-only boundary; no glasses are connected.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_cyanbridge/src/generated/cyan_bridge.g.dart';
import 'package:flutter_cyanbridge_example/compatibility_page.dart';
import 'package:flutter_cyanbridge_example/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/native_host.dart';

typedef _Status = ({String android, String ios});

String _read(String path) => File('../$path').readAsStringSync();

Map<String, _Status> _rows(String source, {required bool readme}) {
  final rows = <String, _Status>{};
  for (final line in source.split('\n').where((l) => l.startsWith('|'))) {
    final parts = line.split('|');
    final cells = parts
        .sublist(1, parts.length - 1)
        .map((c) => c.trim())
        .toList();
    if (cells.length != 4) continue;
    final android = cells[readme ? 2 : 1], ios = cells[readme ? 3 : 2];
    if (!{'Untested candidate', 'Unknown', 'Unsupported'}.contains(android)) {
      continue;
    }
    expect(
      rows.containsKey(cells.first),
      isFalse,
      reason: 'Duplicate model row',
    );
    rows[cells.first] = (android: android, ios: ios);
  }
  return rows;
}

Finder _entry(WidgetTester tester, String name) {
  Element? entry;
  tester.element(find.text(name)).visitAncestorElements((element) {
    if (element.widget is Column) {
      entry = element;
      return false;
    }
    return true;
  });
  expect(entry, isNotNull, reason: 'Model must own its platform status rows');
  return find.byElementPredicate((element) => identical(element, entry));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NativeHost host;
  setUp(() => host = NativeHost()..install());
  tearDown(() => host.uninstall());

  testWidgets('every model owns the exact README and guide platform statuses', (
    tester,
  ) async {
    final readme = _read('README.md');
    final guide = _read('doc/smart-glasses-compatibility.md');
    final guideRows = _rows(guide, readme: false);
    final readmeRows = _rows(readme, readme: true);
    final unsupported = RegExp(
      r'\*\*Unsupported on both platforms:\*\* ([\s\S]*?)\n\n',
    ).firstMatch(readme);
    expect(guideRows, hasLength(10));
    expect(readmeRows, hasLength(4));
    expect(unsupported, isNotNull);
    await tester.pumpWidget(const MaterialApp(home: CompatibilityPage()));
    for (final model in guideRows.entries) {
      final status = model.value;
      if (status.android != 'Unsupported') {
        expect(readmeRows[model.key], status, reason: model.key);
      } else {
        expect(unsupported!.group(1), contains(model.key));
      }
      final entry = _entry(tester, model.key);
      final table = find.descendant(of: entry, matching: find.byType(Table));
      final rows = tester.widget<Table>(table).children;
      expect(rows, hasLength(2));
      for (final pair in [
        (0, 'Android', status.android),
        (1, 'Physical iOS', status.ios),
      ]) {
        final widgets = rows[pair.$1].children;
        expect((widgets[0] as Padding).child, isA<Text>());
        expect(((widgets[0] as Padding).child! as Text).data, pair.$2);
        expect(((widgets[1] as Padding).child! as Text).data, pair.$3);
      }
    }
    expect(host.calls, isEmpty);
  });

  testWidgets('reference SDK and platform minimums match consuming configs', (
    tester,
  ) async {
    final android = _read('android/build.gradle.kts');
    final api = RegExp(r'minSdk = (\d+)').firstMatch(android)![1]!;
    final aar = RegExp(r'com.devsolux.vendor:heycyan:([\d.]+)')
        .firstMatch(android)![1]!;
    final pod = _read('ios/flutter_cyanbridge.podspec');
    final ios = RegExp(r"s.platform\s*= :ios, '([^']+)'").firstMatch(pod)![1]!;
    expect(
      _read('ios/flutter_cyanbridge/Package.swift'),
      contains('.iOS("$ios")'),
    );
    final version = RegExp(
      r'^version: (\S+)',
      multiLine: true,
    ).firstMatch(_read('pubspec.yaml'))![1]!;
    final reviewed = RegExp(r'Evidence reviewed: \*\*([0-9-]+)\*\*')
        .firstMatch(_read('doc/smart-glasses-compatibility.md'))![1]!;
    await tester.pumpWidget(const MaterialApp(home: CompatibilityPage()));
    expect(find.textContaining('flutter_cyanbridge $version'), findsOneWidget);
    expect(find.textContaining('Evidence reviewed $reviewed'), findsOneWidget);
    expect(find.textContaining('Android API $api+'), findsOneWidget);
    expect(find.textContaining('HeyCyan AAR $aar'), findsOneWidget);
    expect(
      find.textContaining(
        'Physical arm64 iOS ${ios.replaceFirst(RegExp(r'\.0$'), '')}+',
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'reference states platform network and permission prerequisites',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: CompatibilityPage()));
      final platformCopy = tester
          .widget<Text>(find.textContaining('Android API '))
          .data!;
      for (final requirement in [
        'matching Wi-Fi Direct network',
        'QCSDK-provided hotspot credentials/IP',
        'requestPermissions(mediaTransfer: true)',
        'getAvailability() does not check Android media permissions',
        'iOS local-network/hotspot access is resolved during use',
        'availability.ready checks SDK, Bluetooth and reported permissions',
      ]) {
        expect(platformCopy, contains(requirement));
      }
      expect(host.calls, isEmpty);
    },
  );

  testWidgets('profile enumeration and labels cannot imply feature approval', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: CompatibilityPage()));
    final safetyCopy = tester
        .widget<Text>(
          find.textContaining('The host reviews physical acceptance evidence;'),
        )
        .data!;
    for (final requirement in [
      'unexpired profile',
      'signed host app',
      'BLE address (Android)',
      'CoreBluetooth UUID (iOS)',
      'four hardware/firmware values',
      'not expiry or feature acceptance',
      'not model attestation',
      'foreground operation',
    ]) {
      expect(safetyCopy, contains(requirement));
    }
    expect(host.calls, isEmpty);
  });

  testWidgets(
    'supplied empty profiles match vendor hashes and visible defaults',
    (tester) async {
      final hashes = jsonDecode(
        _read('vendor-sdk-provenance.json'),
      ) as Map<String, Object?>;
      for (final platform in ['android', 'ios']) {
        final record = jsonDecode(
          _read('doc/validation/$platform-empty.json'),
        ) as Map<String, Object?>;
        expect(record['platform'], platform);
        expect(record['profiles'], isEmpty);
        final artifact = platform == 'android'
            ? hashes.keys.singleWhere((k) => k.endsWith('.aar'))
            : hashes.keys.singleWhere((k) => k.endsWith('/QCSDK'));
        expect(record['sdkSha256'], hashes[artifact]);
      }
      await tester.pumpWidget(const MaterialApp(home: CompatibilityPage()));
      expect(find.text('No physically validated models'), findsOneWidget);
      expect(find.text('None'), findsNWidgets(2));
      expect(
        find.textContaining('zero approved OTA/DFU or live preview profiles'),
        findsOneWidget,
      );
    },
  );

  for (final ios in [false, true]) {
    testWidgets(
      '${ios ? 'iOS' : 'Android'} browsing preserves a pending command',
      (tester) async {
        host.ios = ios;
        await host.connectedApp(tester);
        final pending = Completer<NativeCommandReply>();
        host.host('execute', (_) => pending.future);
        await tester.ensureVisible(find.text('Versions'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Versions'));
        await tester.pump();
        final calls = List.of(host.calls);
        await tester.tap(find.byTooltip('Smart glasses compatibility'));
        await tester.pumpAndSettle();
        expect(find.byType(CompatibilityPage), findsOneWidget);
        expect(host.calls, calls);
        pending.complete(host.reply(NativeCommand.deviceInfo));
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('Connection: connected'), findsOneWidget);
        expect(
          find.textContaining('Bluetooth hardware test-hw'),
          findsOneWidget,
        );
        expect(host.calls, calls);
        expect(host.count('execute'), 1);
      },
    );
  }

  for (final phase in ['interrupted', 'preview_external_exit_required']) {
    testWidgets('browsing preserves an existing $phase recovery lock', (
      tester,
    ) async {
      host.journal = status(phase, recovery: true);
      await tester.pumpWidget(const CyanBridgeExampleApp());
      await tester.pumpAndSettle();
      final calls = List.of(host.calls), journal = host.journal;
      await tester.tap(find.byTooltip('Smart glasses compatibility'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('OTA/DFU and live preview safety'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.textContaining('Maintenance lock: $phase'), findsOneWidget);
      for (final label in ['Scan', 'Take photo']) {
        expect(
          tester
              .widget<OutlinedButton>(
                find.widgetWithText(OutlinedButton, label),
              )
              .onPressed,
          isNull,
        );
      }
      expect(host.calls, calls);
      expect(host.journal, same(journal));
      expect(host.profiles, isEmpty);
    });
  }
}
