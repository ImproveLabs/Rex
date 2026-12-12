package io.github.expo.modules.v2.compiler.ir

import io.github.expo.modules.v2.compiler.Identifiers
import io.github.expo.modules.v2.compiler.JSModuleKey
import org.jetbrains.kotlin.backend.common.extensions.IrPluginContext
import org.jetbrains.kotlin.descriptors.Modality
import org.jetbrains.kotlin.ir.IrElement
import org.jetbrains.kotlin.ir.declarations.IrClass
import org.jetbrains.kotlin.ir.declarations.IrDeclarationOrigin
import org.jetbrains.kotlin.ir.declarations.IrParameterKind
import org.jetbrains.kotlin.ir.declarations.IrSimpleFunction
import org.jetbrains.kotlin.ir.expressions.IrConstructorCall
import org.jetbrains.kotlin.ir.symbols.IrSimpleFunctionSymbol
import org.jetbrains.kotlin.ir.util.defaultType
import org.jetbrains.kotlin.ir.util.getAnnotation
import org.jetbrains.kotlin.ir.util.hasAnnotation
import org.jetbrains.kotlin.ir.util.isSubclassOf
import org.jetbrains.kotlin.ir.util.kotlinFqName
import org.jetbrains.kotlin.ir.visitors.IrVisitorVoid
import org.jetbrains.kotlin.ir.visitors.acceptChildrenVoid
import org.jetbrains.kotlin.name.Name

/**
 * Describes every `@ExpoModule` class into the `define$ExpoModulesV2` it inherits from `Module`.
 *
 * A module is registered as an instance, so it overrides that function rather than getting one of
 * its own. Alongside its members it names the shared classes it exposes: those nested inside it,
 * and those listed in `classes = [...]`.
 */
internal class ExpoModuleIrTransformer(
  private val symbols: SymbolFinder,
  context: IrPluginContext,
  poet: TypeDescriptorPoet,
  private val rex: RexSurface,
) : IrVisitorVoid() {
  private val irFactory = context.irFactory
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

    // Rex: a generated Spec owns its events. They are bound here, in the Spec's own initializers, so the
    // implementing class only emits them; everything else of the Spec is bound on the implementing class.
    if (declaration.hasAnnotation(Identifiers.FqNames.REX_SPEC_ANNOTATION)) {
      events.bind(declaration, members.specEvents(declaration))
      return
    }

    val annotation = declaration.getAnnotation(Identifiers.FqNames.EXPO_MODULE_ANNOTATION)
      ?: declaration.getAnnotation(Identifiers.FqNames.REX_MODULE_ANNOTATION)
      ?: return

    val exported = members.of(declaration)
    trampolines.generate(declaration, exported)
    events.bind(declaration, exported.filterIsInstance<ExportedEvent>().filter { it.property.parent == declaration })
    val jsName = declaration.moduleJsName()
    definition.fill(
      define = inheritedOverride(declaration, Identifiers.Names.DEFINE_FUNCTION, symbols.functions.define),
      owner = declaration,
      jsName = jsName,
      exported = exported,
      sharedClasses = sharedClassesOf(declaration, annotation),
    )
    // The views, which the registry lists without defining the module.
    val views = viewsOf(declaration, annotation)
    val moduleViews = symbols.functions.moduleViews
    if (views.isNotEmpty() && moduleViews != null) {
      val function = inheritedOverride(declaration, Identifiers.Names.VIEWS_FUNCTION, moduleViews)
      function.body = irFactory.createSyntheticBlockBody().apply {
        statements += IrSyntheticReturnImpl(irBuiltIns.nothingType, function.symbol, symbols.viewTypeList(irBuiltIns, views))
      }
    }

    // Rex: the member table of what the Spec declares, read by the runtime in place of annotations and reflection.
    if (declaration.hasAnnotation(Identifiers.FqNames.REX_MODULE_ANNOTATION)) {
      val entries = rex.describe(declaration, jsName, exported)
      symbols.functions.rexMembers?.let { rexMembers ->
        definition.fillName(
          function = inheritedOverride(declaration, Identifiers.Names.REX_FUNCTION, rexMembers),
          owner = declaration,
          jsName = entries.joinToString("\n") { it.line() },
        )
      }
    }

    // Lets the registry register the module by name and define it only when JavaScript reads it.
    symbols
      .functions
      .moduleName
      ?.let { moduleName ->
      definition.fillName(
        function = inheritedOverride(
          declaration,
          Identifiers.Names.NAME_FUNCTION,
          moduleName
        ),
        owner = declaration,
        jsName = jsName,
      )
    }
  }

  private fun sharedClassesOf(
    moduleClass: IrClass,
    annotation: IrConstructorCall,
  ): List<ExportedSharedClass> {
    val nested = moduleClass.declarations
      .filterIsInstance<IrClass>()
      .filter { it.isSubclassOf(symbols.classes.sharedObject.owner) }

    val listed = annotation.classReferenceArgument(Identifiers.Names.ARG_CLASSES)

    return (nested + listed)
      .distinct()
      .filter { it.hasAnnotation(Identifiers.FqNames.SHARED_OBJECT_ANNOTATION) }
      .mapNotNull(sharedClasses::describe)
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

  /**
   * Turns the fake override of the `Module` member [name] - `define$ExpoModulesV2` or
   * `name$ExpoModulesV2` - into this module's own.
   */
  private fun inheritedOverride(
    moduleClass: IrClass,
    name: Name,
    overridden: IrSimpleFunctionSymbol,
  ): IrSimpleFunction {
    val function = moduleClass
      .declarations
      .filterIsInstance<IrSimpleFunction>()
      .firstOrNull { it.name == name }
      ?: error(
        "@ExpoModule: ${
          "${moduleClass.kotlinFqName} has no inherited $name; " +
            "the frontend should have rejected an @ExpoModule class that is not a Module"
        }"
      )

    function.isFakeOverride = false
    function.origin = IrDeclarationOrigin.GeneratedByPlugin(JSModuleKey)
    function.modality = Modality.FINAL
    function.overriddenSymbols = listOf(overridden)
    function.parameters
      .single { it.kind == IrParameterKind.DispatchReceiver }
      .type = moduleClass.defaultType
    return function
  }
}
