package io.github.expo.modules.v2.compiler.fir

import io.github.expo.modules.v2.compiler.Identifiers
import io.github.expo.modules.v2.compiler.ViewPropsKey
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
import org.jetbrains.kotlin.fir.types.ConeKotlinType
import org.jetbrains.kotlin.fir.types.constructType
import org.jetbrains.kotlin.name.CallableId
import org.jetbrains.kotlin.name.ClassId
import org.jetbrains.kotlin.name.Name
import org.jetbrains.kotlin.name.SpecialNames

/**
 * Declares the decoder of a `@ViewProps` class:
 *
 * ```
 * CardProps                                   the user's class, + Cloneable (ViewPropsSupertypeGenerator)
 * ├── ViewPropsDecoder$ExpoModulesV2          generated, private, : GeneratedViewPropsDecoder<CardProps>
 * │   ├── <init>()
 * │   ├── defaults(): CardProps                override
 * │   ├── changedMask(old, new, out)           override
 * │   └── applyTouched(base, input): CardProps override
 * └── Companion                               the user's, or generated when absent
 *     └── viewPropsDecoder$ExpoModulesV2: ViewPropsDecoder<CardProps>
 * ```
 *
 * The members that read and write the props' fields, `applyTouched$ExpoModulesV2` and
 * `changedMask$ExpoModulesV2`, are added to `CardProps` in IR only: nothing outside the class calls
 * them but its own decoder.
 */
class ViewPropsDecoderGenerator(session: FirSession) : FirDeclarationGenerationExtension(session) {
  override fun getNestedClassifiersNames(
    classSymbol: FirClassSymbol<*>,
    context: NestedClassGenerationContext,
  ): Set<Name> {
    if (!classSymbol.carriesADecoder()) {
      return emptySet()
    }

    return buildSet {
      add(Identifiers.Names.VIEW_PROPS_DECODER_CLASS)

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
    if (!owner.carriesADecoder()) {
      return null
    }

    return when (name) {
      Identifiers.Names.VIEW_PROPS_DECODER_CLASS ->
        createNestedClass(owner, name, ViewPropsKey, ClassKind.CLASS) {
          visibility = Visibilities.Private
          superType(coneType(Identifiers.Classes.GeneratedViewPropsDecoder, propsType(owner)))
        }.symbol

      SpecialNames.DEFAULT_NAME_FOR_COMPANION_OBJECT ->
        createCompanionObject(owner, ViewPropsKey).symbol

      else -> null
    }
  }

  override fun generateConstructors(context: MemberGenerationContext): List<FirConstructorSymbol> {
    val owner = context.owner
    return when {
      owner.isGeneratedDecoderClass() ->
        listOf(createConstructor(owner, ViewPropsKey, isPrimary = true).symbol)

      owner.isGeneratedByUs() && owner.isCompanion ->
        listOf(createDefaultPrivateConstructor(owner, ViewPropsKey).symbol)

      else -> emptyList()
    }
  }

  override fun getCallableNamesForClass(
    classSymbol: FirClassSymbol<*>,
    context: MemberGenerationContext,
  ): Set<Name> = when {
    classSymbol.isGeneratedDecoderClass() -> setOf(
      SpecialNames.INIT,
      Identifiers.Names.DEFAULTS,
      Identifiers.Names.CHANGED_MASK,
      Identifiers.Names.APPLY_TOUCHED,
    )

    classSymbol.isCompanionOfViewProps() -> buildSet {
      add(Identifiers.Names.VIEW_PROPS_DECODER_PROPERTY)
      // A user-declared companion already has its own constructor.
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
    if (!owner.isCompanionOfViewProps() || callableId.callableName != Identifiers.Names.VIEW_PROPS_DECODER_PROPERTY) {
      return emptyList()
    }

    val props = owner.containingClass() as? FirClassSymbol<*> ?: return emptyList()
    return listOf(
      createMemberProperty(
        owner,
        ViewPropsKey,
        name = Identifiers.Names.VIEW_PROPS_DECODER_PROPERTY,
        returnType = coneType(Identifiers.Classes.ViewPropsDecoder, propsType(props)),
      ).symbol,
    )
  }

  override fun generateFunctions(
    callableId: CallableId,
    context: MemberGenerationContext?,
  ): List<FirNamedFunctionSymbol> {
    val owner = context?.owner ?: return emptyList()
    if (!owner.isGeneratedDecoderClass()) {
      return emptyList()
    }

    val props = owner.containingClass() as? FirClassSymbol<*> ?: return emptyList()
    val propsType = propsType(props)

    val function = when (callableId.callableName) {
      Identifiers.Names.DEFAULTS ->
        createMemberFunction(owner, ViewPropsKey, Identifiers.Names.DEFAULTS, returnType = propsType) {
          status { isOverride = true }
        }

      Identifiers.Names.CHANGED_MASK ->
        createMemberFunction(
          owner,
          ViewPropsKey,
          Identifiers.Names.CHANGED_MASK,
          returnType = session.builtinTypes.unitType.coneType,
        ) {
          status { isOverride = true }
          valueParameter(Name.identifier("old"), propsType)
          valueParameter(Name.identifier("new"), propsType)
          valueParameter(Name.identifier("out"), coneType(Identifiers.Classes.PropsMask))
        }

      Identifiers.Names.APPLY_TOUCHED ->
        createMemberFunction(owner, ViewPropsKey, Identifiers.Names.APPLY_TOUCHED, returnType = propsType) {
          visibility = Visibilities.Protected
          status { isOverride = true }
          valueParameter(Name.identifier("base"), propsType)
          valueParameter(Name.identifier("input"), coneType(Identifiers.Classes.ViewPropsInput))
        }

      else -> return emptyList()
    }
    return listOf(function.symbol)
  }

  private fun FirClassSymbol<*>.carriesADecoder(): Boolean =
    isViewProps(session) && canCarryAViewPropsDecoder(session)

  private fun FirClassSymbol<*>.isGeneratedByUs(): Boolean =
    (origin as? FirDeclarationOrigin.Plugin)?.key == ViewPropsKey

  private fun FirClassSymbol<*>.isGeneratedDecoderClass(): Boolean =
    isGeneratedByUs() && name == Identifiers.Names.VIEW_PROPS_DECODER_CLASS

  private fun FirClassSymbol<*>.isCompanionOfViewProps(): Boolean {
    if (!isCompanion) {
      return false
    }
    val containing = containingClass() as? FirClassSymbol<*> ?: return false
    return containing.carriesADecoder()
  }

  private fun propsType(props: FirClassSymbol<*>): ConeKotlinType =
    props.constructType(emptyArray(), isMarkedNullable = false)

  private fun coneType(classId: ClassId, vararg arguments: ConeKotlinType): ConeKotlinType =
    classId.createConeType(session, arrayOf(*arguments))
}
