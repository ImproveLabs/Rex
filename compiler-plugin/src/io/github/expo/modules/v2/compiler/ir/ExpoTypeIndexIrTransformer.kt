package io.github.expo.modules.v2.compiler.ir

import io.github.expo.modules.v2.compiler.ExpoTypeIndexKey
import io.github.expo.modules.v2.compiler.Identifiers
import org.jetbrains.kotlin.backend.common.extensions.IrPluginContext
import org.jetbrains.kotlin.ir.declarations.IrClass
import org.jetbrains.kotlin.ir.declarations.IrDeclarationOrigin
import org.jetbrains.kotlin.ir.declarations.IrFile
import org.jetbrains.kotlin.ir.declarations.IrModuleFragment
import org.jetbrains.kotlin.ir.declarations.IrParameterKind
import org.jetbrains.kotlin.ir.declarations.IrSimpleFunction
import org.jetbrains.kotlin.ir.declarations.IrValueParameter
import org.jetbrains.kotlin.ir.expressions.IrExpression
import org.jetbrains.kotlin.ir.util.classId
import org.jetbrains.kotlin.ir.util.hasAnnotation
import org.jetbrains.kotlin.ir.util.kotlinFqName
import org.jetbrains.kotlin.ir.util.packageFqName
import org.jetbrains.kotlin.name.Name

/**
 * Fills a compilation's index of its shared object, record, union and view props classes, and the lookup of each
 * package that declares any - the objects `ModuleHintGenerator` declares:
 *
 * ```
 * package a                                          // the classes' own package
 * object types$ExpoModulesV2$types_<n>_<hash> : ExpoTypeIndex() {
 *   override fun find(className: String): Any? = when (className) {
 *     "a.Item" -> Item.SharedObjectDefinition$ExpoModulesV2
 *     "a.Point" -> Point.recordCodec$ExpoModulesV2
 *     "a.Shape" -> Shape.unionCodec$ExpoModulesV2
 *     "a.CardProps" -> CardProps.viewPropsDecoder$ExpoModulesV2
 *     else -> null
 *   }
 * }
 *
 * package io.github.expo.modules.v2.hints
 * object types_<n>_<hash> : ExpoTypeIndex() {
 *   override fun find(className: String): Any? = a.types$...find(className) ?: b.types$...find(className)
 * }
 * ```
 *
 * A package's lookup sits in that package because the JVM lets code there name the package's private
 * classes, which Kotlin compiles as package-private - Kotlin's own visibility rules would not let any
 * generated declaration name a private class from another file. The objects hold no state, so loading
 * one runs no user code. A branch reads its description only when it is taken, and every lookup
 * returns `Any?`, so neither creating an index nor verifying it loads a class it names.
 */
