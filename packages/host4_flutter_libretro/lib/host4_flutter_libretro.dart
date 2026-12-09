import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'src/game_surface.dart';

export 'src/game_surface.dart';

class Host4LibretroController {
  Host4LibretroController() : this._(null);

  Host4LibretroController._(int? viewId, {ValueChanged<Object>? onError})
    : _viewScoped = viewId != null,
      _channel = MethodChannel(
        viewId == null
            ? 'host4_flutter_libretro'
            : 'host4_flutter_libretro/game_surface/$viewId',
      ) {
    if (_viewScoped && onError != null) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'runtimeError' && !_disposed) {
          onError(StateError(call.arguments.toString()));
        }
      });
    }
  }

  // Texture launches replace the game on a single native method channel.
  static Host4LibretroController? _textureOwner;
  bool get _ownsSession => _viewScoped || identical(_textureOwner, this);

  final bool _viewScoped;
  final MethodChannel _channel;
  Completer<void>? _firstFrameDeadline;
  bool _disposed = false;
  bool _analogFromDpad = false;
  final List<Set<String>> _heldDirections = List<Set<String>>.generate(
    4,
    (_) => <String>{},
  );

  Future<({int textureId, double aspectRatio})> launch({
    required String core,
    required String romPath,
    required String systemPath,
    required String savePath,
    bool useRetroArchRuntime = false,
    String? sramBase64,
  }) async {
    final texture = await _start(
      core: core,
      romPath: romPath,
      systemPath: systemPath,
      savePath: savePath,
      sramBase64: sramBase64,
    );
    return texture ?? (throw StateError('Missing libretro texture'));
  }

  Future<({int textureId, double aspectRatio})?> _start({
    required String core,
    required String romPath,
    required String systemPath,
    required String savePath,
    bool useRetroArchRuntime = false,
    String? sramBase64,
  }) async {
    _analogFromDpad = const {
      'mupen64plus_next_libretro_ios',
      'ppsspp_libretro',
      'azahar_libretro',
    }.contains(core);
    if (!_viewScoped) {
      if (_disposed) throw StateError('The libretro controller was disposed');
      _textureOwner = this;
    }
    final launch = _channel.invokeMethod<Object?>('launch', {
      'core': core,
      'romPath': romPath,
      'systemPath': systemPath,
      'savePath': savePath,
      'useRetroArchRuntime': useRetroArchRuntime,
      'sram': sramBase64,
    });
    if (_viewScoped) {
      final ready = await _waitForFirstFrame(launch);
      if (ready != true) {
        throw StateError('RetroArch did not present a game frame');
      }
      return null;
    }
    final response = await launch;
    if (response is! Map || response['textureId'] is! int) {
      throw StateError('Missing libretro texture');
    }
    final textureId = response['textureId'] as int;
    final aspectRatio = (response['aspectRatio'] as num?)?.toDouble() ?? 4 / 3;
    return (textureId: textureId, aspectRatio: aspectRatio);
  }

  Future<Object?> _waitForFirstFrame(Future<Object?> launch) async {
    final deadline = _firstFrameDeadline = Completer<void>();
    Timer? timer;
    void updateTimer(AppLifecycleState? state) {
      timer?.cancel();
      if (state == AppLifecycleState.resumed) {
        timer = Timer(const Duration(seconds: 30), () {
          deadline.completeError(
            TimeoutException('Timed out waiting for the first RetroArch frame'),
          );
        });
      }
    }

    final listener = AppLifecycleListener(onStateChange: updateTimer);
    updateTimer(WidgetsBinding.instance.lifecycleState);
    try {
      return await Future.any<Object?>([launch, deadline.future]);
    } finally {
      timer?.cancel();
      listener.dispose();
      _firstFrameDeadline = null;
    }
  }

  Future<void> _sendControl(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    if (_ownsSession) await _channel.invokeMethod<bool>(method, arguments);
  }

  Future<T> _invokeForSession<T extends Object>(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    void requireSession() {
      if (!_ownsSession || _disposed) {
        throw StateError('Cannot $method on an inactive libretro session');
      }
    }

    requireSession();
    final result = await _channel.invokeMethod<T>(method, arguments);
    // A replacement may take ownership while a native save is in flight.
    requireSession();
    if (result == null) throw StateError('Missing libretro $method result');
    return result;
  }

  Future<void> keyEvent(
    String button, {
    String action = 'down',
    int player = 1,
  }) async {
    if (_disposed) return;
    if (_analogFromDpad &&
        player >= 1 &&
        player <= 4 &&
        const {'up', 'down', 'left', 'right'}.contains(button)) {
      final directions = _heldDirections[player - 1];
      if (action == 'up') {
        directions.remove(button);
      } else {
        directions.add(button);
      }
      final x =
          (directions.contains('right') ? 32767 : 0) -
          (directions.contains('left') ? 32767 : 0);
      final y =
          (directions.contains('down') ? 32767 : 0) -
          (directions.contains('up') ? 32767 : 0);
      await _sendControl('axis', {
        'player': player,
        'stick': 0,
        'x': x,
        'y': y,
      });
    }
    await _sendControl('button', {
      'button': button,
      'down': action != 'up',
      'player': player,
    });
  }

  Future<void> pause() async => _sendControl('pause');

  Future<void> resume({double? rate}) async {
    await _sendControl('resume');
    if (rate != null) await setRate(rate);
  }

  Future<void> restart() async => _invokeForSession<bool>('restart');

  Future<void> exit() async {
    if (!_ownsSession) return;
    if (!_viewScoped) _textureOwner = null;
    await _channel.invokeMethod<bool>('stop');
  }

  Future<void> setRate(double rate) async =>
      _sendControl('setRate', {'rate': rate});

  Future<String> saveState() => _invokeForSession<String>('saveState');

  Future<void> loadState(String stateBase64) async =>
      _invokeForSession<bool>('loadState', {'state': stateBase64});

  Future<String> saveSram() => _invokeForSession<String>('saveSram');

  Future<void> recoverForeground({bool force = false}) async =>
      _sendControl('resume');

  Future<void> logDiagnostics() async {}

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_viewScoped) {
      final deadline = _firstFrameDeadline;
      if (deadline != null && !deadline.isCompleted) deadline.complete();
      _channel.setMethodCallHandler(null);
      // The platform view also stops its session when Flutter disposes it.
      unawaited(_stopPlatformView());
    } else {
      unawaited(exit());
    }
  }

  Future<void> _stopPlatformView() async {
    try {
      await _channel.invokeMethod<bool>('stop');
    } on MissingPluginException {
      // The engine has already disposed this view and its channel.
    }
  }
}

