package io.github.expo.modules.v2.compiler.fir

import io.github.expo.modules.v2.compiler.ExpoDefinitionKey
import io.github.expo.modules.v2.compiler.Identifiers
import org.jetbrains.kotlin.descriptors.ClassKind
import org.jetbrains.kotlin.descriptors.Modality
import org.jetbrains.kotlin.descriptors.Visibilities
import org.jetbrains.kotlin.fir.FirSession
import org.jetbrains.kotlin.fir.declarations.FirDeclarationOrigin
import org.jetbrains.kotlin.fir.extensions.FirDeclarationGenerationExtension
import org.jetbrains.kotlin.fir.extensions.MemberGenerationContext
import org.jetbrains.kotlin.fir.extensions.NestedClassGenerationContext
import org.jetbrains.kotlin.fir.plugin.createConeType
import org.jetbrains.kotlin.fir.plugin.createConstructor
import org.jetbrains.kotlin.fir.plugin.createMemberFunction
import org.jetbrains.kotlin.fir.plugin.createNestedClass
import org.jetbrains.kotlin.fir.symbols.impl.FirClassLikeSymbol
import org.jetbrains.kotlin.fir.symbols.impl.FirClassSymbol
import org.jetbrains.kotlin.fir.symbols.impl.FirConstructorSymbol
import org.jetbrains.kotlin.fir.symbols.impl.FirNamedFunctionSymbol
import org.jetbrains.kotlin.fir.symbols.impl.FirRegularClassSymbol
import org.jetbrains.kotlin.fir.types.ConeKotlinType
import org.jetbrains.kotlin.fir.types.constructType
import org.jetbrains.kotlin.name.CallableId
import org.jetbrains.kotlin.name.ClassId
import org.jetbrains.kotlin.name.Name
import org.jetbrains.kotlin.name.SpecialNames
import org.jetbrains.kotlin.name.StandardClassIds

/**
 * Declares the definition of every `@ExpoModule`, `@ExpoView` and `@ExpoSharedObject` class, as a
 * public nested object - outside the instance, so the registry, discovery and other definitions read
 * it from the class alone:
 *
 * ```
 * Showcase                                         @ExpoModule
 * └── object ModuleDefinition$ExpoModulesV2        : ModuleDefinition<Showcase>
 *     ├── createModule(): Showcase                 Showcase(), or the object itself
 *     ├── views(): List<ViewDefinition>            the views' own definitions
 *     └── define(builder: ModuleBuilder)           the exports
 *
 * CardView                                         @ExpoView
 * └── object ViewDefinition$ExpoModulesV2          : ViewDefinition
 *     └── createView(context: Any): Any            CardView(context as Context)
 *
 * Item                                             @ExpoSharedObject
 * └── object SharedObjectDefinition$ExpoModulesV2  : SharedObjectDefinition
 *     └── define(builder: ModuleBuilder)           the exports
 * ```
 *
 * Public, and declared here rather than in IR, so the objects are in the class's metadata and a later
 * compilation - the app's `discoveredExpoPackages()`, or a module listing a view from a library - can
 * name them. The backend fills the bodies. A declaration of a shape its checker rejects gets nothing,
 * so no generated member can trip over it.
 */
class ExpoDefinitionGenerator(session: FirSession) : FirDeclarationGenerationExtension(session) {
  private enum class Kind(val objectName: Name) {
    MODULE(Identifiers.Names.MODULE_DEFINITION_OBJECT),
    VIEW(Identifiers.Names.VIEW_DEFINITION_OBJECT),
    SHARED_OBJECT(Identifiers.Names.SHARED_OBJECT_DEFINITION_OBJECT),
  }

  override fun getNestedClassifiersNames(
    classSymbol: FirClassSymbol<*>,
    context: NestedClassGenerationContext,
  ): Set<Name> = setOfNotNull(classSymbol.definitionKind()?.objectName)

  override fun generateNestedClassLikeDeclaration(
    owner: FirClassSymbol<*>,
    name: Name,
    context: NestedClassGenerationContext,
  ): FirClassLikeSymbol<*>? {
    val kind = owner.definitionKind()?.takeIf { it.objectName == name } ?: return null
    return createNestedClass(owner, name, ExpoDefinitionKey, ClassKind.OBJECT) {
      visibility = Visibilities.Public
      superType(supertypeOf(kind, owner))
    }.symbol
  }

  override fun generateConstructors(context: MemberGenerationContext): List<FirConstructorSymbol> {
    val owner = context.owner
    if (owner.generatedKind() == null) {
      return emptyList()
    }
    // The backend writes the body: the superclass takes the definition's name, class and so on.
    return listOf(
      createConstructor(owner, ExpoDefinitionKey, isPrimary = true) {
        visibility = Visibilities.Private
      }.symbol,
    )
  }

  override fun getCallableNamesForClass(
    classSymbol: FirClassSymbol<*>,
    context: MemberGenerationContext,
  ): Set<Name> = when (classSymbol.generatedKind()) {
    Kind.MODULE -> setOf(
      SpecialNames.INIT,
      Identifiers.Names.CREATE_MODULE,
      Identifiers.Names.VIEWS,
      Identifiers.Names.DEFINE,
    )

    Kind.VIEW -> setOf(SpecialNames.INIT, Identifiers.Names.CREATE_VIEW)
    Kind.SHARED_OBJECT -> setOf(SpecialNames.INIT, Identifiers.Names.DEFINE)
    null -> emptySet()
  }

