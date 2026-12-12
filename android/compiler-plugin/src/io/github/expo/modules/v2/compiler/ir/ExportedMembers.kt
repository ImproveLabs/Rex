package io.github.expo.modules.v2.compiler.ir

import io.github.expo.modules.v2.compiler.BufferChoice
import io.github.expo.modules.v2.compiler.Identifiers
import io.github.expo.modules.v2.compiler.eventJsName
import org.jetbrains.kotlin.descriptors.Modality
import org.jetbrains.kotlin.ir.declarations.IrAnnotationContainer
import org.jetbrains.kotlin.ir.declarations.IrClass
import org.jetbrains.kotlin.ir.declarations.IrDeclarationOrigin
import org.jetbrains.kotlin.ir.declarations.IrParameterKind
import org.jetbrains.kotlin.ir.declarations.IrProperty
import org.jetbrains.kotlin.ir.declarations.IrSimpleFunction
import org.jetbrains.kotlin.ir.expressions.IrConstructorCall
import org.jetbrains.kotlin.ir.types.IrSimpleType
import org.jetbrains.kotlin.ir.types.IrType
import org.jetbrains.kotlin.ir.types.IrTypeProjection
import org.jetbrains.kotlin.ir.types.classOrNull
import org.jetbrains.kotlin.ir.util.getAnnotation
import org.jetbrains.kotlin.ir.util.hasAnnotation
import org.jetbrains.kotlin.ir.util.kotlinFqName
import org.jetbrains.kotlin.utils.addToStdlib.ifTrue

/** One `@JS` or `@Event` member of an exported class, as the builder will describe it. */
internal sealed interface Exported {
  val jsName: String
  val needsTrampoline: Boolean

  /** Rex: `@RustOnly` - declared for Rust, left out of JavaScript's registry and types. */
  val rustOnly: Boolean
}

internal class ExportedFunction(
  override val jsName: String,
  val function: IrSimpleFunction,
  val arguments: List<ValuePlan>,
  /** What JavaScript receives - for a [returnsPromise] export, what the promise resolves with. */
  val result: ValuePlan,
  /** Whether the function returns a `Promise<T>` instead of suspending to produce its `T`. */
  val returnsPromise: Boolean,
) : Exported {
  var trampolineName: String? = null

  override val rustOnly: Boolean
    get() = function.hasAnnotation(Identifiers.FqNames.RUST_ONLY_ANNOTATION)

  val isAsync: Boolean
    get() = function.isSuspend || returnsPromise

  override val needsTrampoline: Boolean
    get() = isAsync || (arguments + result).any { it.buffered || !it.passthrough }
}

internal class ExportedProperty(
  override val jsName: String,
  val property: IrProperty,
  val getterPlan: ValuePlan,
  val setterPlan: ValuePlan?,
  val isConstant: Boolean = false,
) : Exported {
  var trampolineBase: String? = null

  override val rustOnly: Boolean
    get() = property.hasAnnotation(Identifiers.FqNames.RUST_ONLY_ANNOTATION)

  override val needsTrampoline: Boolean
    get() = listOfNotNull(getterPlan, setterPlan)
      .any { it.buffered || !it.passthrough }
}

/**
 * An `@Event` property: `val onChanged = event<Change>(...)`. The payload crosses like a property
 * read, and nothing is called through the bridge, so no trampoline; the binder wraps the
 * initializer instead.
 */
internal class ExportedEvent(
  override val jsName: String,
  val property: IrProperty,
  val payload: ValuePlan,
) : Exported {
  override val rustOnly: Boolean
    get() = property.hasAnnotation(Identifiers.FqNames.RUST_ONLY_ANNOTATION)

  override val needsTrampoline: Boolean
    get() = false
}

/** The `@BufferMode(value)` this declaration carries, or `AUTO` when it carries none. */
internal fun IrAnnotationContainer.ownBufferChoice(): BufferChoice =
  getAnnotation(Identifiers.FqNames.BUFFER_MODE_ANNOTATION)
    .bufferChoice(Identifiers.Names.ARG_VALUE)

/**
 * Reads the `@JS` members off a class and settles how each of their values crosses the bridge.
 *
 * A module and a shared object declare members the same way, so both ask this the same question.
 */
internal class ExportedMembers(private val policy: TransportPolicy) {
  fun of(exportedClass: IrClass): List<Exported> {
    val classChoice = exportedClass.ownBufferChoice()
    return exportedClass
      .declarations
      .mapNotNull { declaration ->
        when (declaration) {
          is IrSimpleFunction ->
            // An accessor carries its property's annotation; the property is the export, not the pair.
            if (declaration.correspondingPropertySymbol != null) {
              null
            } else {
              (declaration.getAnnotation(Identifiers.FqNames.JS_ANNOTATION) ?: declaration.getAnnotation(Identifiers.FqNames.REX_ANNOTATION))?.let { annotation ->
                function(declaration, annotation, classChoice)
              }
            }

          is IrProperty ->
            declaration.getAnnotation(Identifiers.FqNames.EVENT_ANNOTATION)?.let { annotation ->
              event(declaration, annotation, classChoice)
            } ?: (declaration.getAnnotation(Identifiers.FqNames.JS_ANNOTATION) ?: declaration.getAnnotation(Identifiers.FqNames.REX_ANNOTATION))?.let { annotation ->
              property(declaration, annotation, classChoice)
            }

          else -> null
        }
      }
  }

