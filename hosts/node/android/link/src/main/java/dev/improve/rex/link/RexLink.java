package dev.improve.rex.link;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.os.Bundle;

/**
 * Loads the app's linked Rex Rust library and runs its {@code rex_link_start} entry point once.
 */
public final class RexLink {
  private static final String META_LIBRARY = "dev.improve.rex.link.LIBRARY";
  private static final String META_REGISTERS_JS = "dev.improve.rex.link.REGISTERS_JS";
  private static volatile boolean started = false;

  private RexLink() {}

  public static synchronized void start(Context context) {
    if (started) return;
    Context app = context.getApplicationContext();
    if (app == null) app = context;
    Bundle meta;
    try {
      ApplicationInfo info = app.getPackageManager().getApplicationInfo(
          app.getPackageName(), PackageManager.GET_META_DATA);
      meta = info.metaData;
    } catch (PackageManager.NameNotFoundException e) {
      throw new RuntimeException("RexLink: failed to read application metadata", e);
    }
    String library = meta != null ? meta.getString(META_LIBRARY) : null;
    if (library == null || library.isEmpty()) {
      throw new IllegalStateException("RexLink: missing " + META_LIBRARY + " metadata");
    }
    boolean registersJs = meta != null && readBoolean(meta, META_REGISTERS_JS);
    start(library, registersJs);
  }

  public static synchronized void start(String library, boolean registersJs) {
    if (started) return;
    if (registersJs) {
      try {
        System.loadLibrary("expo-modules-v2");
      } catch (UnsatisfiedLinkError ignored) {
        // An app without Expo's JSI bridge does not ship libexpo-modules-v2.so.
      }
    }
    System.loadLibrary(library);
    nativeStart();
    started = true;
  }

  private static boolean readBoolean(Bundle meta, String key) {
    Object value = meta.get(key);
    if (value instanceof Boolean) return (Boolean) value;
    if (value instanceof String) return Boolean.parseBoolean((String) value);
    return false;
  }

  private static native boolean nativeStart();
}
