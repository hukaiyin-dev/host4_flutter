import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class Host4GameSurface extends StatefulWidget {
  const Host4GameSurface({
    super.key,
    required this.onCreated,
    this.acceptsTouch = false,
  });

  final Future<void> Function(int? viewId) onCreated;
  final bool acceptsTouch;

  @override
  State<Host4GameSurface> createState() => _Host4GameSurfaceState();
}

class _Host4GameSurfaceState extends State<Host4GameSurface> {
  static const _viewType = 'host4_flutter_libretro/game_surface';

  bool get _usesPlatformView =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    if (!_usesPlatformView) {
      return UiKitView(
        viewType: 'host4_flutter_libretro/retroarch',
        onPlatformViewCreated: (viewId) {
          if (mounted) unawaited(widget.onCreated(viewId));
        },
      );
    }
    final direction = Directionality.of(context);
    return PlatformViewLink(
      viewType: _viewType,
      surfaceFactory: (_, controller) => AndroidViewSurface(
        controller: controller as AndroidViewController,
        hitTestBehavior: widget.acceptsTouch
            ? PlatformViewHitTestBehavior.opaque
            : PlatformViewHitTestBehavior.transparent,
        gestureRecognizers: const {},
      ),
      onCreatePlatformView: (params) {
        final controller = PlatformViewsService.initSurfaceAndroidView(
          id: params.id,
          viewType: params.viewType,
          layoutDirection: direction,
          onFocus: () => params.onFocusChanged(true),
        )..addOnPlatformViewCreatedListener(params.onPlatformViewCreated);
        controller.addOnPlatformViewCreatedListener((id) {
          if (mounted) unawaited(widget.onCreated(id));
        });
        return controller;
      },
    );
  }
}
