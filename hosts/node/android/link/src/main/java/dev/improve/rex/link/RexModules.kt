package dev.improve.rex.link

import android.app.Application
import dev.improve.rex.RexAndroidContext
import dev.improve.rex.RexHost
import io.github.expo.modules.v2.discoveredExpoModules

internal object RexModules {
  fun start(application: Application, registersJs: Boolean) {
    if (RexAndroidContext.current == null) {
      RexAndroidContext.start(application, discoveredExpoModules())
    }
    if (registersJs) RexHost.loadJavaScriptBridge()
  }
}
