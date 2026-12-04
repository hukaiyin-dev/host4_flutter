import 'package:flutter/services.dart';

import 'host4_theme_manager.dart';
import 'host4_runtime_theme.dart';

class Host4ThemeAssets {
  const Host4ThemeAssets._();

  static const defaultThemeKey = 'default';
  static const defaultThemeId = 'default_1.0.0';
  static const defaultThemeName = 'Default Aurora';
  static const catalogAssetPath =
      'packages/host4_flutter_ui/assets/themes/catalog.json';
  static const defaultTokensAssetPath =
      'packages/host4_flutter_ui/assets/themes/default/tokens.json';

  static const defaultCatalog = <Host4ThemeCatalogEntry>[
    Host4ThemeCatalogEntry(
      themeKey: defaultThemeKey,
      themeName: [
        Host4LocalizedThemeName(locale: 'zh-CN', name: '默认主题'),
        Host4LocalizedThemeName(locale: 'en', name: defaultThemeName),
      ],
      version: '1.0.0',
      tokensAssetPath: defaultTokensAssetPath,
      previewAssetPath:
          'packages/host4_flutter_ui/assets/themes/default/images/theme_preview_default.png',
      previewColor: '#EEF3FF',
    ),
    Host4ThemeCatalogEntry(
      themeKey: 'obsidian',
      themeName: [
        Host4LocalizedThemeName(locale: 'zh-CN', name: '曜石主题'),
        Host4LocalizedThemeName(locale: 'en', name: 'Obsidian Pulse'),
      ],
      version: '1.0.0',
      tokensAssetPath:
          'packages/host4_flutter_ui/assets/themes/obsidian/tokens.json',
      previewAssetPath:
          'packages/host4_flutter_ui/assets/themes/obsidian/theme_preview_obsidian.png',
      previewColor: '#EEF8FF',
    ),
    Host4ThemeCatalogEntry(
      themeKey: 'mint',
      themeName: [
        Host4LocalizedThemeName(locale: 'zh-CN', name: '薄荷主题'),
        Host4LocalizedThemeName(locale: 'en', name: 'Mint Circuit'),
      ],
      version: '1.0.0',
      tokensAssetPath:
          'packages/host4_flutter_ui/assets/themes/mint/tokens.json',
      previewAssetPath:
          'packages/host4_flutter_ui/assets/themes/mint/theme_preview_mint.png',
      previewColor: '#FFF4E6',
    ),
  ];

  static Future<List<Host4ThemeCatalogEntry>> loadCatalog(
    AssetBundle bundle, {
    String catalogAssetPath = Host4ThemeAssets.catalogAssetPath,
  }) {
    return Host4ThemeCatalog.loadFromAsset(bundle, catalogAssetPath);
  }
}
