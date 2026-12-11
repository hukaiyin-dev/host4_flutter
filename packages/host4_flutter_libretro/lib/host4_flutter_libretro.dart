import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class Host4LibretroController {
  Host4LibretroController();

  static const MethodChannel _channel = MethodChannel('host4_flutter_libretro');
  bool _disposed = false;
  Future<void>? _stopFuture;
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
    _analogFromDpad = const {
      'mupen64plus_next_libretro_ios',
      'ppsspp_libretro',
      'azahar_libretro',
    }.contains(core);
    final response = await _channel.invokeMapMethod<String, Object?>('launch', {
      'core': core,
      'romPath': romPath,
      'systemPath': systemPath,
      'savePath': savePath,
      'useRetroArchRuntime': useRetroArchRuntime,
      'sram': sramBase64,
    });
    final textureId =
        response?['textureId'] as int? ??
        (throw StateError('Missing libretro texture'));
    final aspectRatio = (response?['aspectRatio'] as num?)?.toDouble() ?? 4 / 3;
    return (textureId: textureId, aspectRatio: aspectRatio);
  }

  Future<T?> _invoke<T>(String method, [Map<String, Object?>? arguments]) =>
      _channel.invokeMethod<T>(method, arguments);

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
      await _invoke<bool>('axis', {
        'player': player,
        'stick': 0,
        'x': x,
        'y': y,
      });
    }
    await _invoke<bool>('button', {
      'button': button,
      'down': action != 'up',
      'player': player,
    });
  }

  Future<void> pause() async => _invoke<bool>('pause');
  Future<void> resume({double? rate}) async {
    if (rate != null) await setRate(rate);
    await _invoke<bool>('resume');
  }

  Future<void> restart() async => _invoke<bool>('restart');
  Future<void> exit() => _stopFuture ??= _invoke<bool>('stop');
  Future<void> setRate(double rate) async =>
      _invoke<bool>('setRate', {'rate': rate});
  Future<String> saveState() async => await _invoke<String>('saveState') ?? '';
  Future<void> loadState(String stateBase64) async =>
      _invoke<bool>('loadState', {'state': stateBase64});
  Future<String> saveSram() async => await _invoke<String>('saveSram') ?? '';
  Future<bool> isViewReady() async => await _invoke<bool>('viewReady') ?? false;
  Future<void> recoverForeground({bool force = false}) async =>
      _invoke<bool>('resume');
  Future<void> logDiagnostics() async {}
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(exit());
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

  State<Host4LibretroView> createState() => _Host4LibretroViewState();
}

class _Host4LibretroViewState extends State<Host4LibretroView> {
  Host4LibretroController? _controller;
  int? _textureId;
  double _aspectRatio = 4 / 3;

  void initState() {
    super.initState();
    if (!widget.useRetroArchRuntime) unawaited(_launch());
  }

  Future<void> _launch() async {
    final controller = Host4LibretroController();
    _controller = controller;
    try {
      if (widget.useRetroArchRuntime) {
        var ready = false;
        for (var attempt = 0; attempt < 120 && mounted; attempt++) {
          ready = await controller.isViewReady();
          if (ready) break;
          await Future<void>.delayed(const Duration(milliseconds: 16));
        }
        if (!ready) throw StateError('RetroArch view is not attached');
      }
      final launched = await controller.launch(
        core: widget.core,
        romPath: widget.romPath,
        systemPath: widget.systemPath,
        savePath: widget.savePath,
        useRetroArchRuntime: widget.useRetroArchRuntime,
        sramBase64: widget.sramBase64,
      );
      if (!mounted) {
        controller.dispose();
        return;
      }
      setState(() {
        _textureId = launched.textureId;
        _aspectRatio = launched.aspectRatio;
      });
      widget.onControllerReady(controller);
      widget.onLaunched();
    } catch (error) {
      if (mounted) widget.onError(error);
    }
  }

  Widget build(BuildContext context) => widget.useRetroArchRuntime
      ? UiKitView(
          viewType: 'host4_flutter_libretro/retroarch',
          onPlatformViewCreated: (_) async {
            await WidgetsBinding.instance.endOfFrame;
            if (mounted) unawaited(_launch());
          },
        )
      : _textureId == null
      ? const ColoredBox(color: Colors.black)
      : _textureId == -1
      ? const UiKitView(viewType: 'host4_flutter_libretro/retroarch')
      : Center(
          child: AspectRatio(
            aspectRatio: _aspectRatio,
            child: Texture(
              textureId: _textureId!,
              filterQuality: FilterQuality.none,
            ),
          ),
        );

  void dispose() {
    _controller?.dispose();
    super.dispose();
  }
}
