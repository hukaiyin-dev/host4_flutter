package com.host4.libretro;

import android.content.Context;
import android.view.Surface;

import androidx.annotation.Keep;

import java.util.concurrent.Callable;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.FutureTask;

@Keep
final class RetroArchSession {
    static {
        System.loadLibrary("host4_retroarch");
    }

    interface Listener {
        void onFirstFrame(RetroArchSession session);
        void onExit(RetroArchSession session, Throwable failure);
    }

    private final Listener listener;
    private Thread thread;
    private FutureTask<?> pending;
    private boolean finished;

    RetroArchSession(Listener listener) {
        this.listener = listener;
    }

    void start(Context context, Surface surface, String core, String rom, String system,
               String save, byte[] sram, byte[] state) {
        thread = new Thread(() -> {
            Throwable failure = null;
            try {
                if (!run(context, surface, core, rom, system, save, sram, state))
                    failure = new IllegalStateException("RetroArch could not run " + rom);
            } catch (RuntimeException | LinkageError error) {
                failure = error;
            } finally {
                synchronized (this) {
                    finished = true;
                    if (pending != null) pending.cancel(false);
                    pending = null;
                }
                listener.onExit(this, failure);
            }
        }, "ra-main");
        thread.start();
    }

    private void firstFrame() { listener.onFirstFrame(this); }

    private void dispatchCommand() {
        FutureTask<?> task;
        synchronized (this) {
            task = pending;
            pending = null;
        }
        if (task != null) task.run();
    }

    // GameSurface serializes callers. RetroArch consumes each command on ra-main.
    <T> T call(Callable<T> command) {
        FutureTask<T> task = new FutureTask<>(command);
        synchronized (this) {
            if (finished) throw new IllegalStateException("RetroArch session ended");
            if (pending != null) throw new IllegalStateException("Concurrent RetroArch command");
            pending = task;
            notifyCommand();
        }
        try {
            return task.get();
        } catch (InterruptedException error) {
            Thread.currentThread().interrupt();
            throw new IllegalStateException(error);
        } catch (ExecutionException error) {
            throw new IllegalStateException(error.getCause());
        }
    }

    void execute(Runnable action) {
        call(() -> { action.run(); return null; });
    }

    void close(Runnable beforeExit) {
        FutureTask<Void> stop = new FutureTask<>(() -> {
            try {
                if (beforeExit != null) beforeExit.run();
            } finally {
                requestExit();
            }
            return null;
        });
        synchronized (this) {
            if (finished) {
                if (beforeExit != null) throw new IllegalStateException("RetroArch session ended before saving");
                return;
            }
            pending = stop;
            notifyCommand();
        }
        boolean interrupted = false;
        for (;;) {
            try {
                thread.join();
                break;
            } catch (InterruptedException error) {
                interrupted = true;
            }
        }
        try {
            if (beforeExit != null) stop.get();
        } catch (ExecutionException error) {
            throw new IllegalStateException(error.getCause());
        } catch (InterruptedException error) {
            interrupted = true;
            throw new IllegalStateException(error);
        } finally {
            if (interrupted) Thread.currentThread().interrupt();
        }
    }

    private native boolean run(Context context, Surface surface, String core, String rom,
                               String system, String save, byte[] initialSram, byte[] initialState);
    private static native void notifyCommand();
    private static native void requestExit();
    static native void button(int playerOneBased, String button, boolean down);
    static native void axis(int playerOneBased, int stick, int x, int y);
    static native void pointer(float x, float y, int width, int height, boolean down);
    static native void updateSurfaceSize(int width, int height);
    static native void setRate(double rate);
    static native void reset();
    static native byte[] saveState(long maxBytes);
    static native boolean loadState(byte[] state);
    static native byte[] saveSram();
    static native void pause(boolean paused);
}
