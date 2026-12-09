package io.github.expo.modules.v2.unions

import io.github.expo.modules.v2.cache.Cache
import io.github.expo.modules.v2.ExpoTypes

/**
 * Finds the [UnionCodec] of a union class. Native code never asks: a union's type codes spell out
 * its variants wherever it is used.
 */
object UnionRegistry {
  private val byClass = Cache<Class<*>, UnionType<*>>()

  fun register(codec: UnionCodec<*>) {
    requireNotNull(codec.unionClass) {
      "${codec.javaClass.name} ran `UnionRegistry.register(this)` before `unionClass` was " +
        "initialized - declare `override val unionClass` above the `init` block"
    }
    registerCodec(codec)
  }

  /**
   * The registered [UnionType] for [clazz], or `null` when the class is not a union.
   *
   * Nothing registers itself: on a miss, the codec is looked up by class name in the indexes
   * registered with [ExpoTypes] - `discoveredExpoTypes()` - and registered now. The [Union] guard
   * keeps every other class off that path.
   */
  internal fun typeFor(clazz: Class<*>): UnionType<*>? =
    byClass.get(clazz) ?: lookUp(clazz)

  private fun lookUp(clazz: Class<*>): UnionType<*>? {
    if (!Union::class.java.isAssignableFrom(clazz)) {
      return null
    }
    return ExpoTypes.unionCodecOf(clazz)?.let { registerIfAbsent(it) }
  }

  /** Registers [codec] unless it already is - a lookup that races another one. */
  @Synchronized
  private fun <T : Any> registerIfAbsent(codec: UnionCodec<T>): UnionType<T> {
    byClass.get(codec.unionClass)?.let { existing ->
      require(existing.codec === codec) {
        "Class ${codec.unionClass.name} is already registered with a different UnionCodec"
      }
      @Suppress("UNCHECKED_CAST")
      return existing as UnionType<T>
    }
    return registerCodec(codec)
  }

  @Synchronized
  private fun <T : Any> registerCodec(codec: UnionCodec<T>): UnionType<T> {
    byClass.get(codec.unionClass)?.let { existing ->
      require(existing.codec === codec) {
        "Class ${codec.unionClass.name} is already registered with a different UnionCodec"
      }
      error("Codec has been registered before")
    }

    return UnionType(codec).also { type ->
      byClass.put(codec.unionClass, type)
    }
  }
}
