package com.host4.libretro;

import android.content.Context;
import android.graphics.SurfaceTexture;
import android.os.Handler;
import android.os.Looper;
import android.util.Base64;
import android.util.Log;
import android.view.Surface;
import android.view.MotionEvent;
import android.view.TextureView;
import android.view.View;

import java.io.File;
import java.io.IOException;
import java.util.Set;
import java.util.concurrent.Executor;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.platform.PlatformView;

final class GameSurface extends TextureView implements PlatformView, TextureView.SurfaceTextureListener, RetroArchSession.Listener {
    private static final String TAG = "Host4RetroArch";
    // Serialize ownership across views. The worker retires while no view needs it.
    private static final Executor GAME = new ThreadPoolExecutor(0, 1, 15, TimeUnit.SECONDS,
            new LinkedBlockingQueue<>(), action -> new Thread(action, TAG));
    private static final Handler MAIN = new Handler(Looper.getMainLooper());
    private static GameSurface owner;

    private final Set<GameSurface> views;
    private final MethodChannel channel;
    private volatile boolean disposed;
    private volatile boolean windowVisible;
    private volatile SurfaceTexture availableTexture;

    // Game-thread state.
    private SurfaceTexture attachedTexture;
    private Surface surface;
    private boolean running;
    private boolean paused;
    private volatile boolean touchInputEnabled;
    private int activeTouchPointerId = -1;
    private double rate = 1.0;
    private String corePath;
    private String romPath;
    private String systemPath;
    private String savePath;
    private byte[] sram;
    private byte[] suspendedState;
    private MethodChannel.Result launchReply;
    private RetroArchSession session;
    private final CaptureContext capture;

    GameSurface(Context context, int id, BinaryMessenger messenger, Set<GameSurface> views,
                Host4FlutterLibretroPlugin plugin) {
        super(context);
        this.views = views;
        capture = new CaptureContext(context.getApplicationContext(), plugin);
        this.channel = new MethodChannel(messenger, "host4_flutter_libretro/game_surface/" + id);
        channel.setMethodCallHandler((call, result) -> GAME.execute(() -> handle(call, result)));
        setSurfaceTextureListener(this);
    }

    @Override public View getView() { return this; }

    @Override public boolean onTouchEvent(MotionEvent event) {
        if (!touchInputEnabled) return super.onTouchEvent(event);
        final int action = event.getActionMasked();
        switch (action) {
            case MotionEvent.ACTION_DOWN:
                activeTouchPointerId = event.getPointerId(0);
                RetroArchSession.pointer(
                        event.getX(0), event.getY(0),
                        getWidth(), getHeight(), true);
                return true;
            case MotionEvent.ACTION_MOVE:
                if (activeTouchPointerId >= 0) {
                    int index = event.findPointerIndex(activeTouchPointerId);
                    if (index >= 0) {
                        RetroArchSession.pointer(
                                event.getX(index), event.getY(index),
                                getWidth(), getHeight(), true);
                    }
                }
                return true;
            case MotionEvent.ACTION_POINTER_DOWN:
                return true;
            case MotionEvent.ACTION_UP:
            case MotionEvent.ACTION_CANCEL:
                RetroArchSession.pointer(0, 0, getWidth(), getHeight(), false);
                activeTouchPointerId = -1;
                return true;
            case MotionEvent.ACTION_POINTER_UP:
                if (event.getPointerId(event.getActionIndex()) == activeTouchPointerId) {
                    RetroArchSession.pointer(0, 0, getWidth(), getHeight(), false);
                    activeTouchPointerId = -1;
                }
                return true;
            default:
                return true;
        }
    }

    @Override public void onSurfaceTextureAvailable(SurfaceTexture texture, int width, int height) {
        windowVisible = getWindowVisibility() == VISIBLE;
        availableTexture = texture;
        GAME.execute(() -> {
            if (disposed || availableTexture != texture) return;
            attachedTexture = texture;
            surface = new Surface(texture);
            startWhenReady();
        });
    }

    @Override public void onSurfaceTextureSizeChanged(SurfaceTexture texture, int width, int height) {
        GAME.execute(() -> {
            if (disposed || availableTexture != texture || session == null) return;
            try {
                session.execute(() -> RetroArchSession.updateSurfaceSize(width, height));
            } catch (RuntimeException | LinkageError error) {
                fail(error);
            }
        });
    }
    @Override public void onSurfaceTextureUpdated(SurfaceTexture texture) {}

    @Override public boolean onSurfaceTextureDestroyed(SurfaceTexture texture) {
        availableTexture = null;
        GAME.execute(() -> {
            try {
                if (attachedTexture == texture) {
                    suspend();
                    releaseSurface();
                }
            } finally {
                texture.release();
            }
        });
        // Keep the buffer queue alive until RetroArch has finished using its EGL window.
        return false;
    }

