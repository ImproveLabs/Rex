package io.github.expo.modules.v2.compiler.ir

import org.jetbrains.kotlin.backend.common.extensions.IrPluginContext
import org.jetbrains.kotlin.descriptors.ClassKind
import org.jetbrains.kotlin.ir.IrBuiltIns
import org.jetbrains.kotlin.ir.declarations.IrClass
import org.jetbrains.kotlin.ir.declarations.IrParameterKind
import org.jetbrains.kotlin.ir.declarations.IrSimpleFunction
import org.jetbrains.kotlin.ir.expressions.IrExpression
import org.jetbrains.kotlin.ir.symbols.IrConstructorSymbol
import org.jetbrains.kotlin.ir.types.IrType
import org.jetbrains.kotlin.ir.types.typeWith
import org.jetbrains.kotlin.ir.util.constructors
import org.jetbrains.kotlin.ir.util.defaultType
import org.jetbrains.kotlin.ir.util.kotlinFqName
import org.jetbrains.kotlin.ir.util.patchDeclarationParents
import org.jetbrains.kotlin.name.Name

/*
 * Filling the definition objects `ExpoDefinitionGenerator` declares: `ModuleDefinition$ExpoModulesV2`,
 * `ViewDefinition$ExpoModulesV2` and `SharedObjectDefinition$ExpoModulesV2`.
 */

/** The definition object [name] the frontend declared in [owner], or null when it declared none. */
internal fun IrClass.definitionObject(name: Name): IrClass? =
  declarations.filterIsInstance<IrClass>().firstOrNull { it.name == name && it.kind == ClassKind.OBJECT }

/** The member [name] the frontend declared in a definition object. */
internal fun IrClass.definitionFunction(name: Name): IrSimpleFunction =
  declarations.filterIsInstance<IrSimpleFunction>().firstOrNull { it.name == name }
    ?: error("The definition object $kotlinFqName has no generated $name")

/** `private constructor() : <superclass>(arguments) { <instance initializers> }` */
internal fun IrPluginContext.fillDefinitionConstructor(
  definition: IrClass,
  superConstructor: IrConstructorSymbol,
  arguments: List<IrExpression>,
  superTypeArguments: List<IrType> = emptyList(),
) {
  val constructor = definition.constructors.single()
  constructor.body = irFactory.createSyntheticBlockBody().apply {
    statements += IrSyntheticDelegatingConstructorCallImpl(
      type = irBuiltIns.unitType,
      symbol = superConstructor,
      typeArgumentsCount = superTypeArguments.size,
    ).apply {
      superTypeArguments.forEachIndexed { index, type -> typeArguments[index] = type }
      val parameters = superConstructor.owner.parameters.filter { it.kind == IrParameterKind.Regular }
      parameters.zip(arguments).forEach { (parameter, argument) ->
        this.arguments[parameter.indexInParameters] = argument
      }
    }
    statements += IrSyntheticInstanceInitializerCallImpl(definition.symbol, irBuiltIns.unitType)
  }
}

/** `override fun <function>(...) = <value>` */
internal fun IrPluginContext.fillReturning(function: IrSimpleFunction, value: IrExpression) {
  function.body = irFactory.createSyntheticBlockBody().apply {
    statements += IrSyntheticReturnImpl(irBuiltIns.nothingType, function.symbol, value)
  }
  function.patchDeclarationParents(function.parent)
}

/** `listOf<E>(First.<name>, ...)`: the definition objects [name] of [owners], as a list of [element]. */
internal fun SymbolFinder.definitionList(
  irBuiltIns: IrBuiltIns,
  element: IrClass,
  owners: List<IrClass>,
  name: Name,
): IrExpression {
  val elementType = element.defaultType
  return IrSyntheticCallImpl(
    type = irBuiltIns.listClass.typeWith(elementType),
    symbol = functions.listOf,
    typeArgumentsCount = 1,
  ).apply {
    typeArguments[0] = elementType
    arguments[0] = IrSyntheticVarargImpl(
      type = irBuiltIns.arrayClass.typeWith(elementType),
      varargElementType = elementType,
      elements = owners.map { owner -> objectValue(definitionObject(owner, name)) },
    )
  }
}