class Host4LibretroView extends StatefulWidget {
  const Host4LibretroView({
    required this.core,
    required this.romPath,
    required this.systemPath,
    required this.savePath,
    required this.sramBase64,
    this.useRetroArchRuntime = false,
    required this.onControllerReady,
    required this.onLaunched,
    required this.onError,
    super.key,
  });

  final String core;
  final String romPath;
  final String systemPath;
  final String savePath;
  final String? sramBase64;
  final bool useRetroArchRuntime;
  final ValueChanged<Host4LibretroController> onControllerReady;
  final VoidCallback onLaunched;
  final ValueChanged<Object> onError;

  @override
  State<Host4LibretroView> createState() => _Host4LibretroViewState();
}

class _Host4LibretroViewState extends State<Host4LibretroView> {
  Host4LibretroController? _controller;

  Future<({int textureId, double aspectRatio})?> _launch(int? viewId) async {
    if (!mounted) return null;
    final controller = Host4LibretroController._(
      viewId,
      onError: (error) {
        if (mounted) widget.onError(error);
      },
    );
    _controller = controller;
    try {
      final texture = await controller._start(
        core: widget.core,
        romPath: widget.romPath,
        systemPath: widget.systemPath,
        savePath: widget.savePath,
        useRetroArchRuntime: widget.useRetroArchRuntime,
        sramBase64: widget.sramBase64,
      );
      if (!mounted || controller._disposed || !controller._ownsSession)
        return null;
      widget.onControllerReady(controller);
      widget.onLaunched();
      return texture;
    } catch (error) {
      if (!mounted || controller._disposed || !controller._ownsSession)
        return null;
      controller.dispose();
      widget.onError(error);
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => Host4GameSurface(onCreated: _launch);

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }
}
