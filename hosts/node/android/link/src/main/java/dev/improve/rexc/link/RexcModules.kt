package dev.improve.rexc.link

import android.app.Application
import dev.improve.rexc.RexcAndroidContext
import dev.improve.rexc.RexcHost
import io.github.expo.modules.v2.discoveredExpoModules

internal object RexcModules {
  fun start(application: Application, registersJs: Boolean) {
    if (RexcAndroidContext.current == null) {
      RexcAndroidContext.start(application, discoveredExpoModules())
    }
    if (registersJs) RexcHost.loadJavaScriptBridge()
  }
}
