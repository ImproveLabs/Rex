package dev.improve.rexc.link;

import android.app.Application;
import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.os.Bundle;

/**
 * Loads the app's linked Rexc Rust library and runs its {@code rexc_link_start} entry point once.
 */
public final class RexcLink {
  private static final String META_LIBRARY = "dev.improve.rexc.link.LIBRARY";
  private static final String META_REGISTERS_JS = "dev.improve.rexc.link.REGISTERS_JS";
  private static volatile boolean started = false;

  private RexcLink() {}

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
      throw new RuntimeException("RexcLink: failed to read application metadata", e);
    }
    String library = meta != null ? meta.getString(META_LIBRARY) : null;
    if (library == null || library.isEmpty()) {
      throw new IllegalStateException("RexcLink: missing " + META_LIBRARY + " metadata");
    }
    boolean registersJs = meta != null && readBoolean(meta, META_REGISTERS_JS);
    RexcModules.INSTANCE.start((Application) app, registersJs);
    System.loadLibrary(library);
    if (!nativeStart()) throw new IllegalStateException("RexcLink: Rust module registration failed");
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
