package io.github.expo.modules.v2.compiler.ir

import io.github.expo.modules.v2.compiler.Identifiers
import org.jetbrains.kotlin.descriptors.ClassKind
import org.jetbrains.kotlin.ir.declarations.IrClass
import org.jetbrains.kotlin.ir.declarations.IrParameterKind
import org.jetbrains.kotlin.ir.declarations.IrProperty
import org.jetbrains.kotlin.ir.types.IrType
import org.jetbrains.kotlin.ir.util.defaultType
import org.jetbrains.kotlin.ir.declarations.name
import org.jetbrains.kotlin.ir.util.fileOrNull
import org.jetbrains.kotlin.ir.util.getAnnotation
import org.jetbrains.kotlin.ir.util.hasAnnotation
import org.jetbrains.kotlin.ir.util.primaryConstructor
import org.jetbrains.kotlin.ir.util.properties

/** One variant of an `@Union` type, and what it crosses as. */
/** An `@Union`, or a Rex `@RexUnion`: the same codec, without JavaScript's rules. */
internal fun IrClass.isUnionDeclaration(): Boolean =
  hasAnnotation(Identifiers.FqNames.UNION_ANNOTATION) || hasAnnotation(Identifiers.FqNames.REX_UNION_ANNOTATION)

internal class UnionVariant(
  val variantClass: IrClass,
  val form: Form,
  /** The JavaScript name of an `object` variant. */
  val tag: String,
  /** The one property a [Form.VALUE] variant crosses as. */
  val property: IrProperty? = null,
) {
  enum class Form {
    /** A class with one constructor property: it crosses as that property's value. */
    VALUE,

    /** An `@Record` class: it crosses as itself. */
    RECORD,

    /** An `object`: it crosses as its [tag], with no value. */
    OBJECT,
  }

  /** The type of the value this variant crosses as, or null for an `object`. */
  val valueType: IrType?
    get() = when (form) {
      Form.VALUE -> property?.getter?.returnType
      Form.RECORD -> variantClass.defaultType
      Form.OBJECT -> null
    }
}

/**
 * The variants of [unionClass], in the order they are declared - the frontend lists sealed
 * subclasses by name, and error messages read better in source order. A subclass of a shape the
 * frontend rejected is left out: the compilation has already failed by then.
 */
internal fun unionVariants(unionClass: IrClass): List<UnionVariant> =
  unionClass.sealedSubclasses
    .map { it.owner }
    .sortedWith(declarationOrder(unionClass))
    .mapNotNull { variant ->
      val tag = variant
        .getAnnotation(Identifiers.FqNames.TAG_ANNOTATION)
        .stringArgument(Identifiers.Names.ARG_VALUE)
        ?: variant.name.asString()

      when {
        variant.kind == ClassKind.OBJECT -> UnionVariant(variant, UnionVariant.Form.OBJECT, tag)
        variant.hasAnnotation(Identifiers.Classes.RecordAnnotation) ->
          UnionVariant(variant, UnionVariant.Form.RECORD, tag)

        else -> {
          val parameter = variant.primaryConstructor
            ?.parameters
            ?.singleOrNull { it.kind == IrParameterKind.Regular }
            ?: return@mapNotNull null
          val property = variant.properties.firstOrNull { it.name == parameter.name }
            ?: return@mapNotNull null
          UnionVariant(variant, UnionVariant.Form.VALUE, tag, property)
        }
      }
    }

/**
 * The order a union's codec lists its variants in: the order they are declared. In the compilation that declares the
 * union, that is the source order (by file name, not path: the frontend checks the same order, and only knows the
 * name). A union another compilation declared has no source here, and its sealed subclasses come back by name; its
 * nested classes keep their declared order, so a variant declared inside the union is placed by that (and the manifest
 * refuses one declared outside it: [unorderedVariant]).
 */
private fun declarationOrder(unionClass: IrClass): Comparator<IrClass> {
  if (unionClass.fileOrNull != null && unionClass.startOffset >= 0) {
    return compareBy({ it.fileOrNull?.name.orEmpty() }, { it.startOffset })
  }
  val nested = unionClass.declarations.filterIsInstance<IrClass>().map { it.name }
  return compareBy { variant -> nested.indexOf(variant.name).takeIf { it >= 0 } ?: Int.MAX_VALUE }
}

/**
 * A variant of a union another compilation declared whose place in the codec's order is unknown here: one declared
 * outside the union. Null when the order is known.
 */
internal fun unorderedVariant(unionClass: IrClass): IrClass? {
  if (unionClass.fileOrNull != null && unionClass.startOffset >= 0) return null
  val nested = unionClass.declarations.filterIsInstance<IrClass>().map { it.name }.toSet()
  return unionClass.sealedSubclasses.map { it.owner }.firstOrNull { it.name !in nested }
}
