// SPDX-License-Identifier: Apache-2.0
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_cyanbridge/src/generated/cyan_bridge.g.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_cyanbridge_example/main.dart';
import 'package:material_ui/material_ui.dart';

import 'support/native_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NativeHost host;
  setUp(() {
    host = NativeHost()..install();
  });
  tearDown(() => host.uninstall());

  testWidgets(
    'every implemented device command is reachable and settings read back',
    (tester) async {
      await host.connectedApp(tester);
      for (final label in [
        'Battery',
        'Versions',
        'Sync time',
        'Take photo',
        'Take AI photo',
        'Start video',
        'Stop video',
        'Start audio',
        'Stop audio',
        'Media counts',
        'Diagnostic MAC',
        'Find device',
        'Start recognition',
        'Stop recognition',
        'Start speaking',
        'Stop speaking',
        'Start translation',
        'Stop translation',
        'Read volume',
        'Apply volume and read back',
        'Read video settings',
        'Apply video settings and read back',
        'Read audio settings',
        'Apply audio settings and read back',
        'Read voice wakeup',
        'Read wearing detection',
        'Read device bluetooth',
      ]) {
        await tapText(tester, label);
      }
      for (final label in ['Voice wakeup', 'Wearing detection']) {
        await tapFinder(tester, find.widgetWithText(SwitchListTile, label));
      }
      await tapFinder(
        tester,
        find.widgetWithText(SwitchListTile, 'Device Bluetooth'),
      );
      expect(
        host.commands.where(
          (c) => c.command == NativeCommand.setDeviceBluetoothEnabled,
        ),
        isEmpty,
      );
      await tapText(tester, 'Disable device Bluetooth');
      await tapText(tester, 'Send voice heartbeat');
      for (final mode in [
        'start (1)',
        'hold (2)',
        'stop (3)',
        'thinkingStart (4)',
        'thinkingHold (5)',
        'thinkingStop (6)',
        'noNetwork (241)',
      ]) {
        await tapFinder(
          tester,
          find.byWidgetPredicate((w) => w is DropdownButtonFormField).last,
        );
        await tester.tap(find.text(mode).last);
        await tester.pumpAndSettle();
        await tapText(tester, 'Send AI speaking-state hint');
      }
      // The fixture deliberately returns invalid image bytes: the app must expose decode failure.
      await tapText(tester, 'Read thumbnail');
      expect(
        find.textContaining('Image bytes could not be decoded'),
        findsOneWidget,
      );
      expect(
        host.commands.map((c) => c.command).toSet(),
        NativeCommand.values.toSet(),
      );
      for (final c in [
        NativeCommand.getVolume,
        NativeCommand.getVideoSettings,
        NativeCommand.getAudioSettings,
        NativeCommand.getVoiceWakeup,
        NativeCommand.getWearingDetection,
        NativeCommand.getDeviceBluetoothEnabled,
      ]) {
        expect(
          host.commands.where((r) => r.command == c).length,
          2,
          reason: 'Read before write and fresh readback: $c',
        );
      }
      expect(
        host.commands
            .where((c) => c.command == NativeCommand.setAiSpeakMode)
            .map((c) => c.aiSpeakMode),
        [1, 2, 3, 4, 5, 6, 241],
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Android disables iOS commands and preserves unreported audio angle',
    (tester) async {
      host.ios = false;
      await host.connectedApp(tester);
      for (final label in [
        'Read device bluetooth',
        'Send voice heartbeat',
        'Send AI speaking-state hint',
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
      await tapText(tester, 'Read audio settings');
      final angle = find.widgetWithText(
        TextFormField,
        'Audio angle (vendor byte, 0–255)',
      );
      expect(tester.widget<TextFormField>(angle).enabled, isFalse);
      final duration = find.widgetWithText(
        TextFormField,
        'Audio duration (seconds, 1–65535)',
      );
      await tester.enterText(duration, '0');
      await tapText(tester, 'Apply audio settings and read back');
      expect(
        host.commands.where((c) => c.command == NativeCommand.setAudioSettings),
        isEmpty,
      );
      await tester.enterText(duration, '61');
      await tapText(tester, 'Apply audio settings and read back');
      final request = host.commands.singleWhere(
        (c) => c.command == NativeCommand.setAudioSettings,
      );
      expect(request.recording!.angle, isNull);
      expect(request.recording!.durationSeconds, 61);
      // Returned duration is authoritative; the fixture readback remains 120.
      expect(tester.widget<TextFormField>(duration).controller!.text, '120');
    },
  );

  testWidgets(
    'disconnect discards drafts and a stale response cannot fill the next unit',
    (tester) async {
      await host.connectedApp(tester);
      await tapText(tester, 'Read volume');
      expect(find.byType(Slider), findsNWidgets(3));
      final battery = Completer<NativeCommandReply>();
      host.host('execute', (_) => battery.future);
      await tester.ensureVisible(find.text('Battery'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Battery'));
      await tester.pump();
      host.connection(NativeConnectionState.disconnected);
      await tester.pump();
      battery.complete(
        NativeCommandReply(
          battery: NativeBattery(percent: 99, charging: false),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Slider), findsNothing);
      expect(find.textContaining('Battery: 99%'), findsNothing);
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Apply volume and read back'),
            )
            .onPressed,
        isNull,
      );
    },
  );

  testWidgets(
    'media manifest supports retry, progress, individual downloads and explicit close',
    (tester) async {
      host.host(
        'beginMediaTransfer',
        (_) async => NativeTransfer(
          id: 'test-transfer',
          files: ['photo.jpg', 'audio.opus'],
        ),
      );
      var attempts = 0;
      host.host('downloadMedia', (args) async {
        attempts++;
        if (attempts == 1) throw PlatformException(code: 'network_lost');
        host.emit(
          NativeEvent(
            kind: NativeEventKind.transferProgress,
            transferId: 'test-transfer',
            fileName: args[1]! as String,
            bytes: 4,
            totalBytes: 4,
          ),
        );
        return NativeMediaFile(
          name: args[1]! as String,
          path: '/test-private/${args[1]}',
          bytes: 4,
        );
      });
      host.host('endMediaTransfer', (_) async => null);
      await host.connectedApp(tester);
      await tapText(tester, 'Open media session');
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Take photo'),
            )
            .onPressed,
        isNull,
      );
      await tapText(tester, 'photo.jpg');
      expect(find.textContaining('network_lost'), findsOneWidget);
      expect(host.count('endMediaTransfer'), 0);
      await tapText(tester, 'photo.jpg');
      expect(find.textContaining('/test-private/photo.jpg'), findsOneWidget);
      expect(find.text('photo.jpg: 4 bytes'), findsOneWidget);
      await tapText(tester, 'audio.opus');
      await tapText(tester, 'Close / cancel media session');
      expect(host.count('endMediaTransfer'), 1);
      expect(find.textContaining('Active media session:'), findsNothing);
      expect(find.textContaining('/test-private/audio.opus'), findsOneWidget);
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Take photo'),
            )
            .onPressed,
        isNotNull,
      );
    },
  );

  testWidgets('cancelling a pending media request does not add stale success', (
    tester,
  ) async {
    host.host(
      'beginMediaTransfer',
      (_) async => NativeTransfer(id: 'test-transfer', files: ['photo.jpg']),
    );
    final download = Completer<NativeMediaFile>();
    host.host('downloadMedia', (_) => download.future);
    host.host('endMediaTransfer', (_) async => null);
    await host.connectedApp(tester);
    await tapText(tester, 'Open media session');
    await tester.ensureVisible(find.text('photo.jpg'));
    await tester.tap(find.text('photo.jpg'));
    await tester.pump();
    await tester.ensureVisible(find.text('Close / cancel media session'));
    await tester.tap(find.text('Close / cancel media session'));
    await tester.pump();
    download.complete(
      NativeMediaFile(
        name: 'photo.jpg',
        path: '/test-private/stale.jpg',
        bytes: 5,
      ),
    );
    await tester.pumpAndSettle();
    expect(host.count('endMediaTransfer'), 1);
    expect(find.textContaining('/test-private/stale.jpg'), findsNothing);
  });

  testWidgets(
    'recovery journal blocks ordinary commands and reconnects only its recorded unit',
    (tester) async {
      host.journal = status('interrupted', recovery: true);
      await tester.pumpWidget(const CyanBridgeExampleApp());
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Scan'))
            .onPressed,
        isNull,
      );
      await tapText(tester, 'Reconnect recovery unit');
      expect(
        host.calls.singleWhere((c) => c.method == 'connect').args.first,
        'test-unit',
      );
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Take photo'),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Disconnect'),
            )
            .onPressed,
        isNull,
      );
      expect(host.count('confirmFirmwareRecovery'), 0);
    },
  );

  testWidgets(
    'unknown recovery state stays blocked and SDK lifecycle is explicit',
    (tester) async {
      host.host(
        'getRecoveryStatus',
        (_) async => throw PlatformException(code: 'journal_unreadable'),
      );
      await tester.pumpWidget(const CyanBridgeExampleApp());
      await tester.pumpAndSettle();
      expect(find.text('Running on iOS 27.0'), findsOneWidget);
      expect(
        tester
            .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Scan'))
            .onPressed,
        isNull,
      );
      host.host('getRecoveryStatus', (_) async => null);
      await tapText(tester, 'Retry setup');
      await tapText(tester, 'Initialize SDK');
      expect(host.count('initialize'), 1);
      await tapText(tester, 'Dispose SDK');
      expect(host.count('dispose'), 1);
      await tapText(tester, 'Initialize SDK');
      expect(host.count('initialize'), 2);
      expect(host.count('connect'), 0);
      expect(host.count('startScan'), 0);
    },
  );
  testWidgets(
    'uncertain settings writes require a fresh read before another write',
    (tester) async {
      host.host('execute', (args) async {
        final request = args.single! as NativeCommandRequest;
        host.commands.add(request);
        if ([
          NativeCommand.setVolume,
          NativeCommand.setVideoSettings,
        ].contains(request.command)) {
          throw PlatformException(code: 'ack_timeout');
        }
        return host.reply(request.command);
      });
      await host.connectedApp(tester);
      await tapText(tester, 'Read volume');
      await tapText(tester, 'Apply volume and read back');
      expect(find.textContaining('ack_timeout'), findsOneWidget);
      expect(find.byType(Slider), findsNothing);
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Apply volume and read back'),
            )
            .onPressed,
        isNull,
      );
      await tapText(tester, 'Read video settings');
      await tapText(tester, 'Apply video settings and read back');
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(
                OutlinedButton,
                'Apply video settings and read back',
              ),
            )
            .onPressed,
        isNull,
      );
      expect(
        host.commands
            .where((c) => c.command == NativeCommand.setVideoSettings)
            .length,
        1,
      );
    },
  );
  testWidgets(
    'connected workbench exports actual unit context without image bytes or automatic pass',
    (tester) async {
      String? copied;
      host.messenger.setMockMethodCallHandler(SystemChannels.platform, (
        call,
      ) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => host.messenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await host.connectedApp(tester);
      await tapText(tester, 'Versions');
      await tapText(tester, 'Battery');
      host.emit(
        NativeEvent(
          kind: NativeEventKind.photoReady,
          image: Uint8List.fromList([1, 2, 3]),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Physical validation guide'));
      await tester.pumpAndSettle();
      await tapText(tester, 'Capture current unit');
      await tapText(tester, 'Copy validation report');
      final report = jsonDecode(copied!) as Map<String, dynamic>;
      expect(report['context']['deviceId'], 'test-unit');
      expect(report['context']['versions'], {
        'hardware': 'test-hw',
        'firmware': 'test-ble',
        'wifiHardware': 'test-wifi-hw',
        'wifiFirmware': 'test-wifi',
      });
      expect(report['currentContext']['battery']['percent'], 80);
      expect(report['grantsHardwareApproval'], false);
      expect(
        (report['cases'] as List).every((c) => c['outcome'] == 'not run'),
        true,
      );
      expect(
        (report['recentObservations'] as List).any(
          (e) => e['message'] == 'Battery returned without error.',
        ),
        true,
      );
      expect(copied, isNot(contains('"image"')));
      expect(copied, isNot(contains('[1, 2, 3]')));
      expect(host.count('prepareFirmwareUpdate'), 0);
    },
  );
}
