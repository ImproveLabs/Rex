package dev.improve.rex

import io.github.expo.kolibri.CalledFromNative

/**
 * The version of the C ABI (`rex_api`, `REX_ANDROID_ABI_VERSION` in rex_android.h) these Kotlin classes
 * were built with. librex-core reads it in JNI_OnLoad and refuses to load when it was built for
 * another version (a consumer builds librex-core from the AAR's cpp sources, so the two can drift).
 * A class of its own, with nothing to initialize, so reading it during JNI_OnLoad loads nothing else.
 */
@CalledFromNative(by = "rex/RexCore.cpp")
object RexAbi {
  @JvmField
  val VERSION: Int = 4
}
