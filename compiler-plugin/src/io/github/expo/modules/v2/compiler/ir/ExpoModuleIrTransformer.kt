package io.github.expo.modules.v2.compiler.ir

import io.github.expo.modules.v2.compiler.Identifiers
import io.github.expo.modules.v2.compiler.JSModuleKey
import org.jetbrains.kotlin.backend.common.extensions.IrPluginContext
import org.jetbrains.kotlin.ir.IrElement
import org.jetbrains.kotlin.ir.declarations.IrClass
import org.jetbrains.kotlin.ir.declarations.IrParameterKind
import org.jetbrains.kotlin.ir.expressions.IrConstructorCall
import org.jetbrains.kotlin.ir.expressions.IrExpression
import org.jetbrains.kotlin.ir.util.constructors
import org.jetbrains.kotlin.ir.util.defaultType
import org.jetbrains.kotlin.ir.util.getAnnotation
import org.jetbrains.kotlin.ir.util.hasAnnotation
import org.jetbrains.kotlin.ir.util.isObject
import org.jetbrains.kotlin.ir.util.isSubclassOf
import org.jetbrains.kotlin.ir.util.kotlinFqName
import org.jetbrains.kotlin.ir.visitors.IrVisitorVoid
import org.jetbrains.kotlin.ir.visitors.acceptChildrenVoid

/**
 * Fills the definition of every `@ExpoModule` class - the nested object `ModuleDefinition$ExpoModulesV2`
 * that `ExpoDefinitionGenerator` declares:
 *
 * ```
 * object ModuleDefinition$ExpoModulesV2 : ModuleDefinition<MathUtils>(MathUtils::class.java, "MathUtils") {
 *   override fun createModule(): MathUtils = MathUtils()      // or the object itself
 *   override fun views(): List<ViewDefinition> = listOf(CardView.ViewDefinition$ExpoModulesV2)
 *   override fun define(builder: ModuleBuilder) { builder.function(...); ... }
 * }
 * ```
 *
 * The module class keeps what JNI calls on the instance: its trampolines, the descriptor fields they
 * share with `define`, and its bound events. Alongside its members, `define` names the shared classes
 * the module exposes: those nested inside it, and those listed in `classes = [...]`.
 */
internal class ExpoModuleIrTransformer(
  private val symbols: SymbolFinder,
  private val context: IrPluginContext,
  private val poet: TypeDescriptorPoet,
) : IrVisitorVoid() {
  private val irBuiltIns = context.irBuiltIns
  private val policy = TransportPolicy(context, symbols)
  private val members = ExportedMembers(policy)
  private val sharedClasses = SharedClassExports(policy)
  private val descriptors = DescriptorFields(context, symbols, poet, JSModuleKey, isStatic = true)
  private val trampolines = ExportedTrampolines(context, symbols, poet, descriptors)
  private val events = EventBinder(symbols, poet, descriptors)
  private val definition = ModuleDefinitionPoet(context, symbols, poet, descriptors)

  override fun visitElement(element: IrElement) {
    element.acceptChildrenVoid(this)
  }

  override fun visitClass(declaration: IrClass) {
    declaration.acceptChildrenVoid(this)

    val annotation = declaration.getAnnotation(Identifiers.FqNames.EXPO_MODULE_ANNOTATION)
      ?: return
    val definitionObject = declaration.definitionObject(Identifiers.Names.MODULE_DEFINITION_OBJECT)
      ?: error(
        "@ExpoModule ${declaration.kotlinFqName} has no generated module definition - the frontend " +
          "should have rejected its shape"
      )

    val exported = members.of(declaration)
    trampolines.generate(declaration, exported)
    events.bind(declaration, exported.filterIsInstance<ExportedEvent>())

    context.fillDefinitionConstructor(
      definitionObject,
      symbols.constructors.moduleDefinition,
      arguments = listOf(poet.javaClass(declaration.defaultType), poet.string(jsNameOf(declaration, annotation))),
      superTypeArguments = listOf(declaration.defaultType),
    )
    context.fillReturning(
      definitionObject.definitionFunction(Identifiers.Names.CREATE_MODULE),
      createModule(declaration),
    )
    context.fillReturning(
      definitionObject.definitionFunction(Identifiers.Names.VIEWS),
      symbols.definitionList(
        irBuiltIns,
        symbols.classes.viewDefinition.owner,
        viewsOf(declaration, annotation),
        Identifiers.Names.VIEW_DEFINITION_OBJECT,
      ),
    )
    definition.fill(
      define = definitionObject.definitionFunction(Identifiers.Names.DEFINE),
      owner = declaration,
      exported = exported,
      sharedClasses = sharedClassesOf(declaration, annotation),
    )
  }

  /** The object itself, or a call to the no-argument constructor the frontend made sure of. */
  private fun createModule(moduleClass: IrClass): IrExpression {
    if (moduleClass.isObject) {
      return objectValue(moduleClass.symbol)
    }
    val constructor = moduleClass.constructors.firstOrNull { constructor ->
      constructor.parameters.none { it.kind == IrParameterKind.Regular && it.defaultValue == null }
    } ?: error("@ExpoModule ${moduleClass.kotlinFqName} has no no-argument constructor")
    return newInstance(constructor.symbol, emptyList(), moduleClass.defaultType)
  }

  private fun jsNameOf(moduleClass: IrClass, annotation: IrConstructorCall): String =
    annotation.stringArgument(Identifiers.Names.ARG_NAME)
      ?.takeIf { it.isNotEmpty() }
      ?: moduleClass.name.asString()

  private fun sharedClassesOf(
    moduleClass: IrClass,
    annotation: IrConstructorCall,
  ): List<ExportedSharedClass> =
    exposedSharedObjectsOf(moduleClass, annotation).mapNotNull(sharedClasses::describe)

  /**
   * The shared classes nested in the module and those listed in `classes = [...]`. Those JavaScript
   * can construct are exposed on the module object.
   */
  private fun exposedSharedObjectsOf(moduleClass: IrClass, annotation: IrConstructorCall): List<IrClass> {
    val nested = moduleClass.declarations
      .filterIsInstance<IrClass>()
      .filter { it.isSubclassOf(symbols.classes.sharedObject.owner) }

    val listed = annotation.classReferenceArgument(Identifiers.Names.ARG_CLASSES)

    return (nested + listed)
      .distinct()
      .filter { it.hasAnnotation(Identifiers.FqNames.SHARED_OBJECT_ANNOTATION) }
  }

  /**
   * The views of the module: those listed in `views = [...]`, then the `@ExpoView` classes nested in
   * it, in declaration order. Listed first, so the module's default view is the first one listed.
   */
  private fun viewsOf(moduleClass: IrClass, annotation: IrConstructorCall): List<IrClass> {
    val listed = annotation.classReferenceArgument(Identifiers.Names.ARG_VIEWS)
    val nested = moduleClass.declarations
      .filterIsInstance<IrClass>()
      .filter { it.hasAnnotation(Identifiers.FqNames.EXPO_VIEW_ANNOTATION) }
    return (listed + nested).distinct()
  }
}
