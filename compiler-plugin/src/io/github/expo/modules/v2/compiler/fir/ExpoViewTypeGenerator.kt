package io.github.expo.modules.v2.compiler.fir

import io.github.expo.modules.v2.compiler.ExpoViewKey
import io.github.expo.modules.v2.compiler.Identifiers
import org.jetbrains.kotlin.descriptors.ClassKind
import org.jetbrains.kotlin.descriptors.Visibilities
import org.jetbrains.kotlin.fir.FirSession
import org.jetbrains.kotlin.fir.declarations.FirDeclarationOrigin
import org.jetbrains.kotlin.fir.declarations.utils.isCompanion
import org.jetbrains.kotlin.fir.extensions.FirDeclarationGenerationExtension
import org.jetbrains.kotlin.fir.extensions.MemberGenerationContext
import org.jetbrains.kotlin.fir.extensions.NestedClassGenerationContext
import org.jetbrains.kotlin.fir.plugin.createCompanionObject
import org.jetbrains.kotlin.fir.plugin.createConeType
import org.jetbrains.kotlin.fir.plugin.createConstructor
import org.jetbrains.kotlin.fir.plugin.createDefaultPrivateConstructor
import org.jetbrains.kotlin.fir.plugin.createMemberFunction
import org.jetbrains.kotlin.fir.plugin.createMemberProperty
import org.jetbrains.kotlin.fir.plugin.createNestedClass
import org.jetbrains.kotlin.fir.symbols.impl.FirClassLikeSymbol
import org.jetbrains.kotlin.fir.symbols.impl.FirClassSymbol
import org.jetbrains.kotlin.fir.symbols.impl.FirConstructorSymbol
import org.jetbrains.kotlin.fir.symbols.impl.FirNamedFunctionSymbol
import org.jetbrains.kotlin.fir.symbols.impl.FirPropertySymbol
import org.jetbrains.kotlin.fir.symbols.impl.FirRegularClassSymbol
import org.jetbrains.kotlin.name.CallableId
import org.jetbrains.kotlin.name.Name
import org.jetbrains.kotlin.name.SpecialNames

/**
 * Declares the view type of an `@ExpoView` class:
 *
 * ```
 * CardView                                 the user's class, : ExpoNativeView<CardProps>
 * ├── ViewType$ExpoModulesV2               generated, private, : ViewType
 * │   ├── <init>()                         super("CardView", CardProps' decoder)
 * │   └── createView(context: Any): Any    override, CardView(context as Context)
 * └── Companion                            the user's, or generated when absent
 *     └── viewType$ExpoModulesV2: ViewType
 * ```
 *
 * `ViewType` is not generic, so nothing here needs the props class, which only the resolved
 * supertypes of the view name. The backend finds it and fills the bodies.
 */
class ExpoViewTypeGenerator(session: FirSession) : FirDeclarationGenerationExtension(session) {
  override fun getNestedClassifiersNames(
    classSymbol: FirClassSymbol<*>,
    context: NestedClassGenerationContext,
  ): Set<Name> {
    if (!classSymbol.carriesAViewType()) {
      return emptySet()
    }

    return buildSet {
      add(Identifiers.Names.VIEW_TYPE_CLASS)
      if ((classSymbol as? FirRegularClassSymbol)?.companionObjectSymbol == null) {
        add(SpecialNames.DEFAULT_NAME_FOR_COMPANION_OBJECT)
      }
    }
  }

  override fun generateNestedClassLikeDeclaration(
    owner: FirClassSymbol<*>,
    name: Name,
    context: NestedClassGenerationContext,
  ): FirClassLikeSymbol<*>? {
    if (!owner.carriesAViewType()) {
      return null
    }

    return when (name) {
      Identifiers.Names.VIEW_TYPE_CLASS ->
        createNestedClass(owner, name, ExpoViewKey, ClassKind.CLASS) {
          visibility = Visibilities.Private
          superType(Identifiers.Classes.ViewType.createConeType(session))
        }.symbol

      SpecialNames.DEFAULT_NAME_FOR_COMPANION_OBJECT ->
        createCompanionObject(owner, ExpoViewKey).symbol

      else -> null
    }
  }

  override fun generateConstructors(context: MemberGenerationContext): List<FirConstructorSymbol> {
    val owner = context.owner
    return when {
      owner.isGeneratedViewTypeClass() ->
        listOf(createConstructor(owner, ExpoViewKey, isPrimary = true).symbol)

      owner.isGeneratedByUs() && owner.isCompanion ->
        listOf(createDefaultPrivateConstructor(owner, ExpoViewKey).symbol)

      else -> emptyList()
    }
  }

  override fun getCallableNamesForClass(
    classSymbol: FirClassSymbol<*>,
    context: MemberGenerationContext,
  ): Set<Name> = when {
    classSymbol.isGeneratedViewTypeClass() -> setOf(SpecialNames.INIT, Identifiers.Names.CREATE_VIEW)

    classSymbol.isCompanionOfExpoView() -> buildSet {
      add(Identifiers.Names.VIEW_TYPE_PROPERTY)
      if (classSymbol.isGeneratedByUs()) {
        add(SpecialNames.INIT)
      }
    }

    else -> emptySet()
  }

  override fun generateProperties(
    callableId: CallableId,
    context: MemberGenerationContext?,
  ): List<FirPropertySymbol> {
    val owner = context?.owner ?: return emptyList()
    if (!owner.isCompanionOfExpoView() || callableId.callableName != Identifiers.Names.VIEW_TYPE_PROPERTY) {
      return emptyList()
    }

    return listOf(
      createMemberProperty(
        owner,
        ExpoViewKey,
        name = Identifiers.Names.VIEW_TYPE_PROPERTY,
        returnType = Identifiers.Classes.ViewType.createConeType(session),
      ).symbol,
    )
  }

  override fun generateFunctions(
    callableId: CallableId,
    context: MemberGenerationContext?,
  ): List<FirNamedFunctionSymbol> {
    val owner = context?.owner ?: return emptyList()
    if (!owner.isGeneratedViewTypeClass() || callableId.callableName != Identifiers.Names.CREATE_VIEW) {
      return emptyList()
    }

    val any = session.builtinTypes.anyType.coneType
    return listOf(
      createMemberFunction(owner, ExpoViewKey, Identifiers.Names.CREATE_VIEW, returnType = any) {
        status { isOverride = true }
        valueParameter(Name.identifier("context"), any)
      }.symbol,
    )
  }

  private fun FirClassSymbol<*>.carriesAViewType(): Boolean =
    isExpoView(session) && canCarryAViewType(session)

  private fun FirClassSymbol<*>.isGeneratedByUs(): Boolean =
    (origin as? FirDeclarationOrigin.Plugin)?.key == ExpoViewKey

  private fun FirClassSymbol<*>.isGeneratedViewTypeClass(): Boolean =
    isGeneratedByUs() && name == Identifiers.Names.VIEW_TYPE_CLASS

  private fun FirClassSymbol<*>.isCompanionOfExpoView(): Boolean {
    if (!isCompanion) {
      return false
    }
    val containing = containingClass() as? FirClassSymbol<*> ?: return false
    return containing.carriesAViewType()
  }
}
