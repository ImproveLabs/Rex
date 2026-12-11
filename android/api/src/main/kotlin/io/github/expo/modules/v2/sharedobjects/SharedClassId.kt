package io.github.expo.modules.v2.sharedobjects

/** The id a shared object class is keyed by on the native side. [ExpoTypes][io.github.expo.modules.v2.ExpoTypes] gives it out. */
@JvmInline
internal value class SharedClassId(val value: Int) {
  override fun toString(): String = "SharedClassId($value)"
}
