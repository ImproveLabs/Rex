package io.github.expo.modules.v2.compiler.ir

import io.github.expo.modules.v2.compiler.Identifiers
import io.github.expo.modules.v2.compiler.PropsDiffOrigin
import org.jetbrains.kotlin.backend.common.extensions.IrPluginContext
import org.jetbrains.kotlin.ir.declarations.IrClass
import org.jetbrains.kotlin.ir.declarations.IrFile
import org.jetbrains.kotlin.ir.declarations.IrParameterKind
import org.jetbrains.kotlin.ir.declarations.IrProperty
import org.jetbrains.kotlin.ir.declarations.IrSimpleFunction
import org.jetbrains.kotlin.ir.expressions.IrBlockBody
import org.jetbrains.kotlin.ir.expressions.IrCall
import org.jetbrains.kotlin.ir.expressions.IrExpression
import org.jetbrains.kotlin.ir.expressions.IrFunctionExpression
import org.jetbrains.kotlin.ir.expressions.IrGetValue
import org.jetbrains.kotlin.ir.expressions.IrPropertyReference
import org.jetbrains.kotlin.ir.expressions.IrReturn
import org.jetbrains.kotlin.ir.expressions.IrRichPropertyReference
import org.jetbrains.kotlin.ir.expressions.IrTypeOperator
import org.jetbrains.kotlin.ir.expressions.IrTypeOperatorCall
import org.jetbrains.kotlin.ir.expressions.impl.IrCallImpl
import org.jetbrains.kotlin.ir.expressions.impl.IrConstImpl
import org.jetbrains.kotlin.ir.types.classOrNull
import org.jetbrains.kotlin.ir.util.classId
import org.jetbrains.kotlin.ir.util.functions
import org.jetbrains.kotlin.ir.util.getPackageFragment
import org.jetbrains.kotlin.ir.util.hasAnnotation
import org.jetbrains.kotlin.ir.util.parentClassOrNull
import org.jetbrains.kotlin.ir.visitors.IrElementTransformerVoid

/**
 * Turns `diff.changed(CardProps::title)` and `diff.changed { title }` into `diff.changed(0)`: the
 * prop's index, so the check costs one bit test instead of a lookup by name or a call of the lambda.
 *
 * Only a prop of a `@ViewProps` class compiled in this module is rewritten, named by an unbound
 * reference or by a lambda whose body only reads it from its receiver; its index comes from
 * [viewProps], as the decoder's does. Any other call is left as it is: a props class from another
 * module, whose fields this module can't see the same way, a reference or lambda held in a variable,
 * or a lambda that does more than read a prop, such as `{ title.length }`. At run time,
 * `PropsDiff.changed(KProperty1)` then finds the prop by name, and `PropsDiff.changed(P.() -> Any?)`
 * compares what the lambda returns for the old and the new props.
 */
internal class PropsDiffIrTransformer(
  private val context: IrPluginContext,
) : IrElementTransformerVoid() {
  /** The prop indices of each `@ViewProps` class met so far, by property. */
  private val indices = mutableMapOf<IrClass, Map<IrProperty, Int>>()

  override fun visitCall(expression: IrCall): IrExpression {
    val call = super.visitCall(expression)
    if (call !is IrCall) {
      return call
    }
    val function = call.symbol.owner
    if (!function.isChangedByProp()) {
      return call
    }

    val receiver = function.parameters.single { it.kind == IrParameterKind.DispatchReceiver }
    val parameter = function.parameters.single { it.kind == IrParameterKind.Regular }
    val diff = call.arguments[receiver.indexInParameters] ?: return call
    val argument = call.arguments[parameter.indexInParameters]
    val property = unboundProperty(argument) ?: readProperty(argument) ?: return call
    val index = indexOf(property) ?: return call

    val byIndex = function.parentClassOrNull!!.functions.single { it.isChangedByIndex() }
    // At the call's own offsets: it stays in the user's code, where it keeps its line number.
    return IrCallImpl(
      startOffset = call.startOffset,
      endOffset = call.endOffset,
      type = context.irBuiltIns.booleanType,
      symbol = byIndex.symbol,
      origin = PropsDiffOrigin,
    ).apply {
      arguments[0] = diff
      arguments[1] = IrConstImpl.int(call.startOffset, call.endOffset, context.irBuiltIns.intType, index)
    }
  }

  /** `PropsDiff.changed(prop: KProperty1<P, *>)` or `PropsDiff.changed(prop: P.() -> Any?)` */
  private fun IrSimpleFunction.isChangedByProp(): Boolean =
    name == Identifiers.Names.CHANGED &&
      parentClassOrNull?.classId == Identifiers.Classes.PropsDiff &&
      regularParameterClass() != context.irBuiltIns.intClass &&
      regularParameterClass() != context.irBuiltIns.stringClass

  /** `PropsDiff.changed(index: Int)` */
  private fun IrSimpleFunction.isChangedByIndex(): Boolean =
    name == Identifiers.Names.CHANGED && regularParameterClass() == context.irBuiltIns.intClass

  private fun IrSimpleFunction.regularParameterClass() =
    parameters.singleOrNull { it.kind == IrParameterKind.Regular }?.type?.classOrNull

  /** The property of `CardProps::title`; null for a bound reference or any other expression. */
  private fun unboundProperty(argument: IrExpression?): IrProperty? =
    when (argument) {
      is IrPropertyReference ->
        argument.symbol.owner.takeIf { argument.arguments.all { it == null } }

      is IrRichPropertyReference ->
        (argument.reflectionTargetSymbol?.owner as? IrProperty)?.takeIf { argument.boundValues.isEmpty() }

      else -> null
    }

  /** The property of `{ title }`: a lambda whose body only reads it from the lambda's receiver. */
  private fun readProperty(argument: IrExpression?): IrProperty? {
    val lambda = (argument as? IrFunctionExpression)?.function ?: return null
    val receiver = lambda.parameters.singleOrNull()?.takeIf { it.kind == IrParameterKind.ExtensionReceiver }
      ?: return null
    val returned = ((lambda.body as? IrBlockBody)?.statements?.singleOrNull() as? IrReturn)?.value ?: return null
    val read = returned.withoutImplicitCasts() as? IrCall ?: return null
    val getter = read.symbol.owner
    val property = getter.correspondingPropertySymbol?.owner?.takeIf { it.getter == getter } ?: return null
    val target = getter.parameters.singleOrNull()?.takeIf { it.kind == IrParameterKind.DispatchReceiver }
      ?.let { read.arguments[it.indexInParameters] } as? IrGetValue
    return property.takeIf { target?.symbol == receiver.symbol }
  }

  private fun IrExpression.withoutImplicitCasts(): IrExpression =
    if (this is IrTypeOperatorCall && operator == IrTypeOperator.IMPLICIT_CAST) argument.withoutImplicitCasts() else this

  /** The index of [property] among its class's props, or null when that isn't known here. */
  private fun indexOf(property: IrProperty): Int? {
    val propsClass = property.parent as? IrClass ?: return null
    if (!propsClass.hasAnnotation(Identifiers.Classes.ViewPropsAnnotation)) {
      return null
    }
    // A class from another module is a stub, whose backing fields can't be relied on.
    if (propsClass.getPackageFragment() !is IrFile) {
      return null
    }
    val byProperty = indices.getOrPut(propsClass) {
      propsClass.viewProps().withIndex().associate { (index, prop) -> prop.first to index }
    }
    return byProperty[property]
  }
}
