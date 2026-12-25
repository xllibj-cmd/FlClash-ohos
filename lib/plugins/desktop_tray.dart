import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter/services.dart';

/// Menu codes the status bar reports back, mirroring `DesktopTray.ets`.
abstract final class DesktopTrayAction {
  static const show = 'show';
  static const toggle = 'toggle';

  static const modePrefix = 'mode_';
}

/// A tray in the app process: hiding the window leaves the proxy reachable.
abstract interface class DesktopTrayPort implements TrayPort {
  Future<void> listen();

  Future<void> show();

  void setHandler({
    required void Function(String action) onAction,
    required Future<bool> Function() onShouldClose,
  });

  void clearHandler();
}

class OhosDesktopTray implements DesktopTrayPort {
  final MethodChannel methodChannel;
  void Function(String action)? _onAction;
  Future<bool> Function()? _onShouldClose;
  bool _isShutDown = false;

  OhosDesktopTray({MethodChannel? channel})
    : methodChannel =
          channel ?? const MethodChannel('$packageName/desktop_tray') {
    methodChannel.setMethodCallHandler(_handleCall);
  }

  Future<Object?> _handleCall(MethodCall call) async {
    switch (call.method) {
      case 'action':
        final args = call.arguments;
        if (args is Map && args['action'] is String) {
          _onAction?.call(args['action'] as String);
        }
        return true;
      case 'shouldClose':
        final decide = _onShouldClose;
        return decide == null ? false : await decide();
      default:
        throw MissingPluginException();
    }
  }

  @override
  bool get listsGroups => false;

  @override
  Future<void> listen() async {
    await methodChannel.invokeMethod<bool>('listen');
  }

  @override
  Future<void> show() async {
    await methodChannel.invokeMethod<bool>('show');
  }

  @override
  void setHandler({
    required void Function(String action) onAction,
    required Future<bool> Function() onShouldClose,
  }) {
    _onAction = onAction;
    _onShouldClose = onShouldClose;
  }

  @override
  void clearHandler() {
    _onAction = null;
    _onShouldClose = null;
  }

  @override
  Future<void> shutdown() async {
    _isShutDown = true;
    await methodChannel.invokeMethod<bool>('shutdown');
  }

  @override
  Future<void> update({
    required TrayState trayState,
    required Traffic traffic,
    required ProviderReader read,
  }) async {
    if (_isShutDown) {
      return;
    }
    await methodChannel.invokeMethod<bool>('updateState', {
      'isStart': trayState.isStart && !trayState.suspended,
      'mode': trayState.mode.name,
    });
  }
}

final ohosDesktopTray = system.isOhosDesktop ? OhosDesktopTray() : null;
