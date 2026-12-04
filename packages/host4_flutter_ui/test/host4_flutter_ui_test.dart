import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:host4_flutter_ui/host4_flutter_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('loads the packaged default JSON theme', () async {
    final theme = await Host4ThemeLoader.loadFromAsset(
      rootBundle,
      Host4ThemeAssets.defaultTokensAssetPath,
    );

    expect(theme.meta.themeId, Host4ThemeAssets.defaultThemeId);
    expect(theme.meta.displayName('en'), Host4ThemeAssets.defaultThemeName);
    expect(theme.meta.supportedModes, ['light', 'dark']);
    expect(
      theme.images.pageBackground,
      'packages/host4_flutter_ui/assets/themes/default/images/page_background_light.png',
    );
    expect(theme.components.button.minHeight, greaterThan(0));
  });

  test('loads packaged catalog JSON and applies every theme', () async {
    final catalog = await Host4ThemeAssets.loadCatalog(rootBundle);

    expect(catalog.map((entry) => entry.themeKey), [
      'default',
      'obsidian',
      'mint',
    ]);
    expect(catalog.first.displayName('zh-CN'), '默认主题');
    expect(
      catalog.first.tokensAssetPath,
      Host4ThemeAssets.defaultTokensAssetPath,
    );
    expect(
      catalog.first.previewAssetPath,
      'packages/host4_flutter_ui/assets/themes/default/images/theme_preview_default.png',
    );

    final manager = Host4ThemeManager(catalog: catalog, bundle: rootBundle);
    addTearDown(manager.dispose);

    for (final entry in catalog) {
      await manager.applyTheme(entry.themeId);
      expect(manager.currentThemeKey, entry.themeKey);
      expect(manager.currentThemeId, entry.themeId);
      expect(manager.theme.meta.themeId, entry.themeId);
    }
  });

  test('theme identity includes version and names by locale', () async {
    final catalog = await Host4ThemeAssets.loadCatalog(rootBundle);
    final first = catalog.first;
    expect(first.themeKey, 'default');
    expect(first.themeId, 'default_1.0.0');
    expect(first.displayName('zh-CN'), '默认主题');
    expect(first.displayName('en'), 'Default Aurora');

    final manager = Host4ThemeManager(catalog: catalog, bundle: rootBundle);
    addTearDown(manager.dispose);
    await manager.applyTheme(first.themeId);
    expect(manager.currentThemeKey, 'default');
    expect(manager.currentThemeId, 'default_1.0.0');
    expect(manager.theme.meta.themeId, 'default_1.0.0');
  });

  test(
    'selects different versions of the same theme key by theme ID',
    () async {
      final manifest =
          jsonDecode(_readThemeFile('manifest.json')) as Map<String, dynamic>;
      final files = <String, String>{};
      for (final version in ['1', '2']) {
        final base = 'assets/themes/default-$version/';
        files['${base}manifest.json'] = jsonEncode({
          ...manifest,
          'version': version,
        });
        files['${base}tokens.json'] = _readThemeFile('tokens.json');
        files['${base}asset.json'] = _readThemeFile('asset.json');
      }
      final catalog = [
        for (final version in ['1', '2'])
          Host4ThemeCatalogEntry(
            themeKey: 'default',
            themeName: const [
              Host4LocalizedThemeName(locale: 'en', name: 'Default'),
            ],
            version: version,
            tokensAssetPath: 'assets/themes/default-$version/tokens.json',
          ),
      ];
      final manager = Host4ThemeManager(
        catalog: catalog,
        bundle: _FakeAssetBundle(files),
      );
      addTearDown(manager.dispose);

      await manager.applyTheme('default_1');
      expect(manager.currentThemeId, 'default_1');
      await manager.applyTheme('default_2');
      expect(manager.currentThemeId, 'default_2');
      expect(manager.currentThemeKey, 'default');
    },
  );

  test('rejects duplicate theme IDs in a catalog', () async {
    final catalogJson =
        jsonDecode(File('assets/themes/catalog.json').readAsStringSync())
            as Map<String, dynamic>;
    final entries = catalogJson['themes'] as List<dynamic>;
    entries.add(Map<String, dynamic>.from(entries.first as Map));
    final bundle = _FakeAssetBundle({
      'assets/themes/catalog.json': jsonEncode(catalogJson),
    });

    await expectLater(
      Host4ThemeCatalog.loadFromAsset(bundle, 'assets/themes/catalog.json'),
      throwsA(isA<FormatException>()),
    );
  });

  test('generated theme ID survives mode changes and differs by job', () async {
    final tokens =
        jsonDecode(_readThemeFile('tokens.json')) as Map<String, dynamic>;
    final manager = Host4ThemeManager(catalog: const [], bundle: rootBundle);
    addTearDown(manager.dispose);
    const images = Host4ThemeImages(
      pageBackground: 'test.png',
      heroBanner: '',
      spotIllustration: '',
      tabItems: [],
    );

    await manager.applyGeneratedTheme(
      tokens,
      themeKey: 'generated:job-a',
      version: '1',
      themeName: const [
        Host4LocalizedThemeName(locale: 'en', name: 'Generated'),
      ],
      images: images,
    );
    expect(manager.currentThemeId, 'generated:job-a_1');
    expect(manager.theme.meta.themeId, 'generated:job-a_1');

    await manager.applyMode('dark');
    expect(manager.currentThemeId, 'generated:job-a_1');
    expect(manager.theme.meta.themeId, 'generated:job-a_1');
    expect(manager.currentMode, 'dark');

    await manager.applyGeneratedTheme(
      tokens,
      themeKey: 'generated:job-b',
      version: '1',
      themeName: const [
        Host4LocalizedThemeName(locale: 'en', name: 'Generated'),
      ],
    );
    expect(manager.currentThemeId, 'generated:job-b_1');
    expect(manager.theme.meta.themeId, 'generated:job-b_1');
  });

  test(
    'loads runtime theme from manifest plus multi-mode tokens json',
    () async {
      final bundle = _FakeAssetBundle({
        'assets/themes/default/manifest.json': _readThemeFile('manifest.json'),
        'assets/themes/default/tokens.json': _readThemeFile('tokens.json'),
        'assets/themes/default/asset.json': _readThemeFile('asset.json'),
      });

      final theme = await Host4ThemeLoader.loadFromAsset(
        bundle,
        'assets/themes/default/tokens.json',
      );

      expect(theme.meta.themeId, 'default_1.0.0');
      expect(theme.meta.displayName('en'), 'Default Aurora');
      expect(theme.meta.mode, 'light');
      expect(theme.meta.supportedModes, ['light', 'dark']);
      expect(theme.colors.brandPrimary, const Color(0xFF774FEF));
      expect(theme.spacing.page, 24.0);
      expect(theme.spacing.inputVertical, 12);
      expect(
        theme.images.heroBanner,
        'assets/themes/default/images/hero_banner_light.png',
      );
      expect(
        theme.components.button.labelStyle.fontSize,
        theme.typography.label.fontSize,
      );
      expect(theme.components.button.sizes.xs.minHeight, 34);
      expect(theme.components.button.sizes.xs.iconOnlyExtent, 24);
      expect(theme.components.button.spacing.xsHorizontal, 8);
      expect(theme.components.button.ghost.selectedState, isNotNull);
      expect(
        theme.components.button.popoverPrimary.pressedState.foreground,
        const Color(0xFFFFFFFF),
      );
      expect(theme.components.card.padding, theme.spacing.card);
      expect(theme.components.pageShell.image, theme.images.pageBackground);
    },
  );

  test(
    'loads dark mode and keeps component tokens aligned with semantic resolution',
    () async {
      final bundle = _FakeAssetBundle({
        'assets/themes/default/manifest.json': _readThemeFile('manifest.json'),
        'assets/themes/default/tokens.json': _readThemeFile('tokens.json'),
        'assets/themes/default/asset.json': _readThemeFile('asset.json'),
      });

      final theme = await Host4ThemeLoader.loadFromAsset(
        bundle,
        'assets/themes/default/tokens.json',
        mode: 'dark',
      );

      expect(theme.meta.mode, 'dark');
      expect(theme.colors.pageBackground, const Color(0xFF121A29));
      expect(theme.colors.textPrimary, const Color(0xFFFFFFFF));
      expect(theme.colors.brandPrimary, const Color(0xFF5C7CFA));
      expect(theme.components.card.background, const Color(0xFF1A2436));
      expect(
        theme.components.button.primary.defaultState.background,
        const Color(0xFF5C7CFA),
      );
      expect(
        theme.components.button.primary.defaultState.foreground,
        const Color(0xFFFFFFFF),
      );
      expect(
        theme.components.button.popoverSecondary.focusedState.foreground,
        const Color(0xFFFFFFFF),
      );
      expect(theme.components.tabBar.items.length, 3);
      expect(
        theme.components.pageShell.image,
        'assets/themes/default/images/page_background_dark.png',
      );
    },
  );

  test('throws a clear error for circular token references', () async {
    final cyclicTheme =
        jsonDecode(_readThemeFile('tokens.json')) as Map<String, dynamic>;
    final brand =
        ((cyclicTheme['semantic'] as Map<String, dynamic>)['color']
                as Map<String, dynamic>)['brand']
            as Map<String, dynamic>;
    brand['primary'] = {
      'light': '{semantic.color.brand.secondary}',
      'dark': '{semantic.color.brand.secondary}',
    };
    brand['secondary'] = {
      'light': '{semantic.color.brand.primary}',
      'dark': '{semantic.color.brand.primary}',
    };

    await expectLater(
      Host4ThemeLoader.loadFromMap(
        cyclicTheme,
        themeKey: 'generated:test',
        version: '1',
        themeName: const [
          Host4LocalizedThemeName(locale: 'en', name: 'Generated'),
        ],
      ),
      throwsA(
        isA<FormatException>()
            .having(
              (error) => error.message,
              'message',
              contains('Circular token reference detected:'),
            )
            .having(
              (error) => error.message,
              'message',
              contains('semantic.color.brand.primary'),
            )
            .having(
              (error) => error.message,
              'message',
              contains('semantic.color.brand.secondary'),
            ),
      ),
    );
  });
}

class _FakeAssetBundle extends CachingAssetBundle {
  _FakeAssetBundle(this.values);

  final Map<String, String> values;

  @override
  Future<ByteData> load(String key) async {
    final value = values[key];
    if (value == null) {
      throw StateError('Missing fake asset: $key');
    }
    final bytes = Uint8List.fromList(utf8.encode(value));
    return ByteData.view(bytes.buffer);
  }

  @override
  Future<String> loadString(String key, {bool cache = true}) async {
    final value = values[key];
    if (value == null) {
      throw StateError('Missing fake asset: $key');
    }
    return value;
  }
}

String _readThemeFile(String fileName) {
  final file = File('assets/themes/default/$fileName');
  return file.readAsStringSync();
}
