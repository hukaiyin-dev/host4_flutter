package com.host4.libretro;

import android.content.Context;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

import java.util.ArrayList;
import java.util.HashSet;
import java.util.Set;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.platform.PlatformView;
import io.flutter.plugin.platform.PlatformViewFactory;

public final class Host4FlutterLibretroPlugin implements FlutterPlugin {
    private final Set<GameSurface> views = new HashSet<>();

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        binding.getPlatformViewRegistry().registerViewFactory(
                "host4_flutter_libretro/game_surface", new PlatformViewFactory(null) {
                    @Override
                    public PlatformView create(@NonNull Context context, int viewId, @Nullable Object args) {
                        GameSurface surface = new GameSurface(context, viewId, binding.getBinaryMessenger(), views);
                        views.add(surface);
                        return surface;
                    }
                });
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        for (GameSurface view : new ArrayList<>(views)) view.dispose();
    }
}
