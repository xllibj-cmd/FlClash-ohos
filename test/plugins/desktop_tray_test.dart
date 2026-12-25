import 'dart:async';

import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/plugins/desktop_tray.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

TrayState _trayState({required bool isStart, bool suspended = false}) {
  return TrayState(
    mode: Mode.global,
    port: 7890,
    autoLaunch: false,
    systemProxy: false,
    tunEnable: false,
    tunActive: false,
    isStart: isStart,
    suspended: suspended,
    groups: const [],
    selectedNames: const {},
    showTrayTitle: true,
    developerBuild: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('$packageName/desktop_tray');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  late ProviderContainer container;

  setUp(() {
    calls.clear();
    container = ProviderContainer();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    container.dispose();
  });

  Future<Object?> send(String method, Object? arguments) async {
    final reply = Completer<Object?>();
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(method, arguments)),
      (data) async {
        try {
          reply.complete(await channel.codec.decodeEnvelope(data ?? ByteData(0)));
        } catch (e) {
          reply.completeError(e);
        }
      },
    );
    return reply.future;
  }

  Future<void> update(OhosDesktopTray tray, TrayState state) {
    return tray.update(
      trayState: state,
      traffic: const Traffic(),
      read: container.read,
    );
  }

  test('reports the running proxy and its mode to the status bar', () async {
    final tray = OhosDesktopTray(channel: channel);

    await update(tray, _trayState(isStart: true));
    await update(tray, _trayState(isStart: true, suspended: true));

    expect(calls.map((call) => call.arguments), [
      {'isStart': true, 'mode': 'global'},
      {'isStart': false, 'mode': 'global'},
    ]);
  });

  test('stops reporting once shut down', () async {
    final tray = OhosDesktopTray(channel: channel);

    await tray.shutdown();
    await update(tray, _trayState(isStart: true));

    expect(calls.map((call) => call.method), ['shutdown']);
  });

  test('listens and shows through the channel', () async {
    final tray = OhosDesktopTray(channel: channel);

    await tray.listen();
    await tray.show();

    expect(calls.map((call) => call.method), ['listen', 'show']);
  });

  test('hands menu clicks to its handler, which also answers the close', () async {
    final tray = OhosDesktopTray(channel: channel);
    final actions = <String>[];
    tray.setHandler(onAction: actions.add, onShouldClose: () async => true);

    await send('action', {'action': 'mode_direct'});
    expect(await send('shouldClose', null), true);

    tray.clearHandler();

    await send('action', {'action': 'show'});
    expect(await send('shouldClose', null), false);
    expect(actions, ['mode_direct']);
  });
}
