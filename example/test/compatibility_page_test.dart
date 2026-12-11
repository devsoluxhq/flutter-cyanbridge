// SPDX-License-Identifier: Apache-2.0
import 'dart:async';
import 'dart:io';

import 'package:flutter_cyanbridge/src/generated/cyan_bridge.g.dart';
import 'package:flutter_cyanbridge_example/compatibility_page.dart';
import 'package:flutter_cyanbridge_example/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/native_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NativeHost host;
  setUp(() => host = NativeHost()..install());
  tearDown(() => host.uninstall());

  for (final target in ['Android', 'iOS', 'iOS Simulator']) {
    testWidgets(
      '$target can browse offline without permissions or device I/O',
      (tester) async {
        host.ios = target != 'Android';
        host.supported = target != 'iOS Simulator';
        host.host(
          'getAvailability',
          (_) async => host.availability..missingPermissions = ['bluetooth'],
        );
        await tester.pumpWidget(const CyanBridgeExampleApp());
        await tester.pumpAndSettle();
        final calls = List.of(host.calls);
        expect(
          tester
              .widget<OutlinedButton>(
                find.widgetWithText(OutlinedButton, 'Scan'),
              )
              .onPressed,
          isNull,
        );
        await tester.tap(find.byTooltip('Smart glasses compatibility'));
        await tester.pumpAndSettle();
        expect(find.byType(CompatibilityPage), findsOneWidget);
        await tester.ensureVisible(find.text('Evidence sources and limits'));
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('Connection: disconnected'), findsOneWidget);
        expect(host.calls, calls);
        expect(host.commands, isEmpty);
        expect(host.profiles, isEmpty);
        expect(host.journal, isNull);
      },
    );
  }

  testWidgets('reference opens while startup is pending', (tester) async {
    final pending = Completer<NativeAvailability>();
    host.host('getAvailability', (_) => pending.future);
    await tester.pumpWidget(const CyanBridgeExampleApp());
    await tester.pump();
    await tester.tap(find.byTooltip('Smart glasses compatibility'));
    await tester.pumpAndSettle();
    expect(find.byType(CompatibilityPage), findsOneWidget);
    expect(host.calls.map((c) => c.method), ['getAvailability']);
    pending.complete(host.availability);
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Connection: disconnected'), findsOneWidget);
    expect(host.calls.map((c) => c.method), [
      'getAvailability',
      'getRecoveryStatus',
    ]);
  });

  testWidgets('native recovery events remain authoritative while browsing', (
    tester,
  ) async {
    await tester.pumpWidget(const CyanBridgeExampleApp());
    await tester.pumpAndSettle();
    final calls = List.of(host.calls);
    await tester.tap(find.byTooltip('Smart glasses compatibility'));
    await tester.pumpAndSettle();
    host.journal = status('interrupted', recovery: true);
    host.emit(
      NativeEvent(kind: NativeEventKind.maintenance, maintenance: host.journal),
    );
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Maintenance lock: interrupted'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Scan'))
          .onPressed,
      isNull,
    );
    expect(host.calls, calls);
    expect(host.journal!.requiresRecovery, isTrue);
  });

  testWidgets('model status and sources match the audited documentation', (
    tester,
  ) async {
    final docs = File('../doc/smart-glasses-compatibility.md')
        .readAsStringSync();
    final candidates = RegExp(
      r'^\| ([^|]+) \| Untested candidate \|',
      multiLine: true,
    ).allMatches(docs).map((m) => m[1]!).toList();
    final unsupported = RegExp(
      r'^\| ([^|]+) \| Unsupported \| Unsupported \|',
      multiLine: true,
    ).allMatches(docs).map((m) => m[1]!).toList();
    expect(candidates, hasLength(3));
    expect(unsupported, hasLength(6));
    await tester.pumpWidget(const MaterialApp(home: CompatibilityPage()));
    for (final name in [...candidates, ...unsupported]) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    expect(find.text('Untested candidate'), findsNWidgets(candidates.length));
    expect(
      find.text('Untested candidate; QCSDK compatibility unknown'),
      findsNWidgets(candidates.length),
    );
    expect(find.text('None'), findsNWidgets(2));
    expect(find.text('Unknown'), findsNWidgets(2));
    expect(find.text('Unsupported'), findsNWidgets(unsupported.length * 2));
    expect(docs, contains('**None.** Physical-device acceptance'));
    expect(
      find.textContaining('zero approved OTA/DFU or live preview profiles'),
      findsOneWidget,
    );
    final sourceSection = docs
        .split('## HeyCyan candidates')[1]
        .split('## Unsupported devices')[0];
    final sources = RegExp(r'\]\((https://[^)]+)\)').allMatches(sourceSection);
    expect(sources, hasLength(3));
    for (final source in sources) {
      expect(find.text(source[1]!), findsOneWidget);
    }
    expect(find.byType(OutlinedButton), findsNothing);
    expect(host.calls, isEmpty);
  });

  for (final size in [const Size(320, 568), const Size(1024, 768)]) {
    testWidgets('reference wraps at $size with large text and dark theme', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final semantics = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: const CompatibilityPage(),
          ),
        );
        expect(
          tester
              .getSemantics(find.text('Physically validated models'))
              .flagsCollection
              .isHeader,
          isTrue,
        );
        for (final text in [
          'HeyCyan W610',
          'MemoMind / XGIMI',
          'OTA/DFU and live preview safety',
          'https://www.kmart.com.au/product/camera-glasses-43700141/',
        ]) {
          await tester.ensureVisible(find.text(text));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: text);
        }
        expect(host.calls, isEmpty);
      } finally {
        semantics.dispose();
      }
    });
  }
}
