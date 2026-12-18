package dev.improve.rexc

import io.github.expo.kolibri.CalledFromNative

/**
 * The version of the C ABI (`rexc_api`, `REXC_ANDROID_ABI_VERSION` in rexc_android.h) these Kotlin classes
 * were built with. librexc-core reads it in JNI_OnLoad and refuses to load when it was built for
 * another version (a consumer builds librexc-core from the AAR's cpp sources, so the two can drift).
 * A class of its own, with nothing to initialize, so reading it during JNI_OnLoad loads nothing else.
 */
@CalledFromNative(by = "rexc/RexcCore.cpp")
object RexcAbi {
  @JvmField
  val VERSION: Int = 5
}
