/*
MIT License

Copyright (c) 2021 & onwards Hitesh Kumar Saini <saini123hitesh@gmail.com>

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*/
package com.alexmercerind.media_kit_video;

import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.PorterDuff;
import android.graphics.SurfaceTexture;
import android.os.Handler;
import android.os.Looper;
import android.view.Surface;
import java.lang.reflect.Method;
import java.util.Collections;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicBoolean;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.view.TextureRegistry;

/** Flutter owns new-frame notification. Observe consumption without replacing its listener. */
public class VideoOutput {
    private static final ConcurrentHashMap<Long, FrameTexture> textures = new ConcurrentHashMap<>();

    // Flutter keeps its listener, handler and repaint scheduling. Track which
    // notification was actually latched, even on drivers with no timestamp.
    private static final class FrameTexture extends SurfaceTexture {
        private volatile long available;
        private volatile long consumed;
        private long lastTimestamp, latchedSequence;
        private boolean timestampMoved;

        FrameTexture() { super(0); }

        @Override
        public void setOnFrameAvailableListener(OnFrameAvailableListener listener, Handler handler) {
            super.setOnFrameAvailableListener(listener == null ? null : texture -> {
                available++;
                listener.onFrameAvailable(texture);
            }, handler);
        }

        @Override
        public void updateTexImage() {
            final long frame = available;
            super.updateTexImage();
            consumed = frame;
        }

        synchronized long progress() {
            final long frame = consumed;
            long timestamp;
            try {
                timestamp = getTimestamp();
            } catch (IllegalStateException released) {
                timestamp = 0;
            }
            if (timestamp <= 0 || timestamp != lastTimestamp) {
                timestampMoved = timestamp > 0 && lastTimestamp > 0;
                lastTimestamp = timestamp;
                latchedSequence = frame;
            }
            final long shown = timestampMoved ? latchedSequence : frame;
            return (shown << 1) | (available != shown ? 1 : 0);
        }
    }
    private final Object lock = new Object();
    private final TextureRegistry.SurfaceTextureEntry surfaceTextureEntry;
    private final Method newGlobalObjectRef;
    private final Method deleteGlobalObjectRef;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final long handle;
    private boolean disposed;
    public final long id;
    public long wid;
    private Surface surface;

    VideoOutput(long handle, MethodChannel channel, TextureRegistry registry) {
        this.handle = handle;
        try {
            Class<?> helper = Class.forName("com.alexmercerind.mediakitandroidhelper.MediaKitAndroidHelper");
            newGlobalObjectRef = helper.getDeclaredMethod("newGlobalObjectRef", Object.class);
            deleteGlobalObjectRef = helper.getDeclaredMethod("deleteGlobalObjectRef", long.class);
            newGlobalObjectRef.setAccessible(true);
            deleteGlobalObjectRef.setAccessible(true);
        } catch (ReflectiveOperationException e) {
            throw new IllegalStateException("Missing media_kit Android surface helper", e);
        }
        FrameTexture texture = new FrameTexture();
        surfaceTextureEntry = registry.registerSurfaceTexture(texture);
        id = surfaceTextureEntry.id();
        textures.put(handle, texture);
        AtomicBoolean first = new AtomicBoolean(true);
        surfaceTextureEntry.setOnFrameConsumedListener(() -> {
            if (first.getAndSet(false)) {
                main.post(() -> {
                    if (disposed) return;
                    surfaceTextureEntry.setOnFrameConsumedListener(null);
                    channel.invokeMethod("VideoOutput.WaitUntilFirstFrameRenderedNotify",
                            Collections.singletonMap("handle", handle));
                });
            }
        });
    }

    /** Low bit means a producer notification is still waiting for Flutter. */
    public static long frameProgress(long handle) {
        FrameTexture texture = textures.get(handle);
        return texture == null ? -1 : texture.progress();
    }

    public void dispose() {
        disposed = true;
        textures.remove(handle, surfaceTextureEntry.surfaceTexture());
        surfaceTextureEntry.setOnFrameConsumedListener(null);
        surfaceTextureEntry.release();
        if (surface != null) surface.release();
        // mpv may still reference the last window briefly after unloading.
        final long oldWid = wid;
        if (oldWid != 0) main.postDelayed(() -> {
            try {
                deleteGlobalObjectRef.invoke(null, oldWid);
            } catch (ReflectiveOperationException e) {
                android.util.Log.w("media_kit", "Could not release video surface reference", e);
            }
        }, 5000);
    }

    public long createSurface() {
        synchronized (lock) {
            // Delete previous android.view.Surface & object reference.
            try {
                if (surface != null) {
                    clearSurface();
                    surface.release();
                    surface = null;
                }
                if (wid != 0) {
                    deleteGlobalObjectRef.invoke(null, wid);
                    wid = 0;
                }
            } catch (Throwable e) {
                e.printStackTrace();
            }
            // Create new android.view.Surface & object reference.
            try {
                surface = new Surface(surfaceTextureEntry.surfaceTexture());
                wid = (long) newGlobalObjectRef.invoke(null, surface);
            } catch (Throwable e) {
                e.printStackTrace();
            }
            return wid;
        }
    }

    public void setSurfaceTextureSize(int width, int height) {
        try {
            surfaceTextureEntry.surfaceTexture().setDefaultBufferSize(width, height);
        } catch (Throwable e) {
            e.printStackTrace();
        }
    }

    private void clearSurface() {
        try {
            final Canvas canvas = surface.lockCanvas(null);
            canvas.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR);
            surface.unlockCanvasAndPost(canvas);
        } catch (Throwable e) {
            e.printStackTrace();
        }
    }
}
