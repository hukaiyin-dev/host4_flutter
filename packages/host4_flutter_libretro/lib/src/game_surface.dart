import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class Host4GameSurface extends StatefulWidget {
  const Host4GameSurface({super.key, required this.onCreated});

  final Future<({int textureId, double aspectRatio})?> Function(int? viewId)
  onCreated;

  @override
  State<Host4GameSurface> createState() => _Host4GameSurfaceState();
}

class _Host4GameSurfaceState extends State<Host4GameSurface> {
  static const _viewType = 'host4_flutter_libretro/game_surface';
  ({int textureId, double aspectRatio})? _texture;

  bool get _usesPlatformView =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    if (!_usesPlatformView) unawaited(_createTexture());
  }

  Future<void> _createTexture() async {
    final texture = await widget.onCreated(null);
    if (mounted && texture != null) setState(() => _texture = texture);
  }

  @override
  Widget build(BuildContext context) {
    if (!_usesPlatformView) {
      final texture = _texture;
      if (texture == null) return const ColoredBox(color: Color(0xff000000));
      return Center(
        child: AspectRatio(
          aspectRatio: texture.aspectRatio,
          child: Texture(
            textureId: texture.textureId,
            filterQuality: FilterQuality.none,
          ),
        ),
      );
    }
    final direction = Directionality.of(context);
    return PlatformViewLink(
      viewType: _viewType,
      surfaceFactory: (_, controller) => AndroidViewSurface(
        controller: controller as AndroidViewController,
        hitTestBehavior: PlatformViewHitTestBehavior.transparent,
        gestureRecognizers: const {},
      ),
      onCreatePlatformView: (params) {
        final controller = PlatformViewsService.initExpensiveAndroidView(
          id: params.id,
          viewType: params.viewType,
          layoutDirection: direction,
          onFocus: () => params.onFocusChanged(true),
        )..addOnPlatformViewCreatedListener(params.onPlatformViewCreated);
        controller.addOnPlatformViewCreatedListener((id) {
          if (mounted) widget.onCreated(id);
        });
        return controller;
      },
    );
  }
}
