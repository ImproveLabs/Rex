package io.github.expo.modules.v2

import io.github.expo.modules.v2.records.RecordCodec
import io.github.expo.modules.v2.sharedobjects.SharedObjectDefinition
import io.github.expo.modules.v2.unions.UnionCodec
import io.github.expo.modules.v2.views.GeneratedViewPropsDecoder
import java.util.concurrent.CopyOnWriteArrayList

/**
 * The generated descriptions of `@ExpoSharedObject`, `@Record`, `@Union` and `@ViewProps` classes - a
 * [SharedObjectDefinition], a [RecordCodec], a [UnionCodec] or a [GeneratedViewPropsDecoder] - looked up by JVM class name only when
 * a registry first needs one. Creating or registering an index loads none of the classes it names.
 *
 * The compiler plugin generates one per compilation, an object in `io.github.expo.modules.v2.hints`
 * whose [find] asks a lookup function in each source file - a `when` over that file's classes, so it
 * reaches private ones too. `discoveredExpoTypes()` combines the compilations on the classpath with
 * the one calling it.
 */
abstract class ExpoTypeIndex {
  abstract fun find(className: String): Any?

  /** The definition of the shared object class named [className]. */
  fun sharedObjectDefinitionOf(className: String): SharedObjectDefinition? = find(className) as? SharedObjectDefinition

  /** The codec of the record class named [className]. */
  fun recordCodecOf(className: String): RecordCodec<*>? = find(className) as? RecordCodec<*>

  /** The codec of the union class named [className]. */
  fun unionCodecOf(className: String): UnionCodec<*>? = find(className) as? UnionCodec<*>

  /** The decoder of the `@ViewProps` class named [className]. */
  fun viewPropsDecoderOf(className: String): GeneratedViewPropsDecoder<*>? =
    find(className) as? GeneratedViewPropsDecoder<*>

  companion object {
    /** An index of no classes. */
    val EMPTY: ExpoTypeIndex = CombinedExpoTypeIndex(emptyList())
  }
}

/** The classes of every one of [indexes], asked in order. What `discoveredExpoTypes()` builds. */
class CombinedExpoTypeIndex(private val indexes: List<ExpoTypeIndex>) : ExpoTypeIndex() {
  override fun find(className: String): Any? = indexes.firstNotNullOfOrNull { it.find(className) }
}

/**
 * Where the registries look for a shared object, record, union or view props class they do not know yet. A host
 * registers `discoveredExpoTypes()` here at startup; nothing in it is loaded until a class is needed.
 */
object ExpoTypes {
  private val indexes = CopyOnWriteArrayList<ExpoTypeIndex>()

  /** Adds [index] to where the registries look. Registering the same index again does nothing. */
  fun register(index: ExpoTypeIndex) {
    indexes.addIfAbsent(index)
  }

  internal fun sharedObjectDefinitionOf(sharedClass: Class<*>): SharedObjectDefinition? =
    indexes.firstNotNullOfOrNull { index ->
      index.sharedObjectDefinitionOf(sharedClass.name)?.takeIf { it.sharedClass == sharedClass }
    }

  internal fun recordCodecOf(recordClass: Class<*>): RecordCodec<*>? =
    indexes.firstNotNullOfOrNull { index ->
      index.recordCodecOf(recordClass.name)?.takeIf { it.recordClass == recordClass }
    }

  internal fun unionCodecOf(unionClass: Class<*>): UnionCodec<*>? =
    indexes.firstNotNullOfOrNull { index ->
      index.unionCodecOf(unionClass.name)?.takeIf { it.unionClass == unionClass }
    }

  internal fun viewPropsDecoderOf(propsClass: Class<*>): GeneratedViewPropsDecoder<*>? =
    indexes.firstNotNullOfOrNull { index ->
      index.viewPropsDecoderOf(propsClass.name)?.takeIf { it.propsClass == propsClass }
    }

  /** The hint every "not registered" message ends with. */
  internal const val REGISTER_HINT =
    "Register discoveredExpoTypes() at startup - ExpoTypes.register(index) - from the compilation " +
      "that sees every annotated class"
}
