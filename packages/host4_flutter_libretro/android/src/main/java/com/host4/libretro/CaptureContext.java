// SPDX-License-Identifier: GPL-3.0-or-later
// Camera callbacks adapted from RetroArch 92514b4580 RetroActivityCamera.java.
package com.host4.libretro;

import android.Manifest;
import android.content.Context;
import android.content.ContextWrapper;
import android.content.pm.PackageManager;
import android.graphics.ImageFormat;
import android.graphics.SurfaceTexture;
import android.hardware.Camera;
import android.os.Build;
import android.util.Log;
import android.view.accessibility.AccessibilityManager;

import androidx.annotation.Keep;

import java.io.IOException;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.atomic.AtomicReference;

/** RA calls these methods on its native activity context, including the Camera2 permission gate. */
@Keep
@SuppressWarnings("deprecation")
final class CaptureContext extends ContextWrapper {
    private final Host4FlutterLibretroPlugin plugin;
    private final Set<String> requested = new HashSet<>();

    CaptureContext(Context context, Host4FlutterLibretroPlugin plugin) {
        super(context);
        this.plugin = plugin;
    }

    public boolean isScreenReaderEnabled() {
        AccessibilityManager manager = (AccessibilityManager) getSystemService(ACCESSIBILITY_SERVICE);
        return manager != null && manager.isEnabled() && manager.isTouchExplorationEnabled();
    }

    private synchronized boolean ensurePermission(String permission) {
        if (checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) return true;
        return requested.add(permission) && plugin.requestCapture(permission)
                && checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED;
    }

    public boolean ensureMicrophonePermission() {
        return ensurePermission(Manifest.permission.RECORD_AUDIO);
    }

    public boolean onCameraInit() {
        return ensurePermission(Manifest.permission.CAMERA);
    }

    private static final int RAW_BUFFERS = 3;

    private Camera mCamera;
    private long lastTimestamp = 0;
    private SurfaceTexture texture;
    private boolean previewRunning = false;

    // Keep only the newest NV21 frame until the native reader takes it.
    private final AtomicReference<byte[]> rawPending = new AtomicReference<byte[]>();
    private SurfaceTexture rawSink;
    private int rawWidth;
    private int rawHeight;
    private int rawRotation;

    public void onCameraStart() {
        if (previewRunning)
            return;

        if (mCamera == null) return;
        try {
            mCamera.startPreview();
            previewRunning = true;
        } catch (RuntimeException e) {
            onCameraFree();
        }
    }

    public void onCameraStop() {
        if (!previewRunning)
            return;

        if (mCamera != null)
            mCamera.stopPreview();
        previewRunning = false;
    }

    public void onCameraFree() {
        onCameraStop();

        if (mCamera != null) {
            mCamera.setPreviewCallbackWithBuffer(null);
            mCamera.release();
        }
        mCamera = null;
        rawPending.set(null);
        if (texture != null) texture.release();
        if (rawSink != null) rawSink.release();
        texture = rawSink = null;
        lastTimestamp = 0;
    }

    /** The legacy Camera, opened once; false when the device has none or it is in use. */
    private boolean openCamera() {
        if (mCamera != null)
            return true;
        try {
            mCamera = Camera.open();
        } catch (RuntimeException e) {
            Log.e("CaptureContext", "Camera.open: " + e.getMessage());
            mCamera = null;
        }
        if (mCamera == null)
            return false;
        try {
            Camera.CameraInfo info = new Camera.CameraInfo();
            Camera.getCameraInfo(0, info);
            rawRotation = info.orientation;
        } catch (RuntimeException e) {
            rawRotation = 0;
        }
        return true;
    }

    public boolean onCameraPoll() {
        if (!previewRunning || texture == null) return false;
        texture.updateTexImage();
        long timestamp = texture.getTimestamp();
        if (timestamp == lastTimestamp) return false;
        lastTimestamp = timestamp;
        return true;
    }

    public boolean onCameraSetTexture(int gl_texid) {
        if (!openCamera())
            return false;
        if (texture == null)
            texture = new SurfaceTexture(gl_texid);
        try {
            mCamera.setPreviewTexture(texture);
        } catch (IOException | RuntimeException e) {
            onCameraFree();
            Log.e("CaptureContext", "setPreviewTexture: " + e.getMessage());
            return false;
        }
        return true;
    }

    public boolean onCameraRawInit(int width, int height) {
        if (!openCamera())
            return false;
        try {
            Camera.Parameters p = mCamera.getParameters();
            List<Camera.Size> sizes = p.getSupportedPreviewSizes();
            Camera.Size best = null;
            long bestCost = Long.MAX_VALUE;
            for (int i = 0; sizes != null && i < sizes.size(); i++) {
                Camera.Size sz = sizes.get(i);
                long cost = (width > 0 && height > 0)
                        ? Math.abs((long)sz.width * sz.height - (long)width * height)
                        : Math.abs((long)sz.width * sz.height - 640L * 480L);
                if (best == null || cost < bestCost) {
                    best = sz;
                    bestCost = cost;
                }
            }
            if (best == null) {
                onCameraFree();
                return false;
            }
            p.setPreviewFormat(ImageFormat.NV21);
            p.setPreviewSize(best.width, best.height);
            mCamera.setParameters(p);
            rawWidth  = best.width;
            rawHeight = best.height;

            /* a preview needs a sink even when nothing draws it */
            if (rawSink == null)
                rawSink = (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
                        ? new SurfaceTexture(false) : new SurfaceTexture(0);
            mCamera.setPreviewTexture(rawSink);

            int bytes = rawWidth * rawHeight
                    + 2 * ((rawWidth + 1) / 2) * ((rawHeight + 1) / 2);
            for (int i = 0; i < RAW_BUFFERS; i++)
                mCamera.addCallbackBuffer(new byte[bytes]);
            mCamera.setPreviewCallbackWithBuffer(rawCallback);
        } catch (IOException | RuntimeException e) {
            onCameraFree();
            Log.e("CaptureContext", "raw preview: " + e.getMessage());
            return false;
        }
        return true;
    }

    private final Camera.PreviewCallback rawCallback = new Camera.PreviewCallback() {
        @Override
        public void onPreviewFrame(byte[] data, Camera camera) {
            byte[] older = rawPending.getAndSet(data);
            if (older != null)
                camera.addCallbackBuffer(older);
        }
    };

    /** The newest preview buffer, or null; its owner until {@link #onCameraRawDone}. */
    public byte[] onCameraPollRaw() {
        return rawPending.getAndSet(null);
    }

    /** A buffer from {@link #onCameraPollRaw} the native side has read. */
    public void onCameraRawDone(byte[] buf) {
        if (mCamera != null && buf != null)
            mCamera.addCallbackBuffer(buf);
    }

    public int onCameraRawWidth() {
        return rawWidth;
    }

    public int onCameraRawHeight() {
        return rawHeight;
    }

    /** Degrees the frame is to be rotated clockwise to be upright. */
    public int onCameraRawRotation() {
        return rawRotation;
    }
}
