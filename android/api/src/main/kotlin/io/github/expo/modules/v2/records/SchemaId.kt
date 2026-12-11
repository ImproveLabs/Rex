package io.github.expo.modules.v2.records

/** The id a record schema is keyed by on the native side. [ExpoTypes][io.github.expo.modules.v2.ExpoTypes] gives it out. */
@JvmInline
internal value class SchemaId(val value: Int) {
  override fun toString(): String = "SchemaId($value)"
}
