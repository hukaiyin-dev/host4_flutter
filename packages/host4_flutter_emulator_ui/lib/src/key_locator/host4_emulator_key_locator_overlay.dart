import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/generated/emulator_ui_localizations.dart';

class Host4EmulatorKeyLocatorOverlay extends StatefulWidget {
  const Host4EmulatorKeyLocatorOverlay({
    this.visibleDuration = const Duration(seconds: 3),
    super.key,
  });

  final Duration visibleDuration;

  @override
  State<Host4EmulatorKeyLocatorOverlay> createState() =>
      _Host4EmulatorKeyLocatorOverlayState();
}

class _Host4EmulatorKeyLocatorOverlayState
    extends State<Host4EmulatorKeyLocatorOverlay> {
  Timer? _timer;
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.visibleDuration, () {
      if (mounted) setState(() => _visible = false);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    return Material(
      key: const ValueKey<String>('key_locate.guidance_overlay'),
      color: const Color(0xCC121A29),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _dismiss,
        child: _buildGuidanceContent(context),
      ),
    );
  }

  void _dismiss() {
    _timer?.cancel();
    if (mounted && _visible) setState(() => _visible = false);
  }

  Widget _buildGuidanceContent(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final landscape = constraints.maxWidth > constraints.maxHeight;
        final designSize = landscape
            ? const Size(844, 390)
            : const Size(390, 844);
        final heightScale = constraints.maxHeight / designSize.height;
        final imageSize = landscape
            ? const Size(432, 148)
            : const Size(336, 211);
        final imageScale = math.min(
          heightScale,
          (constraints.maxWidth - 32) / imageSize.width,
        );
        return Semantics(
          container: true,
          explicitChildNodes: true,
          child: Stack(
            children: <Widget>[
              Positioned(
                top: (landscape ? 48 : 73) * heightScale,
                left: 0,
                right: 0,
                child: _LocatorHeader(landscape: landscape),
              ),
              Positioned(
                top: (landscape ? 120 : 138) * heightScale,
                left: 0,
                right: 0,
                child: Center(
                  child: Image.asset(
                    landscape
                        ? 'assets/key_locator/instruction_landscape.png'
                        : 'assets/key_locator/instruction_portrait.png',
                    package: 'host4_flutter_emulator_ui',
                    width: imageSize.width * imageScale,
                    height: imageSize.height * imageScale,
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.high,
                  ),
                ),
              ),
              Positioned(
                top: (landscape ? 276 : 363) * heightScale,
                left: 0,
                right: 0,
                child: _LocatorFooter(landscape: landscape),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _LocatorHeader extends StatelessWidget {
  const _LocatorHeader({required this.landscape});

  final bool landscape;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Semantics(
          identifier: landscape
              ? 'landscape.key_locate.title'
              : 'key_locate.title',
          child: Text(
            EmulatorUiLocalizations.of(context).keyLocatorTitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontFamily: 'Alibaba PuHuiTi 2.0',
              fontSize: 20,
              fontWeight: FontWeight.w900,
              height: 22 / 20,
              letterSpacing: 0.1,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          EmulatorUiLocalizations.of(context).keyLocatorInstruction,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Color(0xFFF4F7FC),
            fontFamily: 'Alibaba PuHuiTi 2.0',
            fontSize: 14,
            fontWeight: FontWeight.w400,
            height: 18 / 14,
            letterSpacing: 0.1,
          ),
        ),
      ],
    );
  }
}

class _LocatorFooter extends StatelessWidget {
  const _LocatorFooter({required this.landscape});

  final bool landscape;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          landscape
              ? EmulatorUiLocalizations.of(context).keyLocatorLandscapeHint
              : EmulatorUiLocalizations.of(context).keyLocatorPortraitHint,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Color(0xFFF4F7FC),
            fontFamily: 'Alibaba PuHuiTi 2.0',
            fontSize: 14,
            fontWeight: FontWeight.w400,
            height: 18 / 14,
            letterSpacing: 0.1,
          ),
        ),
        const SizedBox(height: 8),
        Semantics(
          identifier: 'key_locate.status_text',
          child: Text(
            EmulatorUiLocalizations.of(context).keyLocatorGamepatchHint,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Color(0xFF9BA8C3),
              fontFamily: 'Alibaba PuHuiTi 2.0',
              fontSize: 12,
              fontWeight: FontWeight.w400,
              height: 16 / 12,
              letterSpacing: 0.2,
            ),
          ),
        ),
      ],
    );
  }
}
