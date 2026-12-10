package io.github.expo.modules.v2.records

import io.github.expo.modules.v2.ExpoTypes

/**
 * The [RecordCodec] the compiler plugin generated for the `@Record` class [T]. The plugin replaces the
 * call with the codec itself, so it needs no registry or index; the registry registers the codec the
 * first time it is used through it.
 */
fun <T : Record> codecFor(): RecordCodec<T> = throw IllegalStateException(
  "codecFor() was not expanded at compile time. The Expo Modules v2 Kotlin compiler plugin rewrites " +
    "this call into the codec it generated for the record; apply the `io.github.expo.modules.v2` " +
    "Gradle plugin to the project that calls it.",
)

/**
 * The [RecordCodec] of [clazz]: a registered one, or one looked up in `discoveredExpoTypes()`. See
 * [codecFor] for a class known at compile time.
 */
@Suppress("UNCHECKED_CAST")
fun <T : Record> codecFor(clazz: Class<T>): RecordCodec<T> {
  val type = ExpoTypes.recordTypeOf(clazz)
    ?: throw IllegalArgumentException(
      "${clazz.name} has no registered RecordCodec. ${io.github.expo.modules.v2.ExpoTypes.REGISTER_HINT}",
    )
  return type.codec as RecordCodec<T>
}
