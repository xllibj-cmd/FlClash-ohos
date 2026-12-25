import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/manager/ohos_tray_manager.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/plugins/desktop_tray.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

class _FakeDesktopTray implements DesktopTrayPort {
  void Function(String action)? onAction;
  Future<bool> Function()? onShouldClose;
  final updates = <Map<String, Object?>>[];
  int listenCount = 0;
  int showCount = 0;

  @override
  void setHandler({
    required void Function(String action) onAction,
    required Future<bool> Function() onShouldClose,
  }) {
    this.onAction = onAction;
    this.onShouldClose = onShouldClose;
  }

  @override
  void clearHandler() {
    onAction = null;
    onShouldClose = null;
  }

  @override
  Future<void> listen() async {
    listenCount++;
  }

  @override
  Future<void> show() async {
    showCount++;
  }

  @override
  bool get listsGroups => false;

  @override
  Future<void> shutdown() async {}

  @override
  Future<void> update({
    required TrayState trayState,
    required Traffic traffic,
    required ProviderReader read,
  }) async {
    updates.add({
      'isStart': trayState.isStart && !trayState.suspended,
      'mode': trayState.mode,
    });
  }
}

class _RecordingCommonAction extends CommonAction {
  int toggles = 0;

  @override
  void toggleRunning() {
    toggles++;
  }
}

class _RecordingSetupAction extends SetupAction {
  final modes = <Mode>[];

  @override
  void changeMode(Mode mode) {
    modes.add(mode);
  }
}

class _RecordingSystemAction extends SystemAction {
  final exits = <bool>[];
  int hides = 0;

  @override
  Future<void> handleExit([bool needSave = true]) async {
    exits.add(needSave);
  }

  @override
  Future<void> persistBeforeHide() async {
    hides++;
  }
}

TrayState _trayState() {
  return TrayState(
    mode: Mode.rule,
    port: 7890,
    autoLaunch: false,
    systemProxy: false,
    tunEnable: false,
    tunActive: false,
    isStart: false,
    groups: const [],
    selectedNames: const {},
    showTrayTitle: true,
    developerBuild: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  late _FakeDesktopTray tray;
  late _RecordingCommonAction commonAction;
  late _RecordingSetupAction setupAction;
  late _RecordingSystemAction systemAction;

  setUp(() {
    tray = _FakeDesktopTray();
    container = ProviderContainer(
      overrides: [
        trayStateProvider.overrideWithValue(_trayState()),
        trafficsProvider.overrideWithBuild(
          (_, _) => FixedList<Traffic>(trafficSampleLength),
        ),
        commonActionProvider.overrideWith(_RecordingCommonAction.new),
        setupActionProvider.overrideWith(_RecordingSetupAction.new),
        systemActionProvider.overrideWith(_RecordingSystemAction.new),
      ],
    );
    globalState.container = container;
    trayPort = tray;
    commonAction = container.read(commonActionProvider.notifier)
        as _RecordingCommonAction;
    setupAction = container.read(setupActionProvider.notifier)
        as _RecordingSetupAction;
    systemAction =
        container.read(systemActionProvider.notifier) as _RecordingSystemAction;
  });

  tearDown(() {
    trayPort = null;
    container.dispose();
  });

  Future<void> pumpManager(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: HostApp(
          home: OhosTrayManager(tray: tray, child: const SizedBox()),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('listens to the tray and reports the proxy state', (
    tester,
  ) async {
    await pumpManager(tester);

    expect(tray.listenCount, 1);
    expect(tray.updates, [
      {'isStart': false, 'mode': Mode.rule},
    ]);
  });

  testWidgets('routes each menu click to the action it names', (tester) async {
    await pumpManager(tester);

    tray.onAction!(DesktopTrayAction.show);
    tray.onAction!(DesktopTrayAction.toggle);
    tray.onAction!('mode_direct');
    tray.onAction!('mode_unknown');
    await tester.pump();

    expect(tray.showCount, 1);
    expect(commonAction.toggles, 1);
    expect(setupAction.modes, [Mode.direct]);
    expect(systemAction.exits, isEmpty);
  });

  testWidgets('closing hides the window, or leaves first when set to', (
    tester,
  ) async {
    await pumpManager(tester);

    expect(await tray.onShouldClose!(), true);
    expect(systemAction.hides, 1);

    container
        .read(appSettingProvider.notifier)
        .update((state) => state.copyWith(minimizeOnExit: false));

    expect(await tray.onShouldClose!(), false);
    expect(systemAction.exits, [true]);
    expect(systemAction.hides, 1);
  });

  testWidgets('stops deciding once disposed', (tester) async {
    await pumpManager(tester);

    await tester.pumpWidget(const SizedBox());

    expect(tray.onAction, isNull);
    expect(tray.onShouldClose, isNull);
  });
}