    @Override protected void onWindowVisibilityChanged(int visibility) {
        super.onWindowVisibilityChanged(visibility);
        boolean visible = visibility == VISIBLE;
        windowVisible = visible;
        GAME.execute(() -> {
            if (disposed) return;
            if (visible) startWhenReady();
            else suspend();
        });
    }

    private void releaseSurface() {
        if (surface != null) surface.release();
        surface = null;
        attachedTexture = null;
    }

    private void suspend() {
        if (session == null) return;
        try {
            stopCore(running && !disposed);
        } catch (RuntimeException | LinkageError error) {
            fail(error);
        }
    }

    private boolean hasSurface() {
        return !disposed && windowVisible && attachedTexture == availableTexture
                && surface != null && surface.isValid();
    }

    private void startWhenReady() {
        if (owner != this || session != null || !hasSurface()) return;
        try {
            session = new RetroArchSession(this);
            session.start(capture, surface, corePath,
                    romPath, systemPath, savePath, sram, suspendedState);
        } catch (RuntimeException | LinkageError error) {
            session = null;
            fail(error);
        }
    }

    @Override public void onFirstFrame(RetroArchSession source) {
        GAME.execute(() -> {
            if (source != session || !hasSurface()) return;
            try {
                running = true;
                if (paused) {
                    byte[] state = suspendedState;
                    source.execute(() -> {
                        RetroArchSession.pause(true);
                        // Rendering the first frame advances a restored core.
                        if (state != null && !RetroArchSession.loadState(state))
                            throw new IllegalStateException("Unable to restore paused game state");
                    });
                }
                suspendedState = null;
                if (rate != 1.0) source.execute(() -> RetroArchSession.setRate(rate));
                if (launchReply != null) {
                    launchReply.success(true);
                    launchReply = null;
                }
            } catch (RuntimeException | LinkageError error) {
                fail(error);
            }
        });
    }

    @Override public void onExit(RetroArchSession source, Throwable failure) {
        GAME.execute(() -> {
            if (source != session) return;
            running = false;
            session = null;
            fail(failure != null ? failure : new IllegalStateException("RetroArch session ended"));
        });
    }

    private void stopCore(boolean preserve) {
        RetroArchSession active = session;
        session = null;
        running = false;
        if (active != null) active.close(preserve ? () -> {
            sram = RetroArchSession.saveSram();
            suspendedState = RetroArchSession.saveState(StateBudget.captureLimit(StateBudget.available(), false));
            if (suspendedState == null || suspendedState.length == 0)
                throw new IllegalStateException("Unable to preserve game state after surface loss");
        } : null);
    }

    private void end(String reason) {
        if (owner == this) {
            owner = null;
            stopCore(false);
        }
        if (launchReply != null) {
            launchReply.error("libretro_error", reason, null);
            launchReply = null;
        }
        suspendedState = null;
        sram = null;
        touchInputEnabled = false;
        activeTouchPointerId = -1;
    }

    private void fail(Throwable error) {
        String message = error.toString();
        Log.e(TAG, message, error);
        boolean launched = launchReply == null;
        end(message);
        if (launched) MAIN.post(() -> {
            if (!disposed) channel.invokeMethod("runtimeError", message);
        });
    }

    private static String argument(MethodCall call, String key) {
        String value = call.argument(key);
        if (value == null || value.isEmpty()) throw new IllegalArgumentException("Missing " + key);
        return value;
    }

    private static String directory(MethodCall call, String key) throws IOException {
        File path = new File(argument(call, key));
        if (!path.isAbsolute() || (!path.isDirectory() && !path.mkdirs() && !path.isDirectory())) {
            throw new IOException("Cannot open " + key + ": " + path);
        }
        return path.getPath();
    }

    private void launch(MethodCall call, MethodChannel.Result result) throws IOException {
        if (owner == this) throw new IllegalStateException("Game already launched on this view");
        if (owner != null) {
            result.error("session_in_use", "Game session already active", null);
            return;
        }
        String core = argument(call, "core");
        String coreId = core.toLowerCase(java.util.Locale.ROOT);
        corePath = BundledCore.resolve(getContext(), core).getAbsolutePath();
        romPath = argument(call, "romPath");
        if (!new File(romPath).isFile()) throw new IOException("ROM is unavailable: " + romPath);
        systemPath = directory(call, "systemPath");
        savePath = directory(call, "savePath");
        String encoded = call.argument("sram");
        sram = encoded == null || encoded.isEmpty() ? null : Base64.decode(encoded, Base64.DEFAULT);
        if (disposed) throw new IllegalStateException("Game surface disposed");
        Boolean acceptsTouch = call.argument("acceptsTouch");
        touchInputEnabled = acceptsTouch != null ? acceptsTouch : coreId.contains("desmume")
                || coreId.contains("azahar")
                || coreId.contains("citra");
        owner = this;
        paused = false;
        rate = 1.0;
        launchReply = result;
        startWhenReady();
    }

