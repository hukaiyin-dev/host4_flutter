import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:host4_flutter_ui/host4_flutter_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

class WebThemeDemoPage extends StatefulWidget {
  const WebThemeDemoPage({super.key});

  @override
  State<WebThemeDemoPage> createState() => _WebThemeDemoPageState();
}

class _WebThemeDemoPageState extends State<WebThemeDemoPage> {
  late final WebViewController _controller;
  Host4ThemeManager? _manager;
  String? _locale;
  bool _webReady = false;
  String? _error;
  Set<String> _allowedResources = const {};
  int _snapshotGeneration = 0;

  bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    if (_supported) {
      _controller = WebViewController();
      unawaited(_initializeWebView());
    }
  }

  Future<void> _initializeWebView() async {
    try {
      await _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await _controller.addJavaScriptChannel(
        'Host4ThemeBridge',
        onMessageReceived: (message) =>
            unawaited(_handleMessage(message.message)),
      );
      await _controller.loadFlutterAsset('assets/web/theme_demo.html');
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final locale = Localizations.localeOf(context).toLanguageTag();
    if (locale != _locale) {
      _locale = locale;
      unawaited(_sendTheme());
    }
    final manager = context.host4ThemeManager;
    if (!identical(manager, _manager)) {
      _manager?.removeListener(_onThemeChanged);
      _manager = manager;
      manager.addListener(_onThemeChanged);
    }
  }

  void _onThemeChanged() {
    if (_manager?.isLoading == false) unawaited(_sendTheme());
  }

  Future<void> _sendTheme() async {
    final manager = _manager;
    if (!_webReady ||
        manager == null ||
        !manager.isReady ||
        manager.isLoading) {
      return;
    }
    final themeId = manager.currentThemeId;
    final mode = manager.currentMode;
    final entry = manager.catalog
        .where((item) => item.themeId == themeId)
        .firstOrNull;
    if (entry == null || mode == null) {
      if (mounted) setState(() => _error = 'H5 示例目前支持四套内置主题');
      return;
    }

    final generation = ++_snapshotGeneration;
    final base = entry.tokensAssetPath.substring(
      0,
      entry.tokensAssetPath.lastIndexOf('/') + 1,
    );
    try {
      final strings = await Future.wait([
        rootBundle.loadString('${base}manifest.json'),
        rootBundle.loadString(entry.tokensAssetPath),
        rootBundle.loadString('${base}asset.json'),
      ]);
      if (!mounted || generation != _snapshotGeneration) return;
      final manifest = jsonDecode(strings[0]);
      final tokens = jsonDecode(strings[1]);
      final asset = jsonDecode(strings[2]);
      _allowedResources = _collectResourcePaths(asset, base);
      await _controller.runJavaScript(
        'window.Host4Theme.receiveTheme(${jsonEncode({
          'protocolVersion': 1,
          'themeKey': entry.themeKey,
          'themeName': entry.themeName.map((name) => {'locale': name.locale, 'name': name.name}).toList(),
          'version': entry.version,
          'themeId': themeId,
          'mode': mode,
          'locale': _locale,
          'assetBase': base,
          'manifest': manifest,
          'tokens': tokens,
          'asset': asset,
        })});',
      );
      if (mounted) setState(() => _error = null);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  Future<void> _handleMessage(String raw) async {
    Map<String, dynamic> message;
    try {
      message = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    if (message['type'] == 'ready') {
      _webReady = true;
      await _sendTheme();
    } else if (message['type'] == 'requestResource') {
      await _sendResource(message);
    }
  }

  Future<void> _sendResource(Map<String, dynamic> request) async {
    final manager = _manager;
    final themeId = request['themeId'];
    final mode = request['mode'];
    final resourceKey = request['resourceKey'];
    final requestId = request['requestId'];
    if (manager == null ||
        themeId is! String ||
        mode is! String ||
        resourceKey is! String ||
        requestId is! String ||
        themeId != manager.currentThemeId ||
        mode != manager.currentMode ||
        !_allowedResources.contains(resourceKey)) {
      return;
    }
    try {
      final bytes = await rootBundle.load(resourceKey);
      final encoded = base64Encode(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );
      const chunkSize = 48 * 1024;
      final total = (encoded.length / chunkSize).ceil();
      for (var index = 0; index < total; index++) {
        if (!mounted ||
            themeId != manager.currentThemeId ||
            mode != manager.currentMode) {
          return;
        }
        final start = index * chunkSize;
        final end = (start + chunkSize).clamp(0, encoded.length);
        await _controller.runJavaScript(
          'window.Host4Theme.receiveResourceChunk(${jsonEncode({'requestId': requestId, 'themeId': themeId, 'mode': mode, 'index': index, 'total': total, 'mimeType': _mimeType(resourceKey), 'data': encoded.substring(start, end)})});',
        );
      }
    } catch (error) {
      if (mounted) {
        await _controller.runJavaScript(
          'window.Host4Theme.receiveResourceError(${jsonEncode({'requestId': requestId, 'message': '$error'})});',
        );
      }
      if (mounted) setState(() => _error = '$error');
    }
  }

  @override
  void dispose() {
    _manager?.removeListener(_onThemeChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.host4Theme;
    final manager = context.host4ThemeManager;
    final selectedId =
        manager.catalog.any((entry) => entry.themeId == manager.currentThemeId)
        ? manager.currentThemeId
        : null;
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: theme.spacing.md),
          child: Row(
            children: [
              Expanded(
                child: DropdownButton<String>(
                  value: selectedId,
                  isExpanded: true,
                  items: [
                    for (final entry in manager.catalog)
                      DropdownMenuItem(
                        value: entry.themeId,
                        child: Text(
                          entry.displayName(
                            Localizations.localeOf(context).toLanguageTag(),
                          ),
                        ),
                      ),
                  ],
                  onChanged: (id) {
                    if (id != null) {
                      unawaited(
                        manager.applyTheme(id, mode: manager.currentMode),
                      );
                    }
                  },
                ),
              ),
              TextButton(
                onPressed: () => unawaited(
                  manager.applyMode(
                    manager.currentMode == 'dark' ? 'light' : 'dark',
                  ),
                ),
                child: Text(manager.currentMode == 'dark' ? 'Dark' : 'Light'),
              ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.all(theme.spacing.md),
          child: Text(
            _error ?? '当前主题：${manager.currentThemeId} · ${manager.currentMode}',
            style: theme.typography.caption.toTextStyle(
              theme.colors.textSecondary,
            ),
          ),
        ),
        Expanded(
          child: _supported
              ? WebViewWidget(controller: _controller)
              : const Center(child: Text('H5 主题示例需在 iOS 或 Android 上运行')),
        ),
      ],
    );
  }
}

Set<String> _collectResourcePaths(dynamic value, String base) {
  final paths = <String>{};
  void collect(dynamic node) {
    if (node is Map) {
      for (final child in node.values) {
        collect(child);
      }
    } else if (node is List) {
      for (final child in node) {
        collect(child);
      }
    } else if (node is String &&
        !node.contains('..') &&
        !node.contains('://') &&
        !node.startsWith('/')) {
      paths.add(
        node.startsWith('packages/') || node.startsWith('assets/')
            ? node
            : '$base$node',
      );
    }
  }

  collect(value);
  return paths;
}

String _mimeType(String path) {
  if (path.endsWith('.png')) return 'image/png';
  if (path.endsWith('.jpg') || path.endsWith('.jpeg')) return 'image/jpeg';
  if (path.endsWith('.webp')) return 'image/webp';
  if (path.endsWith('.svg')) return 'image/svg+xml';
  if (path.endsWith('.woff2')) return 'font/woff2';
  if (path.endsWith('.woff')) return 'font/woff';
  if (path.endsWith('.ttf')) return 'font/ttf';
  return 'application/octet-stream';
}
