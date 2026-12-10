package io.github.expo.modules.v2.sharedobjects

import io.github.expo.modules.v2.SharedObject
import io.github.expo.modules.v2.SharedRef
import io.github.expo.modules.v2.converters.stringConverter
import io.github.expo.modules.v2.modules.ModuleBuilder
import io.github.expo.modules.v2.types.AnyType
import io.github.expo.modules.v2.types.TypeDescriptor

/**
 * A shared object class JavaScript has needed: its [definition], and the [id] it got then. The id is
 * the class's key on the native side. [ExpoTypes][io.github.expo.modules.v2.ExpoTypes] makes one the
 * first time it is asked about the class.
 */
internal class SharedClass(
  val id: SharedClassId,
  val definition: SharedObjectDefinition,
) {
  val sharedClass: Class<out SharedObject> get() = definition.sharedClass

  val jsName: String get() = definition.jsName

  /**
   * The class's exports, described when JavaScript first needs them. Any shared class they name is
   * looked up then, so describing can ask for any id.
   */
  // TODO(@lukmccall): use immutable structure instead of ModuleBuilder
  val exports: ModuleBuilder by lazy {
    ModuleBuilder().also(definition::define).alsoDeclaringRefType(sharedClass)
  }

  private fun ModuleBuilder.alsoDeclaringRefType(
    sharedClass: Class<out SharedObject>,
  ): ModuleBuilder = apply {
    // TODO(@lukmccall): Remove this check
    if (SharedRef::class.java.isAssignableFrom(sharedClass)) {
      property(
        "nativeRefType",
        AnyType(TypeDescriptor.Simple(String::class.java, false, stringConverter(false)))
      )
    }
  }
}