  override fun generateFunctions(
    callableId: CallableId,
    context: MemberGenerationContext?,
  ): List<FirNamedFunctionSymbol> {
    val owner = context?.owner ?: return emptyList()
    val kind = owner.generatedKind() ?: return emptyList()
    val declaring = owner.getContainingDeclarationSymbol() ?: return emptyList()
    val unit = session.builtinTypes.unitType.coneType
    val any = session.builtinTypes.anyType.coneType

    val function = when (kind to callableId.callableName) {
      Kind.MODULE to Identifiers.Names.CREATE_MODULE ->
        override(owner, Identifiers.Names.CREATE_MODULE, typeOf(declaring))

      Kind.MODULE to Identifiers.Names.VIEWS ->
        override(owner, Identifiers.Names.VIEWS, coneType(StandardClassIds.List, coneType(Identifiers.Classes.ViewDefinition)))

      Kind.MODULE to Identifiers.Names.DEFINE, Kind.SHARED_OBJECT to Identifiers.Names.DEFINE ->
        override(owner, Identifiers.Names.DEFINE, unit, Identifiers.Literals.BUILDER_PARAMETER to coneType(Identifiers.Classes.ModuleBuilder))

      Kind.VIEW to Identifiers.Names.CREATE_VIEW ->
        override(owner, Identifiers.Names.CREATE_VIEW, any, "context" to any)

      else -> return emptyList()
    }
    return listOf(function)
  }

  private fun override(
    owner: FirClassSymbol<*>,
    name: Name,
    returnType: ConeKotlinType,
    vararg parameters: Pair<String, ConeKotlinType>,
  ): FirNamedFunctionSymbol =
    createMemberFunction(owner, ExpoDefinitionKey, name, returnType) {
      status { isOverride = true }
      for ((parameterName, type) in parameters) {
        valueParameter(Name.identifier(parameterName), type)
      }
    }.symbol

  private fun supertypeOf(kind: Kind, owner: FirClassSymbol<*>): ConeKotlinType = when (kind) {
    Kind.MODULE -> coneType(Identifiers.Classes.ModuleDefinition, typeOf(owner))
    Kind.VIEW -> coneType(Identifiers.Classes.ViewDefinition)
    Kind.SHARED_OBJECT -> coneType(Identifiers.Classes.SharedObjectDefinition)
  }

  /**
   * The definition this user class gets, or null. A class marked both `@ExpoModule` and
   * `@ExpoSharedObject` is reported by the checkers and gets neither.
   */
  private fun FirClassSymbol<*>.definitionKind(): Kind? {
    if (isGeneratedByUs() || !canNestAnObject()) {
      return null
    }
    val module = isExpoModule(session)
    val sharedObject = hasExpoSharedObjectAnnotation(session)
    return when {
      module && sharedObject -> null
      module && isConcrete(allowObject = true) -> Kind.MODULE
      sharedObject && isConcrete(allowObject = false) -> Kind.SHARED_OBJECT
      isExpoView(session) && canCarryAViewDefinition(session) -> Kind.VIEW
      else -> null
    }
  }

  /** Which definition this is, when it is one of the objects declared here. */
  private fun FirClassSymbol<*>.generatedKind(): Kind? {
    if (!isGeneratedByUs()) {
      return null
    }
    return Kind.entries.firstOrNull { it.objectName == name }
  }

  private fun FirClassSymbol<*>.isGeneratedByUs(): Boolean =
    (origin as? FirDeclarationOrigin.Plugin)?.key == ExpoDefinitionKey

  /** An object cannot be nested in an inner or local class. */
  private fun FirClassSymbol<*>.canNestAnObject(): Boolean {
    val regular = this as? FirRegularClassSymbol ?: return false
    return !regular.rawStatus.isInner && !regular.classId.isLocal
  }

  /** A class the definition can create, or describe: not abstract, sealed or generic. */
  private fun FirClassSymbol<*>.isConcrete(allowObject: Boolean): Boolean {
    val regular = this as? FirRegularClassSymbol ?: return false
    val kindAllowed = classKind == ClassKind.CLASS || (allowObject && classKind == ClassKind.OBJECT)
    val modality = regular.rawStatus.modality
    return kindAllowed &&
      typeParameterSymbols.isEmpty() &&
      modality != Modality.ABSTRACT &&
      modality != Modality.SEALED
  }

  private fun FirClassSymbol<*>.getContainingDeclarationSymbol(): FirClassSymbol<*>? =
    containingClass() as? FirClassSymbol<*>

  private fun typeOf(owner: FirClassSymbol<*>): ConeKotlinType =
    owner.constructType(emptyArray(), isMarkedNullable = false)

  private fun coneType(classId: ClassId, vararg arguments: ConeKotlinType): ConeKotlinType =
    classId.createConeType(session, arrayOf(*arguments))
}
