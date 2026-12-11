package io.github.expo.modules.v2.compiler.ir

import io.github.expo.modules.v2.compiler.Identifiers
import io.github.expo.modules.v2.compiler.JSModuleKey
import org.jetbrains.kotlin.backend.common.extensions.IrPluginContext
import org.jetbrains.kotlin.ir.IrElement
import org.jetbrains.kotlin.ir.declarations.IrClass
import org.jetbrains.kotlin.ir.declarations.IrParameterKind
import org.jetbrains.kotlin.ir.util.defaultType
import org.jetbrains.kotlin.ir.util.functions
import org.jetbrains.kotlin.ir.util.getAnnotation
import org.jetbrains.kotlin.ir.util.isInterface
import org.jetbrains.kotlin.ir.util.kotlinFqName
import org.jetbrains.kotlin.ir.util.parentAsClass
import org.jetbrains.kotlin.ir.visitors.IrVisitorVoid
import org.jetbrains.kotlin.ir.visitors.acceptChildrenVoid

/**
 * Fills the definition of every `@ExpoSharedObject` class - the nested object
 * `SharedObjectDefinition$ExpoModulesV2` that `ExpoDefinitionGenerator` declares:
 *
 * ```
 * object SharedObjectDefinition$ExpoModulesV2 : SharedObjectDefinition(Item::class.java, "Item", false) {
 *   override fun define(builder: ModuleBuilder) { builder.property(...); ... }
 * }
 * ```
 *
 * Nothing registers it when the class loads: `discoveredExpoTypes()` indexes it by class name,
 * and the registry looks it up there the first time it needs the class. The class keeps its
 * trampolines and `__construct$ExpoModulesV2`, which JNI calls.
 */
internal class ExpoSharedObjectIrTransformer(
  private val context: IrPluginContext,
  private val symbols: SymbolFinder,
  private val poet: TypeDescriptorPoet,
) : IrVisitorVoid() {
  private val irBuiltIns = context.irBuiltIns
  private val policy = TransportPolicy(context, symbols)
  private val members = ExportedMembers(policy)
  private val constructors = SharedClassExports(policy)
  private val descriptors = DescriptorFields(context, symbols, poet, JSModuleKey, isStatic = true)
  private val trampolines = ExportedTrampolines(context, symbols, poet, descriptors)
  private val events = EventBinder(symbols, poet, descriptors)
  private val definition = ModuleDefinitionPoet(context, symbols, poet, descriptors)

  override fun visitElement(element: IrElement) {
    element.acceptChildrenVoid(this)
  }

  override fun visitClass(declaration: IrClass) {
    declaration.acceptChildrenVoid(this)

    val annotation =
      declaration.getAnnotation(Identifiers.FqNames.SHARED_OBJECT_ANNOTATION) ?: return
    val jsName = annotation.stringArgument(Identifiers.Names.ARG_NAME)
      ?.takeIf { it.isNotEmpty() }
      ?: declaration.name.asString()

    val exported = members.of(declaration)
    trampolines.generate(declaration, exported)
    events.bind(declaration, exported.filterIsInstance<ExportedEvent>())
    constructors.constructorOf(declaration)?.let {
      trampolines.constructor(declaration, it)
    }

    val definitionObject = declaration.definitionObject(Identifiers.Names.SHARED_OBJECT_DEFINITION_OBJECT)
      ?: error(
        "@ExpoSharedObject ${declaration.kotlinFqName} has no generated definition - the frontend " +
          "should have rejected its shape"
      )
    context.fillDefinitionConstructor(
      definitionObject,
      symbols.constructors.sharedObjectDefinition,
      arguments = listOf(
        poet.javaClass(declaration.defaultType),
        poet.string(jsName),
        poet.boolean(reportsMemoryPressure(declaration)),
      ),
    )
    definition.fill(
      define = definitionObject.definitionFunction(Identifiers.Names.DEFINE),
      owner = declaration,
      exported = exported,
    )
  }

  /**
   * Whether [sharedClass] overrides `SharedObject.getAdditionalMemoryPressure`, itself or through a
   * base class. Every instance of a class that does not reports 0, so the native side skips asking.
   */
  private fun reportsMemoryPressure(sharedClass: IrClass): Boolean {
    val pressure = sharedClass.functions.single {
      it.name == Identifiers.Names.GET_ADDITIONAL_MEMORY_PRESSURE &&
        it.parameters.none { parameter -> parameter.kind == IrParameterKind.Regular }
    }
    // An inherited member is a fake override; follow it down the class chain to the body it runs.
    // An interface can declare the method too, but the class chain's body is the one that wins.
    val implementation = generateSequence(pressure) { function ->
      function.takeIf { it.isFakeOverride }
        ?.overriddenSymbols
        ?.map { it.owner }
        ?.firstOrNull { !it.parentAsClass.isInterface }
    }.last()
    return implementation.parentAsClass.symbol != symbols.classes.sharedObject
  }
}
