package io.github.expo.modules.v2.compiler.ir

import io.github.expo.modules.v2.compiler.BufferChoice
import io.github.expo.modules.v2.compiler.Identifiers
import io.github.expo.modules.v2.compiler.eventJsName
import org.jetbrains.kotlin.descriptors.Modality
import org.jetbrains.kotlin.ir.declarations.IrAnnotationContainer
import org.jetbrains.kotlin.ir.declarations.IrClass
import org.jetbrains.kotlin.ir.declarations.IrDeclarationOrigin
import org.jetbrains.kotlin.ir.declarations.IrOverridableDeclaration
import org.jetbrains.kotlin.ir.declarations.IrParameterKind
import org.jetbrains.kotlin.ir.declarations.IrProperty
import org.jetbrains.kotlin.ir.declarations.IrSimpleFunction
import org.jetbrains.kotlin.ir.expressions.IrConst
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

  /** Rex: `@RustOnly` (or a `rustOnly` Spec) - declared for Rust, left out of JavaScript's registry and types. */
  val rustOnly: Boolean

  /** Rex: declared by the module's generated Spec, so Rust binds it too. */
  val rex: Boolean
}

internal class ExportedFunction(
  override val jsName: String,
  /** What the bridge calls: the member itself, or for a Spec member the implementing class's override. */
  val function: IrSimpleFunction,
  val arguments: List<ValuePlan>,
  /** What JavaScript receives - for a [returnsPromise] export, what the promise resolves with. */
  val result: ValuePlan,
  /** Whether the function returns a `Promise<T>` instead of suspending to produce its `T`. */
  val returnsPromise: Boolean,
  /** Rex: the Spec member [function] implements, which carries the declaration's annotations; null for `@JS`. */
  val spec: IrSimpleFunction? = null,
  override val rustOnly: Boolean = false,
) : Exported {
  var trampolineName: String? = null

  override val rex: Boolean
    get() = spec != null

  val isAsync: Boolean
    get() = function.isSuspend || returnsPromise

  override val needsTrampoline: Boolean
    get() = isAsync || (arguments + result).any { it.buffered || !it.passthrough }
}

