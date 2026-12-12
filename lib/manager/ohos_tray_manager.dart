import 'dart:async';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/plugins/desktop_tray.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class OhosTrayManager extends ConsumerStatefulWidget {
  final DesktopTrayPort? tray;
  final Widget child;

  const OhosTrayManager({super.key, this.tray, required this.child});

  @override
  ConsumerState<OhosTrayManager> createState() => _OhosTrayManagerState();
}

class _OhosTrayManagerState extends ConsumerState<OhosTrayManager> {
  DesktopTrayPort? get _tray => widget.tray ?? ohosDesktopTray;

  @override
  void initState() {
    super.initState();
    final tray = _tray;
    if (tray == null) {
      return;
    }
    tray.setHandler(onAction: _handleAction, onShouldClose: _shouldClose);
    unawaited(tray.listen());
    unawaited(_updateTray());
    ref.listenManual(trayStateProvider, (prev, next) {
      if (prev != next) {
        unawaited(_updateTray());
      }
    });
  }

  Future<void> _updateTray() {
    return ref.read(systemActionProvider.notifier).updateTray();
  }

  /// The title bar's close button: hiding the window keeps the proxy up, and
  /// leaving finishes before the window goes.
  Future<bool> _shouldClose() async {
    final systemAction = ref.read(systemActionProvider.notifier);
    if (!ref.read(appSettingProvider).minimizeOnExit) {
      await systemAction.handleExit();
      return false;
    }
    await systemAction.persistBeforeHide();
    return true;
  }

  void _handleAction(String action) {
    if (action == DesktopTrayAction.show) {
      final tray = _tray;
      if (tray != null) {
        unawaited(tray.show());
      }
    } else if (action == DesktopTrayAction.toggle) {
      ref.read(commonActionProvider.notifier).toggleRunning();
    } else if (action == DesktopTrayAction.exit) {
      unawaited(ref.read(systemActionProvider.notifier).handleExit());
    } else if (action.startsWith(DesktopTrayAction.modePrefix)) {
      final name = action.substring(DesktopTrayAction.modePrefix.length);
      for (final mode in Mode.values) {
        if (mode.name == name) {
          ref.read(setupActionProvider.notifier).changeMode(mode);
        }
      }
    }
  }

  @override
  void dispose() {
    _tray?.clearHandler();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}