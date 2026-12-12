package io.github.expo.modules.v2.compiler.ir

import org.jetbrains.kotlin.descriptors.ClassKind
import org.jetbrains.kotlin.descriptors.Modality
import org.jetbrains.kotlin.ir.declarations.IrParameterKind
import org.jetbrains.kotlin.ir.declarations.IrSimpleFunction
import org.jetbrains.kotlin.ir.types.IrSimpleType
import org.jetbrains.kotlin.ir.types.IrType
import org.jetbrains.kotlin.ir.types.IrTypeProjection
import org.jetbrains.kotlin.ir.types.classOrNull
import org.jetbrains.kotlin.ir.types.isMarkedNullable
import org.jetbrains.kotlin.ir.util.functions
import org.jetbrains.kotlin.ir.util.kotlinFqName

/**
 * Lambda types as IR spells them: `(A) -> R` is `kotlin.Function1<A, R>`, and `suspend (A) -> R`
 * is `kotlin.coroutines.SuspendFunction1<A, R>`, whose arguments leave out the continuation.
 */
internal object FunctionTypes {
  private val FUNCTION = Regex("kotlin\\.Function\\d+")
  private val SUSPEND_FUNCTION = Regex("kotlin\\.coroutines\\.SuspendFunction\\d+")

  fun isFunction(fqName: String): Boolean = FUNCTION.matches(fqName) || isSuspendFunction(fqName)

  fun isSuspendFunction(fqName: String): Boolean = SUSPEND_FUNCTION.matches(fqName)

  fun isSuspendFunction(type: IrType): Boolean =
    type.classOrNull?.owner?.kotlinFqName?.asString()?.let(::isSuspendFunction) == true

  /** The JVM primitives a primitive `fun interface` takes and returns, by their shape letter. */
  private val PRIMITIVES = mapOf(
    "kotlin.Int" to 'I',
    "kotlin.Long" to 'J',
    "kotlin.Float" to 'F',
    "kotlin.Double" to 'D',
    "kotlin.Boolean" to 'Z',
  )

  /** The most parameters a primitive `fun interface`'s method takes: a closure's limit. */
  private const val MAX_PRIMITIVE_PARAMETERS = 8

  /**
   * A primitive `fun interface`: a non-generic Kotlin `fun interface` whose one method is not `suspend` and takes
   * at most 8 parameters, each a non-null `Int`, `Long`, `Float`, `Double` or `Boolean`, and returns one of those or
   * `Unit`. It crosses as a function (shape code `f`), with no boxing: its lambda calls a
   * `io.github.expo.modules.v2.converters.SlotFunction`.
   */
  class PrimitiveSam(
    val method: IrSimpleFunction,
    val parameters: List<IrType>,
    val returns: IrType,
    /** One letter per parameter, `>`, and the result's letter (`V` for `Unit`): `PrimitiveLambda.shape`. */
    val shape: String,
  )

  /**
   * A closure `fun interface` (REX.md 5.5, what a generated Spec's `Callbacks.kt` declares): a non-generic Kotlin
   * `fun interface` whose one method, `suspend` or not, takes at most 8 parameters and no receiver. It crosses as the
   * lambda type of its method does (shape code `f`): Rust's closure or JavaScript's function is the lambda, and
   * the interface's object calls it ([TypeDescriptorPoet]). A primitive one ([primitiveSam]) calls without boxing.
   */
  class Sam(val method: IrSimpleFunction, val parameters: List<IrType>, val returns: IrType, val isSuspend: Boolean)

  fun sam(type: IrType): Sam? {
    // Nullable or not: the caller reads that from the type itself.
    if ((type as? IrSimpleType)?.arguments?.isNotEmpty() == true) return null
    val owner = type.classOrNull?.owner ?: return null
    if (owner.kind != ClassKind.INTERFACE || !owner.isFun || owner.typeParameters.isNotEmpty()) return null
    val method = owner.functions.singleOrNull { it.modality == Modality.ABSTRACT } ?: return null
    if (method.typeParameters.isNotEmpty()) return null
    if (method.parameters.any { it.kind == IrParameterKind.ExtensionReceiver || it.kind == IrParameterKind.Context }) {
      return null
    }
    val parameters = method.parameters.filter { it.kind == IrParameterKind.Regular }.map { it.type }
    if (parameters.size > MAX_PRIMITIVE_PARAMETERS) return null
    return Sam(method, parameters, method.returnType, method.isSuspend)
  }

  fun primitiveSam(type: IrType): PrimitiveSam? {
    val sam = sam(type) ?: return null
    if (sam.isSuspend) return null
    val method = sam.method
    val parameters = sam.parameters
    val letters = parameters.map { letterOf(it) ?: return null }
    val returns = method.returnType
    val result = if (returns.classOrNull?.owner?.kotlinFqName?.asString() == "kotlin.Unit" && !returns.isMarkedNullable()) {
      'V'
    } else {
      letterOf(returns) ?: return null
    }
    return PrimitiveSam(method, parameters, returns, letters.joinToString("") + ">" + result)
  }

  private fun letterOf(type: IrType): Char? =
    if (type.isMarkedNullable()) null else PRIMITIVES[type.classOrNull?.owner?.kotlinFqName?.asString()]

  /** Whether [type] crosses as a function: a lambda type or a closure `fun interface`. */
  fun isFunctionLike(type: IrType): Boolean =
    type.classOrNull?.owner?.kotlinFqName?.asString()?.let(::isFunction) == true || sam(type) != null

  /** Whether [type] is a suspend lambda type or a `fun interface` whose method is `suspend`. */
  fun isSuspendLike(type: IrType): Boolean = isSuspendFunction(type) || sam(type)?.isSuspend == true

  /** A lambda type's parameters and result, or a closure `fun interface`'s, or null for any other type. */
  fun parametersAndResult(type: IrType): Pair<List<IrType>, IrType>? {
    sam(type)?.let { return it.parameters to it.returns }
    val fqName = type.classOrNull?.owner?.kotlinFqName?.asString() ?: return null
    if (!isFunction(fqName)) return null
    val arguments = (type as IrSimpleType).arguments.map { (it as IrTypeProjection).type }
    return arguments.dropLast(1) to arguments.last()
  }
}
