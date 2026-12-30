package com.host4.libretro;

import android.app.Activity;
import android.content.Context;
import android.content.pm.PackageManager;
import android.os.Handler;
import android.os.Looper;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

import java.util.ArrayList;
import java.util.HashSet;
import java.util.Set;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.PluginRegistry;
import io.flutter.plugin.platform.PlatformView;
import io.flutter.plugin.platform.PlatformViewFactory;

public final class Host4FlutterLibretroPlugin implements FlutterPlugin, ActivityAware,
        PluginRegistry.RequestPermissionsResultListener {
    private static final int CAPTURE_REQUEST = 40228;
    private final Handler main = new Handler(Looper.getMainLooper());
    private ActivityPluginBinding binding;
    private CompletableFuture<Boolean> pendingCapture;

    @Override public void onAttachedToActivity(@NonNull ActivityPluginBinding binding) {
        this.binding = binding;
        binding.addRequestPermissionsResultListener(this);
    }

    @Override public void onDetachedFromActivity() {
        binding.removeRequestPermissionsResultListener(this);
        binding = null;
        finishCaptureRequest(false);
    }

    @Override public void onDetachedFromActivityForConfigChanges() {
        onDetachedFromActivity();
    }

    @Override public void onReattachedToActivityForConfigChanges(@NonNull ActivityPluginBinding binding) {
        onAttachedToActivity(binding);
    }

    private void finishCaptureRequest(boolean granted) {
        if (pendingCapture != null) pendingCapture.complete(granted);
        pendingCapture = null;
    }

    @Override public boolean onRequestPermissionsResult(int code, @NonNull String[] permissions,
                                                        @NonNull int[] results) {
        if (code != CAPTURE_REQUEST) return false;
        finishCaptureRequest(results.length == 1 &&
                results[0] == PackageManager.PERMISSION_GRANTED);
        return true;
    }

    // Only the native capture thread waits. A core may open its device just once at boot.
    boolean requestCapture(String permission) {
        if (Looper.myLooper() == Looper.getMainLooper()) return false;
        CompletableFuture<Boolean> reply = new CompletableFuture<>();
        main.post(() -> {
            Activity activity = binding == null ? null : binding.getActivity();
            if (reply.isDone() || pendingCapture != null || activity == null ||
                    activity.isFinishing() || activity.isDestroyed()) {
                reply.complete(false);
                return;
            }
            pendingCapture = reply;
            try {
                activity.requestPermissions(new String[]{permission}, CAPTURE_REQUEST);
            } catch (RuntimeException error) {
                finishCaptureRequest(false);
            }
        });
        try {
            return reply.get(60, TimeUnit.SECONDS);
        } catch (InterruptedException error) {
            Thread.currentThread().interrupt();
            return false;
        } catch (ExecutionException | TimeoutException ignored) {
            return false;
        } finally {
            if (reply.complete(false)) {
                main.post(() -> {
                    if (pendingCapture == reply) pendingCapture = null;
                });
            }
        }
    }

    private final Set<GameSurface> views = new HashSet<>();

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        binding.getPlatformViewRegistry().registerViewFactory(
                "host4_flutter_libretro/game_surface", new PlatformViewFactory(null) {
                    @Override
                    public PlatformView create(@NonNull Context context, int viewId, @Nullable Object args) {
                        GameSurface surface = new GameSurface(context, viewId,
                                binding.getBinaryMessenger(), views, Host4FlutterLibretroPlugin.this);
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