  private fun function(
    function: IrSimpleFunction,
    annotation: IrConstructorCall,
    classChoice: BufferChoice,
  ): ExportedFunction {
    val bufferMode = function.getAnnotation(Identifiers.FqNames.BUFFER_MODE_ANNOTATION)
    val memberChoice = bufferMode
      .bufferChoice(Identifiers.Names.ARG_VALUE)
      .orElse(classChoice)

    val returnChoice = bufferMode
      .bufferChoice(Identifiers.Names.ARG_RETURNS)
      .orElse(memberChoice)

    val arguments = function.parameters
      .filter { it.kind == IrParameterKind.Regular }
      .map { parameter ->
        policy.plan(
          parameter.type,
          parameter.ownBufferChoice().orElse(memberChoice),
          Crossing.INBOUND,
        )
      }

    val promised = function.returnType.promisedType()
    return ExportedFunction(
      jsName = annotation
        .stringArgument(Identifiers.Names.ARG_NAME)
        ?.takeIf { it.isNotEmpty() }
        ?: function.name.asString(),
      function = function,
      arguments = arguments,
      result = policy.plan(promised ?: function.returnType, returnChoice, Crossing.RESULT),
      returnsPromise = promised != null,
    )
  }

  /** The `T` of a `Promise<T>`, or null when this is not a promise. */
  private fun IrType.promisedType(): IrType? {
    if (classOrNull?.owner?.kotlinFqName != Identifiers.FqNames.PROMISE) {
      return null
    }
    return ((this as? IrSimpleType)?.arguments?.singleOrNull() as? IrTypeProjection)?.type
      ?: error("@JS: $this names no type to resolve with - the frontend should have rejected it")
  }

  private fun event(
    property: IrProperty,
    annotation: IrConstructorCall,
    classChoice: BufferChoice,
  ): ExportedEvent {
    val eventType = property.getter?.returnType as? IrSimpleType
      ?: error("@Event: ${property.name} has no getter")
    val payloadType = (eventType.arguments.singleOrNull() as? IrTypeProjection)?.type
      ?: error("@Event: ${property.name} is not an Event<T> - the frontend should have rejected it")

    val choice = property
      .getAnnotation(Identifiers.FqNames.BUFFER_MODE_ANNOTATION)
      .bufferChoice(Identifiers.Names.ARG_VALUE)
      .orElse(classChoice)

    return ExportedEvent(
      jsName = annotation
        .stringArgument(Identifiers.Names.ARG_NAME)
        ?.takeIf { it.isNotEmpty() }
        ?: eventJsName(property.name.asString()),
      property = property,
      payload = policy.plan(payloadType, choice, Crossing.RESULT),
    )
  }

  private fun property(
    property: IrProperty,
    annotation: IrConstructorCall,
    classChoice: BufferChoice,
  ): ExportedProperty {
    val getter = property.getter
      ?: error("@JS: ${"${property.name} has no getter"}")

    val bufferMode = property.getAnnotation(Identifiers.FqNames.BUFFER_MODE_ANNOTATION)
    val choice = bufferMode
      .bufferChoice(Identifiers.Names.ARG_VALUE)
      .orElse(classChoice)

    val returnChoice = bufferMode
      .bufferChoice(Identifiers.Names.ARG_RETURNS)
      .orElse(choice)

    val type = getter.returnType

    return ExportedProperty(
      jsName = annotation
        .stringArgument(Identifiers.Names.ARG_NAME)
        ?.takeIf { it.isNotEmpty() }
        ?: property.name.asString(),
      property = property,
      getterPlan = policy.plan(type, returnChoice, Crossing.RESULT),
      setterPlan = property.isVar.ifTrue { policy.plan(type, choice, Crossing.INBOUND) },
      isConstant = property.hasAnnotation(Identifiers.FqNames.CONSTANT_ANNOTATION) ||
        holdsFixedValue(property),
    )
  }

  private fun holdsFixedValue(property: IrProperty): Boolean {
    val getter = property.getter
      ?: return false

    return !property.isVar &&
      !property.isLateinit &&
      !property.isDelegated &&
      property.backingField != null &&
      getter.origin == IrDeclarationOrigin.DEFAULT_PROPERTY_ACCESSOR &&
      property.modality == Modality.FINAL &&
      policy.kindOf(getter.returnType) in FIXED_VALUE_KINDS
  }

  private companion object {
    val FIXED_VALUE_KINDS = setOf(
      ValueKind.UNBOXED_SCALAR,
      ValueKind.BOXED_SCALAR,
      ValueKind.STRING,
      ValueKind.ENUM,
      ValueKind.INT_ENUM,
      ValueKind.CONVERTED_TO_DOUBLE,
      ValueKind.CONVERTED_TO_STRING,
    )
  }
}