internal class ExportedProperty(
  override val jsName: String,
  /** What the bridge calls: the property itself, or for a Spec member the implementing class's override. */
  val property: IrProperty,
  val getterPlan: ValuePlan,
  val setterPlan: ValuePlan?,
  val isConstant: Boolean = false,
  /** Rex: the Spec property [property] implements; null for `@JS`. */
  val spec: IrProperty? = null,
  override val rustOnly: Boolean = false,
) : Exported {
  var trampolineBase: String? = null

  override val rex: Boolean
    get() = spec != null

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
  /** The `@Event` property: for a Rex module, the Spec's, which binds it. */
  val property: IrProperty,
  val payload: ValuePlan,
  override val rex: Boolean = false,
  override val rustOnly: Boolean = false,
) : Exported {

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
  /**
   * Everything [exportedClass] exports: for a Rex module, first what its generated Spec declares (in the Spec's
   * order, which is the order its events are bound in), each bound to the override that implements it; then the
   * class's own `@JS` members and events.
   */
  fun of(exportedClass: IrClass): List<Exported> {
    val fromSpec = exportedClass.rexSpec()?.let { spec -> specMembers(spec, exportedClass) }.orEmpty()
    return fromSpec + own(exportedClass)
  }

  /** The events a generated Spec declares, which the Spec binds itself, as their owner. */
  fun specEvents(spec: IrClass): List<ExportedEvent> {
    val rustOnlyModule = spec.isRsSpec()
    return spec.declarations.filterIsInstance<IrProperty>().mapNotNull { declaration ->
      declaration.getAnnotation(Identifiers.FqNames.EVENT_ANNOTATION)?.let { annotation ->
        event(declaration, annotation, BufferChoice.AUTO, rex = true, rustOnlyModule)
      }
    }
  }

  private fun own(exportedClass: IrClass): List<Exported> {
    val classChoice = exportedClass.ownBufferChoice()
    return exportedClass
      .declarations
      // What a class inherits (a Spec's events, among them) is described where it is declared.
      .filterNot { it is IrOverridableDeclaration<*> && it.isFakeOverride }
      .mapNotNull { declaration ->
        when (declaration) {
          is IrSimpleFunction ->
            // An accessor carries its property's annotation; the property is the export, not the pair.
            if (declaration.correspondingPropertySymbol != null) {
              null
            } else {
              declaration.getAnnotation(Identifiers.FqNames.JS_ANNOTATION)?.let { annotation ->
                function(declaration, annotation, classChoice)
              }
            }

          is IrProperty ->
            declaration.getAnnotation(Identifiers.FqNames.EVENT_ANNOTATION)?.let { annotation ->
              event(declaration, annotation, classChoice)
            } ?: declaration.getAnnotation(Identifiers.FqNames.JS_ANNOTATION)?.let { annotation ->
              property(declaration, annotation, classChoice)
            }

          else -> null
        }
      }
  }

  /**
   * Rex: the members [spec] declares, each resolved to the override in [implementation] that implements it. Kotlin
   * does not copy annotations onto overrides, so the Spec member carries the binding and the override is what is
   * called. A Spec carries no `@BufferMode`: transport is the declaration's (REX.md 10.2).
   */
  private fun specMembers(spec: IrClass, implementation: IrClass): List<Exported> {
    val rustOnlyModule = spec.isRsSpec()
    return spec.declarations.mapNotNull { declaration ->
      when (declaration) {
        is IrSimpleFunction -> {
          if (declaration.correspondingPropertySymbol != null) {
            return@mapNotNull null
          }
          val isRs = declaration.hasAnnotation(Identifiers.FqNames.RS_ANNOTATION)
          val isRex = declaration.hasAnnotation(Identifiers.FqNames.REX_ANNOTATION)
          val isJs = declaration.hasAnnotation(Identifiers.FqNames.JS_ANNOTATION)
          if (!isRs && !isRex && !isJs) {
            return@mapNotNull null
          }
          val override = implementation.overrideOf(declaration)
          if (isJs) {
            return@mapNotNull function(
              override, declaration, BufferChoice.AUTO,
              jsName = declaration.name.asString(),
              spec = null,
              rustOnly = false,
            )
          }
          function(
            override, declaration, BufferChoice.AUTO,
            jsName = declaration.name.asString(),
            spec = declaration,
            rustOnly = rustOnlyModule || isRs,
          )
        }

        is IrProperty -> declaration.getAnnotation(Identifiers.FqNames.EVENT_ANNOTATION)?.let { annotation ->
          val isRs = declaration.hasAnnotation(Identifiers.FqNames.RS_ANNOTATION)
          val isJs = declaration.hasAnnotation(Identifiers.FqNames.JS_ANNOTATION)
          event(
            declaration, annotation, BufferChoice.AUTO,
            rex = !isJs,
            rustOnlyModule = rustOnlyModule || isRs,
          )
        } ?: if (
          declaration.hasAnnotation(Identifiers.FqNames.REX_ANNOTATION) ||
          declaration.hasAnnotation(Identifiers.FqNames.RS_ANNOTATION) ||
          declaration.hasAnnotation(Identifiers.FqNames.JS_ANNOTATION)
        ) {
          val isRs = declaration.hasAnnotation(Identifiers.FqNames.RS_ANNOTATION)
          val isJs = declaration.hasAnnotation(Identifiers.FqNames.JS_ANNOTATION)
          if (isJs) {
            return@mapNotNull property(
              implementation.declarations.filterIsInstance<IrProperty>()
                .firstOrNull { !it.isFakeOverride && declaration.symbol in it.overriddenSymbols }
                ?: declaration.takeIf { it.modality != Modality.ABSTRACT }
                ?: error("Rex: ${implementation.kotlinFqName} does not override ${declaration.name} of its Spec"),
              declaration.name.asString(), BufferChoice.AUTO,
              isConstant = false,
              spec = null,
              rustOnly = false,
            )
          }
          val override = implementation.declarations.filterIsInstance<IrProperty>()
            .firstOrNull { !it.isFakeOverride && declaration.symbol in it.overriddenSymbols }
            ?: declaration.takeIf { it.modality != Modality.ABSTRACT }
            ?: error("Rex: ${implementation.kotlinFqName} does not override ${declaration.name} of its Spec")
          property(
            override, declaration.name.asString(), BufferChoice.AUTO,
            isConstant = false,
            spec = declaration,
            rustOnly = rustOnlyModule || declaration.hasAnnotation(Identifiers.FqNames.RS_ANNOTATION),
          )
        } else {
          null
        }

        else -> null
      }
    }
  }

  /** The override of [member] in this class; [member] itself when the Spec gives it a body this class keeps. */
  private fun IrClass.overrideOf(member: IrSimpleFunction): IrSimpleFunction =
    declarations.filterIsInstance<IrSimpleFunction>().firstOrNull { !it.isFakeOverride && member.symbol in it.overriddenSymbols }
      ?: member.takeIf { it.modality != Modality.ABSTRACT }
      ?: error("Rex: ${kotlinFqName} does not override ${member.name} of its Spec")

  private fun function(
    function: IrSimpleFunction,
    annotation: IrConstructorCall,
    classChoice: BufferChoice,
  ): ExportedFunction =
    function(
      function, function, classChoice,
      jsName = annotation.stringArgument(Identifiers.Names.ARG_NAME)?.takeIf { it.isNotEmpty() } ?: function.name.asString(),
    )

  /** [target] is what the bridge calls; [declared] carries the annotations and the types (the same declaration, or the Spec member [target] overrides). */
  private fun function(
    target: IrSimpleFunction,
    declared: IrSimpleFunction,
    classChoice: BufferChoice,
    jsName: String,
    spec: IrSimpleFunction? = null,
    rustOnly: Boolean = false,
  ): ExportedFunction {
    val function = declared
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
      jsName = jsName,
      function = target,
      arguments = arguments,
      result = policy.plan(promised ?: function.returnType, returnChoice, Crossing.RESULT),
      returnsPromise = promised != null,
      spec = spec,
      rustOnly = rustOnly || (spec == null && function.hasAnnotation(Identifiers.FqNames.RS_ANNOTATION)),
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
    rex: Boolean = false,
    rustOnlyModule: Boolean = false,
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
      rex = rex,
      rustOnly = rustOnlyModule || property.hasAnnotation(Identifiers.FqNames.RS_ANNOTATION),
    )
  }

  private fun property(
    property: IrProperty,
    annotation: IrConstructorCall,
    classChoice: BufferChoice,
  ): ExportedProperty =
    property(
      property,
      annotation.stringArgument(Identifiers.Names.ARG_NAME)?.takeIf { it.isNotEmpty() } ?: property.name.asString(),
      classChoice,
      isConstant = property.hasAnnotation(Identifiers.FqNames.CONSTANT_ANNOTATION) || holdsFixedValue(property),
    )

  private fun property(
    property: IrProperty,
    jsName: String,
    classChoice: BufferChoice,
    isConstant: Boolean,
    spec: IrProperty? = null,
    rustOnly: Boolean = false,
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
      jsName = jsName,
      property = property,
      getterPlan = policy.plan(type, returnChoice, Crossing.RESULT),
      setterPlan = property.isVar.ifTrue { policy.plan(type, choice, Crossing.INBOUND) },
      isConstant = isConstant,
      spec = spec,
      rustOnly = rustOnly || (spec == null && property.hasAnnotation(Identifiers.FqNames.RS_ANNOTATION)),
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

/** Rex: the generated Spec (`@RexSpec`) this class extends, or null. */
internal fun IrClass.rexSpec(): IrClass? =
  superTypes.firstNotNullOfOrNull { type ->
    type.classOrNull?.owner?.takeIf { it.hasAnnotation(Identifiers.FqNames.REX_SPEC_ANNOTATION) }
  }

/** Rex: whether this Spec is `@RexSpec(rs = true)`: JavaScript sees none of the module's members. */
internal fun IrClass.isRsSpec(): Boolean =
  (getAnnotation(Identifiers.FqNames.REX_SPEC_ANNOTATION)?.argumentByName(Identifiers.Names.ARG_RS) as? IrConst)
    ?.value == true

/**
 * The name a module is registered and reached by: its Spec's for a Rex module, else `@ExpoModule(name)`, else the
 * class's own name.
 */
internal fun IrClass.moduleJsName(): String =
  rexSpec()?.getAnnotation(Identifiers.FqNames.REX_SPEC_ANNOTATION).stringArgument(Identifiers.Names.ARG_NAME)
    ?: getAnnotation(Identifiers.FqNames.EXPO_MODULE_ANNOTATION).stringArgument(Identifiers.Names.ARG_NAME)?.takeIf { it.isNotEmpty() }
    ?: name.asString()
