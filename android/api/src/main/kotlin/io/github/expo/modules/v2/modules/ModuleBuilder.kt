package io.github.expo.modules.v2.modules

import io.github.expo.modules.v2.SharedObject
import io.github.expo.modules.v2.args.Trampoline
import io.github.expo.modules.v2.sharedobjects.SharedObjectRegistry
import io.github.expo.modules.v2.types.AnyType

class ModuleBuilder {
  internal val functions = mutableListOf<ModuleFunctionDefinition>()
  internal val properties = mutableListOf<ModulePropertyDefinition>()
  internal val sharedClasses = mutableListOf<ModuleSharedClassDefinition>()
  internal val events = mutableListOf<ModuleEventDefinition>()

  /**
   * Rex: the exports only Rust calls or hears (`@RustOnly`). They are declared like the rest, so Rust binds
   * them, but JavaScript's registry leaves them out.
   */
  internal val rustOnly = HashSet<String>()

  fun function(
    jsName: String,
    vararg argTypes: AnyType,
    returns: AnyType,
    methodName: String = jsName,
    isAsync: Boolean = false,
  ) {
    require(argTypes.size <= Trampoline.MAX_ARGUMENTS) {
      "Function '$jsName' declares ${argTypes.size} arguments; at most " +
        "${Trampoline.MAX_ARGUMENTS} are supported"
    }
    requireAvailableExportName(jsName)

    functions.add(
      ModuleFunctionDefinition(
        jsName = jsName,
        methodName = methodName,
        argTypes = resolved(argTypes),
        returnType = resolved(returns),
        isAsync = isAsync,
      ),
    )
  }

  fun property(
    jsName: String,
    type: AnyType,
    mutable: Boolean = false,
    propertyName: String = jsName,
    setterType: AnyType = type,
    constant: Boolean = false,
  ) {
    requireAvailableExportName(jsName)

    properties.add(
      ModulePropertyDefinition(
        jsName = jsName,
        propertyName = propertyName,
        getterType = resolved(type),
        setterType = if (mutable) {
          resolved(setterType)
        } else {
          null
        },
        isConstant = constant,
      ),
    )
  }

  fun sharedClass(
    jsName: String,
    sharedClass: Class<out SharedObject>,
    vararg argTypes: AnyType,
    trampolineName: String,
  ) {
    require(argTypes.size <= Trampoline.MAX_ARGUMENTS) {
      "Constructor of '$jsName' declares ${argTypes.size} arguments; at most " +
        "${Trampoline.MAX_ARGUMENTS} are supported"
    }
    requireAvailableExportName(jsName)

    sharedClasses.add(
      ModuleSharedClassDefinition(
        jsName = jsName,
        classId = SharedObjectRegistry.classIdFor(sharedClass).value,
        argTypes = resolved(argTypes),
        trampolineName = trampolineName,
      ),
    )
  }

  /**
   * Declares an event JavaScript subscribes to under [jsName]. [type] is how the emitted payload
   * crosses, and must match what the owning `Event` was bound with.
   */
  fun event(jsName: String, type: AnyType) {
    requireAvailableExportName(jsName)

    events.add(ModuleEventDefinition(jsName = jsName, payloadType = resolved(type)))
  }

  /** Rex: keeps the export already declared as [jsName] from JavaScript; Rust still binds it. */
  fun rustOnly(jsName: String) {
    rustOnly.add(jsName)
  }

  /**
   * [type], its converter looked up now: a type with no bridge type fails the registration, not the
   * first time JavaScript reads the module. The lookup is cached on the type's descriptor; its codes
   * are written only when the descriptor is encoded.
   */
  private fun resolved(type: AnyType): AnyType {
    type.converter
    return type
  }

  private fun resolved(types: Array<out AnyType>): Array<out AnyType> {
    types.forEach { it.converter }
    return types
  }

  private fun requireAvailableExportName(name: String) {
    require(name !in RESERVED_EXPORT_NAMES) {
      "Export '$name' is reserved: every module and shared object carries the event emitter " +
        "members ${RESERVED_EXPORT_NAMES.joinToString()}"
    }
    require(
      functions.noneNamed(name) { it.jsName } &&
        properties.noneNamed(name) { it.jsName } &&
        sharedClasses.noneNamed(name) { it.jsName } &&
        events.noneNamed(name) { it.jsName },
    ) {
      "Export '$name' is already declared in this module or shared-object class"
    }
  }

  private inline fun <T> List<T>.noneNamed(name: String, jsName: (T) -> String): Boolean {
    for (index in indices) {
      if (jsName(this[index]) == name) {
        return false
      }
    }
    return true
  }

  companion object {
    /**
     * The members the event emitter installs on every module object and shared-object prototype.
     * MUST stay in sync with `expo-modules-v2/events/EventEmitter.cpp` and the compiler plugin's
     * `Identifiers.Literals.RESERVED_EXPORT_NAMES`.
     */
    val RESERVED_EXPORT_NAMES: Set<String> = setOf(
      "addListener",
      "removeListener",
      "removeAllListeners",
      "listenerCount",
      "emit",
    )
  }
}
