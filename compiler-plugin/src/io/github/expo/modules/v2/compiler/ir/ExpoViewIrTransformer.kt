package io.github.expo.modules.v2.compiler.ir

import io.github.expo.modules.v2.compiler.Identifiers
import org.jetbrains.kotlin.backend.common.extensions.IrPluginContext
import org.jetbrains.kotlin.ir.IrElement
import org.jetbrains.kotlin.ir.declarations.IrClass
import org.jetbrains.kotlin.ir.declarations.IrParameterKind
import org.jetbrains.kotlin.ir.declarations.IrProperty
import org.jetbrains.kotlin.ir.expressions.IrExpression
import org.jetbrains.kotlin.ir.expressions.IrTypeOperator
import org.jetbrains.kotlin.ir.symbols.IrTypeParameterSymbol
import org.jetbrains.kotlin.ir.types.IrSimpleType
import org.jetbrains.kotlin.ir.types.IrType
import org.jetbrains.kotlin.ir.types.IrTypeProjection
import org.jetbrains.kotlin.ir.types.classOrNull
import org.jetbrains.kotlin.ir.types.classifierOrNull
import org.jetbrains.kotlin.ir.types.typeWith
import org.jetbrains.kotlin.ir.util.companionObject
import org.jetbrains.kotlin.ir.util.constructors
import org.jetbrains.kotlin.ir.util.defaultType
import org.jetbrains.kotlin.ir.util.getAnnotation
import org.jetbrains.kotlin.ir.util.kotlinFqName
import org.jetbrains.kotlin.ir.visitors.IrVisitorVoid
import org.jetbrains.kotlin.ir.visitors.acceptChildrenVoid
import org.jetbrains.kotlin.name.Name

/**
 * Fills the view definition the FIR extension declared for an `@ExpoView` class (see
 * [ExpoDefinitionGenerator][io.github.expo.modules.v2.compiler.fir.ExpoDefinitionGenerator]):
 *
 * ```
 * object ViewDefinition$ExpoModulesV2 : ViewDefinition("CardView", CardProps.viewPropsDecoder$ExpoModulesV2) {
 *   override fun createView(context: Any): Any = CardView(context as Context)
 * }
 * ```
 */
class ExpoViewIrTransformer(
  private val context: IrPluginContext,
  private val symbols: SymbolFinder,
  private val poet: TypeDescriptorPoet,
) : IrVisitorVoid() {
  private val irBuiltIns = context.irBuiltIns

  override fun visitElement(element: IrElement) {
    element.acceptChildrenVoid(this)
  }

  override fun visitClass(declaration: IrClass) {
    declaration.acceptChildrenVoid(this)

    val annotation = declaration.getAnnotation(Identifiers.FqNames.EXPO_VIEW_ANNOTATION) ?: return
    val definition = declaration.definitionObject(Identifiers.Names.VIEW_DEFINITION_OBJECT) ?: return

    val propsClass = nativeViewPropsOf(declaration)
      ?: error("@ExpoView ${declaration.kotlinFqName} is not a NativeView - the frontend should have caught this")
    val decoder = readCompanionProperty(propsClass, Identifiers.Names.VIEW_PROPS_DECODER_PROPERTY)
      ?: error("${propsClass.kotlinFqName}, the props of @ExpoView ${declaration.kotlinFqName}, has no generated decoder")

    val jsName = annotation.stringArgument(Identifiers.Names.ARG_NAME)
      ?.takeIf { it.isNotEmpty() }
      ?: declaration.name.asString()

    context.fillDefinitionConstructor(
      definition,
      symbols.constructors.viewDefinition,
      arguments = listOf(poet.string(jsName), decoder),
    )
    fillCreateView(declaration, definition)
  }

  /** `override fun createView(context: Any): Any = CardView(context as Context)` */
  private fun fillCreateView(viewClass: IrClass, definition: IrClass) {
    val function = definition.definitionFunction(Identifiers.Names.CREATE_VIEW)
    val contextParameter = function.parameters.single { it.kind == IrParameterKind.Regular }
    val constructor = viewClass.constructors.singleOrNull { constructor ->
      constructor.parameters.count { it.kind == IrParameterKind.Regular } == 1
    } ?: error("@ExpoView ${viewClass.kotlinFqName} has no constructor that takes only the context")
    val contextType = constructor.parameters.single { it.kind == IrParameterKind.Regular }.type

    val view = newInstance(
      constructor.symbol,
      listOf(IrSyntheticTypeOperatorCallImpl(contextType, IrTypeOperator.CAST, contextType, contextParameter.get())),
      viewClass.defaultType,
    )
    context.fillReturning(function, view)
  }

  /**
   * The class `P` of `NativeView<P>` among the supertypes of [viewClass], each type parameter
   * replaced with what it stands for, so `CardView : ExpoNativeView<CardProps>`, with
   * `ExpoNativeView<P> : NativeView<P>`, gives `CardProps`.
   */
  private fun nativeViewPropsOf(
    viewClass: IrClass,
    substitution: Map<IrTypeParameterSymbol, IrType?> = emptyMap(),
    visited: MutableSet<IrClass> = mutableSetOf(),
  ): IrClass? {
    if (!visited.add(viewClass)) {
      return null
    }
    for (superType in viewClass.superTypes) {
      val simple = superType as? IrSimpleType ?: continue
      val superClass = simple.classOrNull?.owner ?: continue
      val arguments = simple.arguments.map { argument ->
        val type = (argument as? IrTypeProjection)?.type
        val parameter = type?.classifierOrNull as? IrTypeParameterSymbol
        if (parameter != null) substitution[parameter] else type
      }
      if (superClass.kotlinFqName == Identifiers.Classes.NativeView.asSingleFqName()) {
        return arguments.firstOrNull()?.classOrNull?.owner
      }
      val next = superClass.typeParameters.map { it.symbol }.zip(arguments).toMap()
      nativeViewPropsOf(superClass, next, visited)?.let { return it }
    }
    return null
  }
}

/** `Owner.Companion.<name>`: a property the plugin generated on the companion of [owner]. */
internal fun readCompanionProperty(owner: IrClass, name: Name): IrExpression? {
  val companion = owner.companionObject() ?: return null
  val property = companion.declarations.filterIsInstance<IrProperty>().firstOrNull { it.name == name } ?: return null
  val getter = property.getter ?: return null
  return IrSyntheticCallImpl(getter.returnType, getter.symbol).apply {
    arguments[0] = objectValue(companion.symbol)
  }
}