internal class ExpoTypeIndexIrTransformer(
  private val context: IrPluginContext,
  private val symbols: SymbolFinder,
  private val poet: TypeDescriptorPoet,
) {
  private val irBuiltIns = context.irBuiltIns

  fun transform(moduleFragment: IrModuleFragment) {
    val generated = generatedIndexesOf(moduleFragment)
    val index = generated.firstOrNull { it.isCompilationIndex() } ?: return
    val packageIndexes = generated.filterNot { it.isCompilationIndex() }

    val classesByPackage = moduleFragment.files
      .groupBy { it.packageFqName }
      .mapValues { (_, files) -> files.flatMap(::classesOf) }
    for (packageIndex in packageIndexes) {
      fillPackageIndex(packageIndex, classesByPackage[packageIndex.packageFqName].orEmpty())
    }

    context.fillDefinitionConstructor(index, symbols.constructors.expoTypeIndex, arguments = emptyList())
    val find = index.definitionFunction(Identifiers.Names.FIND)
    val className = find.parameters.single { it.kind == IrParameterKind.Regular }
    context.fillReturning(
      find,
      firstFound(find, packageIndexes.map { packageIndex -> findIn(packageIndex, className) }),
    )

    // The package marker only has to exist.
    index.declarations
      .filterIsInstance<IrSimpleFunction>()
      .filter { Identifiers.Hints.packageNameOf(it.name) != null }
      .forEach { it.body = context.irFactory.createSyntheticBlockBody() }
  }

  /** `override fun find(className: String): Any? = when (className) { ... else -> null }` */
  private fun fillPackageIndex(packageIndex: IrClass, classes: List<IrClass>) {
    context.fillDefinitionConstructor(packageIndex, symbols.constructors.expoTypeIndex, arguments = emptyList())
    val find = packageIndex.definitionFunction(Identifiers.Names.FIND)
    val className = find.parameters.single { it.kind == IrParameterKind.Regular }

    val lookup = IrSyntheticWhenImpl(irBuiltIns.anyNType).apply {
      for (klass in classes) {
        val description = descriptionOf(klass) ?: continue
        branches += IrSyntheticBranchImpl(
          condition = IrSyntheticCallImpl(irBuiltIns.booleanType, irBuiltIns.eqeqSymbol).apply {
            arguments[0] = className.get()
            arguments[1] = poet.string(binaryNameOf(klass))
          },
          result = description,
        )
      }
      branches += IrSyntheticElseBranchImpl(
        condition = IrSyntheticConstImpl.boolean(irBuiltIns.booleanType, true),
        result = IrSyntheticConstImpl.constNull(irBuiltIns.anyNType),
      )
    }
    context.fillReturning(find, lookup)
  }

  /** The annotated classes declared in [file], nested ones included. Local classes cannot be named from outside. */
  private fun classesOf(file: IrFile): List<IrClass> {
    val found = mutableListOf<IrClass>()
    fun visit(klass: IrClass) {
      found += klass
      klass.declarations.filterIsInstance<IrClass>().forEach(::visit)
    }
    file.declarations.filterIsInstance<IrClass>().forEach(::visit)
    return found
  }

  /**
   * What the index hands back for [klass]: a shared object's definition object, a record's or a
   * union's codec, or a view props class's decoder. Null for any other class, and for one the plugin
   * made nothing for - a shape its checker reports.
   */
  private fun descriptionOf(klass: IrClass): IrExpression? = when {
    klass.hasAnnotation(Identifiers.Classes.ExpoSharedObjectAnnotation) ->
      klass.definitionObject(Identifiers.Names.SHARED_OBJECT_DEFINITION_OBJECT)?.let { objectValue(it.symbol) }

    klass.hasAnnotation(Identifiers.Classes.RecordAnnotation) ->
      readCompanionProperty(klass, Identifiers.Names.CODEC_PROPERTY)

    klass.hasAnnotation(Identifiers.Classes.UnionAnnotation) ->
      readCompanionProperty(klass, Identifiers.Names.UNION_CODEC_PROPERTY)

    klass.hasAnnotation(Identifiers.Classes.ViewPropsAnnotation) ->
      readCompanionProperty(klass, Identifiers.Names.VIEW_PROPS_DECODER_PROPERTY)

    else -> null
  }

  /** `lookups[0] ?: lookups[1] ?: ... ?: null` */
  private fun firstFound(owner: IrSimpleFunction, lookups: List<IrExpression>): IrExpression {
    if (lookups.isEmpty()) {
      return IrSyntheticConstImpl.constNull(irBuiltIns.anyNType)
    }
    val first = lookups.first()
    if (lookups.size == 1) {
      return first
    }
    val found = buildSyntheticVariable(
      parent = owner,
      origin = IrDeclarationOrigin.IR_TEMPORARY_VARIABLE,
      name = Name.identifier("found${lookups.size}"),
      type = irBuiltIns.anyNType,
    ).apply { initializer = first }
    val isNull = IrSyntheticCallImpl(irBuiltIns.booleanType, irBuiltIns.eqeqSymbol).apply {
      arguments[0] = found.get()
      arguments[1] = IrSyntheticConstImpl.constNull(irBuiltIns.anyNType)
    }
    return IrSyntheticBlockImpl(
      type = irBuiltIns.anyNType,
      statements = listOf(
        found,
        IrSyntheticWhenImpl(irBuiltIns.anyNType).apply {
          branches += IrSyntheticBranchImpl(isNull, firstFound(owner, lookups.drop(1)))
          branches += IrSyntheticElseBranchImpl(IrSyntheticConstImpl.boolean(irBuiltIns.booleanType, true), found.get())
        },
      ),
    )
  }

  /** `packageIndex.find(className)` */
  private fun findIn(packageIndex: IrClass, className: IrValueParameter): IrExpression =
    callOn(
      packageIndex.definitionFunction(Identifiers.Names.FIND).symbol,
      objectValue(packageIndex.symbol),
      listOf(className.get()),
      returnType = irBuiltIns.anyNType,
    )

  companion object {
    /** The compilation's index `ModuleHintGenerator` declared in [moduleFragment], or null when there is none. */
    fun typeIndexOf(moduleFragment: IrModuleFragment): IrClass? =
      generatedIndexesOf(moduleFragment).firstOrNull { it.isCompilationIndex() }

    private fun generatedIndexesOf(moduleFragment: IrModuleFragment): List<IrClass> =
      moduleFragment.files
        .flatMap { it.declarations }
        .filterIsInstance<IrClass>()
        .filter { (it.origin as? IrDeclarationOrigin.GeneratedByPlugin)?.pluginKey == ExpoTypeIndexKey }

    /** The compilation's index sits with the hints; each package's lookup, in its package. */
    private fun IrClass.isCompilationIndex(): Boolean = packageFqName == Identifiers.Hints.PACKAGE

    /** The name `Class.getName` gives [klass]: its package, then its classes joined with `$`. */
    fun binaryNameOf(klass: IrClass): String {
      val classId = checkNotNull(klass.classId) { "${klass.kotlinFqName} has no class id" }
      val relative = classId.relativeClassName.asString().replace('.', '$')
      return if (classId.packageFqName.isRoot) relative else "${classId.packageFqName.asString()}.$relative"
    }
  }
}
