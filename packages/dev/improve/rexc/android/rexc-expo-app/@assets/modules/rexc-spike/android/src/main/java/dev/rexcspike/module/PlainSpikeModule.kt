package dev.rexcspike.module

import expo.modules.v2.legacyAppContext
import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.Module

/**
 * An unchanged stock module beside the Rexc one. Expo creates one per React host, binds it to that
 * host's `AppExpoContext`, and `legacyAppContext` only works there.
 */
@ExpoModule("PlainSpike")
class PlainSpikeModule : Module() {
  private val serial = SpikeStats.plainConstructions.incrementAndGet()

  @JS
  fun describe(): String =
    "serial=$serial context=${if (context is io.github.expo.modules.v2.react.ReactExpoContext) "ReactExpoContext" else "other"} cache=${legacyAppContext.cacheDirectory.name}"
}
