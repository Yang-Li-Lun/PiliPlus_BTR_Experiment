"""Exercise both pinned Android VideoOutput implementations against the same frame events on a JVM."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile
from urllib.parse import unquote, urlparse

root = Path(__file__).resolve().parents[2]
pkg = "com.alexmercerind.media_kit_video"
stubs = {
    "android.util.Log": "public class Log { public static int i(String t,String m){return 0;} public static int w(String t,String m, Throwable e){return 0;} }",
    "android.os.Build": "public class Build { public static class VERSION {public static int SDK_INT=35;} public static class VERSION_CODES {public static int LOLLIPOP=21;} }",
    "android.os.Handler": """public class Handler {
        public Handler() {} public Handler(Looper l) {}
        public boolean post(Runnable r){r.run(); return true;}
        public boolean postDelayed(Runnable r,long ms){r.run(); return true;}
    }""",
    "android.os.Looper": "public class Looper { public static Looper getMainLooper(){return null;} }",
    "android.view.View": "public class View {}",
    "android.graphics.SurfaceTexture": """public class SurfaceTexture {
        public SurfaceTexture() {} public SurfaceTexture(int texName) {}
        public interface OnFrameAvailableListener { void onFrameAvailable(SurfaceTexture t); }
        OnFrameAvailableListener listener; long incoming, latched;
        public void setOnFrameAvailableListener(OnFrameAvailableListener l){listener=l;}
        public void setOnFrameAvailableListener(OnFrameAvailableListener l, android.os.Handler h){listener=l;}
        public void post(long timestamp){incoming=timestamp; listener.onFrameAvailable(this);}
        public long getTimestamp(){return latched;}
        public void updateTexImage(){latched=incoming;}
        public void attachToGLContext(int id){} public void detachFromGLContext(){}
        public void getTransformMatrix(float[] m){} public void release(){}
        public void setDefaultBufferSize(int w,int h){}
    }""",
    "io.flutter.view.TextureRegistry": """public interface TextureRegistry {
        interface OnFrameConsumedListener {void onFrameConsumed();}
        interface SurfaceTextureEntry {
            long id(); android.graphics.SurfaceTexture surfaceTexture();
            void setOnFrameConsumedListener(OnFrameConsumedListener l); void release();
        }
        SurfaceTextureEntry createSurfaceTexture();
        SurfaceTextureEntry registerSurfaceTexture(android.graphics.SurfaceTexture texture);
    }""",
    "io.flutter.plugin.common.MethodChannel": """public class MethodChannel {
        public int first;
        public void invokeMethod(String m,Object args) {
            if(!m.equals("VideoOutput.WaitUntilFirstFrameRenderedNotify") ||
                !Long.valueOf(17).equals(((java.util.Map<?,?>)args).get("handle"))) throw new AssertionError(m);
            first++;
        }
    }""",
    "io.flutter.embedding.android.FlutterActivity": "public class FlutterActivity {public static final int FLUTTER_VIEW_ID=1;}",
    "io.flutter.embedding.android.FlutterFragmentActivity": "public class FlutterFragmentActivity {public static final int FRAGMENT_CONTAINER_ID=2;}",
    "io.flutter.embedding.android.FlutterView": """public class FlutterView extends android.view.View {
        public io.flutter.embedding.engine.FlutterEngine engine = new io.flutter.embedding.engine.FlutterEngine();
        public io.flutter.embedding.engine.FlutterEngine getAttachedFlutterEngine(){return engine;}
    }""",
    "io.flutter.embedding.engine.FlutterEngine": "public class FlutterEngine { private FlutterJNI flutterJNI = new FlutterJNI(); }",
    "io.flutter.embedding.engine.FlutterJNI": """public class FlutterJNI {
        public static Runnable paint;
        public void markTextureFrameAvailable(long id){paint.run();}
    }""",
    "com.alexmercerind.mediakitandroidhelper.MediaKitAndroidHelper": """public class MediaKitAndroidHelper {
        public static long newGlobalObjectRef(Object o){return 1;}
        public static void deleteGlobalObjectRef(long x){}
    }""",
    pkg + ".MediaKitVideoPlugin": """public class MediaKitVideoPlugin {
        public static final MediaKitVideoPlugin activity = new MediaKitVideoPlugin();
        public final io.flutter.embedding.android.FlutterView view = new io.flutter.embedding.android.FlutterView();
        public <T extends android.view.View> T findViewById(int id){return (T)view;}
    }""",
    pkg + ".FrameTest": """import android.graphics.SurfaceTexture;
        import io.flutter.embedding.engine.FlutterJNI;
        import io.flutter.embedding.engine.renderer.SurfaceTextureWrapper;
        import io.flutter.plugin.common.MethodChannel;
        import io.flutter.view.TextureRegistry;
        public class FrameTest implements TextureRegistry, TextureRegistry.SurfaceTextureEntry {
            SurfaceTexture texture = new SurfaceTexture();
            OnFrameConsumedListener consumed;
            SurfaceTextureWrapper wrapper;
            boolean withhold;
            public SurfaceTextureEntry createSurfaceTexture(){
                return registerSurfaceTexture(texture);
            }
            public SurfaceTextureEntry registerSurfaceTexture(SurfaceTexture t){
                texture = t;
                wrapper = new SurfaceTextureWrapper(t, () -> {
                    if(consumed != null) consumed.onFrameConsumed();
                });
                texture.setOnFrameAvailableListener(frame -> {
                    wrapper.markDirty(); if(!withhold) wrapper.updateTexImage();
                }, new android.os.Handler());
                return this;
            }
            public long id(){return 42;} public void release(){wrapper.release();}
            public SurfaceTexture surfaceTexture(){return texture;}
            public void setOnFrameConsumedListener(OnFrameConsumedListener l){consumed=l;}
            public static void main(String[] args) throws Exception {
                FrameTest r = new FrameTest();
                FlutterJNI.paint = () -> r.wrapper.updateTexImage();
                MethodChannel ch = new MethodChannel();
                VideoOutput out = new VideoOutput(17, ch, r);
                r.texture.post(100);
                if(r.texture.getTimestamp()!=100 || ch.first!=1) throw new AssertionError("first frame");
                // Keep the registry alive. The Activity's view temporarily cannot supply its engine.
                MediaKitVideoPlugin.activity.view.engine = null;
                r.texture.post(200);
                long actual = r.texture.getTimestamp();
                if(args[0].equals("baseline")){
                    if(actual!=100) throw new AssertionError("baseline did not reproduce");
                    System.out.println("BASELINE: submitted=200 latched=100 after activity lookup loss");
                    return;
                }
                for(int i=3;i<=10000;i++) r.texture.post(i*100L);
                var sample = VideoOutput.class.getMethod("frameProgress",long.class);
                if(actual!=200 || (long)sample.invoke(null,17)!=20000 || ch.first!=1)
                    throw new AssertionError("dropped frame or duplicate first notification");
                r.withhold = true;
                r.texture.post(0);
                if((long)sample.invoke(null,17)!=20001) throw new AssertionError("pending display");
                r.wrapper.updateTexImage();
                if((long)sample.invoke(null,17)!=20002) throw new AssertionError("zero timestamp");
                r.texture.post(0);
                r.wrapper.updateTexImage();
                if((long)sample.invoke(null,17)!=20004) throw new AssertionError("repeated timestamp");
                r.withhold = false;
                r.texture.post(300); sample.invoke(null,17);
                r.texture.post(400);
                long moving = (long)sample.invoke(null,17);
                r.texture.post(400);
                if((long)sample.invoke(null,17)!=(moving | 1)) throw new AssertionError("stale latched timestamp");
                r.texture.post(500);
                if((long)sample.invoke(null,17)<=moving || ((long)sample.invoke(null,17)&1)!=0)
                    throw new AssertionError("unconsumed frame not cleared");
                out.dispose();
                if((long)sample.invoke(null,17)!=-1) throw new AssertionError("stale texture");
                System.out.println("PASS: 10000 frames, VFR idle, pending consumption, zero and repeated timestamps, release");
            }
        }""",
}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--java-home", type=Path, required=True)
    parser.add_argument("--android-jar", type=Path, required=True)
    args = parser.parse_args()
    packages = json.loads((root / ".dart_tool/package_config.json").read_text())["packages"]
    uri = next(p["rootUri"] for p in packages if p["name"] == "media_kit_video")
    plugin = Path(unquote(urlparse(uri).path).lstrip("/") if os.name == "nt" else unquote(urlparse(uri).path))
    engine = root / ".toolchain/flutter/engine/src/flutter/shell/platform/android/io/flutter/embedding/engine/renderer"
    java_file = Path(*pkg.split(".")) / "VideoOutput.java"
    implementations = [
        ("baseline", plugin / "android/src/main/java" / java_file),
        ("candidate", root / "android/media-kit-video" / java_file),
    ]
    with tempfile.TemporaryDirectory(dir=root / ".dart_tool", prefix="frame-test-") as tmp:
        temp = Path(tmp)
        sources = [engine / "SurfaceTextureWrapper.java"]
        for annotation in ("Keep", "NonNull", "Nullable"):
            stubs["androidx.annotation." + annotation] = "public @interface " + annotation + " {}"
        for name, body in stubs.items():
            path = temp / (name.split(".")[-1] + ".java")
            path.write_text("package " + name.rsplit(".", 1)[0] + ";\n" + body)
            sources.append(path)
        for label, output in implementations:
            classes = temp / label
            classes.mkdir()
            subprocess.run([args.java_home / "bin/javac", "-classpath", args.android_jar,
                            "-d", classes, *sources, output], check=True)
            subprocess.run([args.java_home / "bin/java", "-cp", os.pathsep.join(map(str, (classes, args.android_jar))),
                            pkg + ".FrameTest", label], check=True)

if __name__ == "__main__":
    main()