    private void exportState(MethodChannel.Result result) {
        byte[] state = running
                ? session.call(() -> RetroArchSession.saveState(StateBudget.captureLimit(StateBudget.available(), true)))
                : suspendedState;
        if (state == null || state.length == 0) throw new IllegalStateException("Core could not save state");

        // Recheck after capture, including snapshots retained across surface loss.
        if (!StateBudget.canEncode(state.length, StateBudget.available())) {
            Log.w(TAG, "Skipping saveState: insufficient heap for " + state.length + " bytes");
            result.error("libretro_error", "Not enough memory to export save state", null);
            return;
        }
        result.success(Base64.encodeToString(state, Base64.NO_WRAP));
    }

    private void handle(MethodCall call, MethodChannel.Result result) {
        try {
            if ("stop".equals(call.method)) {
                end("Game stopped");
                result.success(true);
                return;
            }
            if (disposed) throw new IllegalStateException("Game surface disposed");
            if ("launch".equals(call.method)) {
                launch(call, result);
                return;
            }
            if (owner != this) throw new IllegalStateException("Game session closed");
            if (("restart".equals(call.method) || "loadState".equals(call.method))
                    && (!running || !hasSurface())) {
                result.error("session_not_ready", "Retry after the game surface presents its first frame", null);
                return;
            }
            switch (call.method) {
                case "pause":
                    paused = true;
                    if (running) session.execute(() -> RetroArchSession.pause(true));
                    break;
                case "resume":
                    if (paused) {
                        paused = false;
                        if (running) session.execute(() -> RetroArchSession.pause(false));
                    }
                    break;
                case "setRate":
                    Number requested = call.argument("rate");
                    if (requested == null || !Double.isFinite(requested.doubleValue())) {
                        throw new IllegalArgumentException("Invalid playback rate");
                    }
                    rate = Math.max(0.5, Math.min(4.0, requested.doubleValue()));
                    if (running) session.execute(() -> RetroArchSession.setRate(rate));
                    break;
                case "button":
                    Integer player = call.argument("player");
                    String button = argument(call, "button");
                    Boolean down = call.argument("down");
                    if (player == null || player < 1 || player > 4 || down == null) {
                        throw new IllegalArgumentException("Invalid button event");
                    }
                    if (running && hasSurface()) session.execute(() -> RetroArchSession.button(player, button, down));
                    break;
                case "axis":
                    Integer port = call.argument("player");
                    Integer stick = call.argument("stick");
                    Integer x = call.argument("x");
                    Integer y = call.argument("y");
                    if (port == null || port < 1 || port > 4 || stick == null || stick < 0 ||
                            stick > 1 || x == null || y == null) throw new IllegalArgumentException("Invalid analog event");
                    if (running && hasSurface()) session.execute(() -> RetroArchSession.axis(port, stick, x, y));
                    break;
                case "restart":
                    session.execute(RetroArchSession::reset);
                    break;
                case "saveState":
                    try {
                        exportState(result);
                    } catch (OutOfMemoryError error) {
                        // Fail this snapshot only. The caller can still flush SRAM and stop the core.
                        Log.w(TAG, "Out of memory exporting saveState");
                        result.error("libretro_error", "Not enough memory to export save state", null);
                    }
                    return;
                case "loadState":
                    byte[] restore = Base64.decode(argument(call, "state"), Base64.DEFAULT);
                    if (!session.call(() -> RetroArchSession.loadState(restore)))
                        throw new IllegalArgumentException("Core rejected save state");
                    break;
                case "saveSram":
                    byte[] battery = running ? session.call(RetroArchSession::saveSram) : sram;
                    result.success(battery == null ? "" : Base64.encodeToString(battery, Base64.NO_WRAP));
                    return;
                default:
                    result.notImplemented();
                    return;
            }
            result.success(true);
        } catch (IOException | RuntimeException | LinkageError error) {
            Log.e(TAG, call.method + " failed", error);
            result.error("libretro_error", error.toString(), null);
        }
    }

    @Override public void dispose() {
        if (disposed) return;
        disposed = true;
        views.remove(this);
        channel.setMethodCallHandler(null);
        GAME.execute(() -> {
            try {
                end("Game surface disposed");
            } finally {
                releaseSurface();
            }
        });
    }
}
