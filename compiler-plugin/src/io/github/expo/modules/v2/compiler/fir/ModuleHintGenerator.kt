package io.github.expo.modules.v2.compiler.fir

import io.github.expo.modules.v2.compiler.ExpoTypeIndexKey
import io.github.expo.modules.v2.compiler.Identifiers
import io.github.expo.modules.v2.compiler.ModuleHintKey
import org.jetbrains.kotlin.descriptors.ClassKind
import org.jetbrains.kotlin.descriptors.Modality
import org.jetbrains.kotlin.descriptors.Visibilities
import org.jetbrains.kotlin.fir.FirSession
import org.jetbrains.kotlin.fir.declarations.FirDeclarationOrigin
import org.jetbrains.kotlin.fir.extensions.ExperimentalTopLevelDeclarationsGenerationApi
import org.jetbrains.kotlin.fir.extensions.FirDeclarationGenerationExtension
import org.jetbrains.kotlin.fir.extensions.MemberGenerationContext
import org.jetbrains.kotlin.fir.extensions.predicateBasedProvider
import org.jetbrains.kotlin.fir.plugin.createConeType
import org.jetbrains.kotlin.fir.plugin.createConstructor
import org.jetbrains.kotlin.fir.plugin.createMemberFunction
import org.jetbrains.kotlin.fir.plugin.createTopLevelClass
import org.jetbrains.kotlin.fir.symbols.impl.FirClassLikeSymbol
import org.jetbrains.kotlin.fir.symbols.impl.FirClassSymbol
import org.jetbrains.kotlin.fir.symbols.impl.FirConstructorSymbol
import org.jetbrains.kotlin.fir.symbols.impl.FirNamedFunctionSymbol
import org.jetbrains.kotlin.fir.symbols.impl.FirRegularClassSymbol
import org.jetbrains.kotlin.fir.types.constructType
import org.jetbrains.kotlin.name.CallableId
import org.jetbrains.kotlin.name.ClassId
import org.jetbrains.kotlin.name.FqName
import org.jetbrains.kotlin.name.Name
import org.jetbrains.kotlin.name.SpecialNames

/**
 * Leaves a hint for every `@ExpoModule` this compilation declares, and one index of its
 * `@ExpoSharedObject`, `@Record`, `@Union` and `@ViewProps` classes:
 *
 * ```
 * package io.github.expo.modules.v2.hints
 *
 * interface expo_modules_v2demo_ExpoV2Demo_<hash> {     generated, : nothing
 *   fun module(): expo.modules.v2demo.ExpoV2Demo          abstract - the return type is the payload
 *   fun package_expo_2dfont()                             only with a [packageName] - the name is the payload
 * }
 *
 * object types_<hash> : ExpoTypeIndex() {               one per compilation that declares any
 *   override fun find(className: String): Any?            filled in IR: asks each package's lookup
 *   fun package_expo_2dfont()                             only with a [packageName]
 * }
 *
 * package expo.modules.v2demo                            and in each package that declares any:
 * object types$ExpoModulesV2$<hash> : ExpoTypeIndex() {
 *   override fun find(className: String): Any?            filled in IR: a `when` over the package's classes
 * }
 * ```
 *
 * The members are generated here rather than in IR, so they are in the declarations' Kotlin metadata
 * and a compilation that loads them from its classpath sees them. Each package's lookup sits in that
 * package so the JVM lets it name the package's private classes; see `ExpoTypeIndexIrTransformer`.
 */
@OptIn(ExperimentalTopLevelDeclarationsGenerationApi::class)
class ModuleHintGenerator(
  session: FirSession,
  packageName: String? = null,
) : FirDeclarationGenerationExtension(session) {
  private val packageMember: Name? = packageName?.let(Identifiers.Hints::packageMemberFor)

  /** Each module hint, with the module it names. */
  private val hints: Map<ClassId, FirRegularClassSymbol> by lazy {
    session.predicateBasedProvider
      .getSymbolsByPredicate(session.expoModulePredicates.predicate)
      .filterIsInstance<FirRegularClassSymbol>()
      .associateBy { Identifiers.Hints.classIdFor(it.classId) }
  }

  /** This compilation's shared object, record, union and view props classes. */
  private val indexedClasses: List<ClassId> by lazy {
    listOf(
      session.sharedObjectPredicates.lookupPredicate,
      session.recordPredicates.lookupPredicate,
      session.unionPredicates.lookupPredicate,
      session.viewPropsPredicates.lookupPredicate,
    ).asSequence()
      .flatMap { session.predicateBasedProvider.getSymbolsByPredicate(it) }
      .filterIsInstance<FirRegularClassSymbol>()
      .map { it.classId }
      .distinct()
      .sortedBy { it.asString() }.toList()
  }

  /**
   * The index of this compilation's classes, or null when it has none. Its name comes from the
   * classes it indexes, which no other compilation declares.
   */
  private val typeIndex: ClassId? by lazy {
    indexedClasses.takeIf { it.isNotEmpty() }?.let { classes ->
      Identifiers.Hints.typeIndexClassIdFor(classes.map { it.asString() })
    }
  }

  /** The lookup of each package that declares any of the classes, named after the compilation's index. */
  private val packageIndexes: Set<ClassId> by lazy {
    val index = typeIndex ?: return@lazy emptySet()
    indexedClasses
      .map { it.packageFqName }
      .toSet()
      .map { ClassId(it, Name.identifier(Identifiers.Literals.PACKAGE_TYPE_INDEX_PREFIX + index.shortClassName.asString())) }
      .toSet()
  }

  /*
   * Only the hints package needs announcing: a package's lookup sits in a package its classes already
   * make exist. This is also asked before the annotated classes can be listed, so it must not list them.
   */
  override fun hasPackage(packageFqName: FqName): Boolean =
    packageFqName == Identifiers.Hints.PACKAGE

  override fun getTopLevelClassIds(): Set<ClassId> = hints.keys + setOfNotNull(typeIndex) + packageIndexes

  override fun generateTopLevelClassLikeDeclaration(classId: ClassId): FirClassLikeSymbol<*>? = when (classId) {
    typeIndex, in packageIndexes -> createTopLevelClass(classId, ExpoTypeIndexKey, ClassKind.OBJECT) {
      superType(Identifiers.Classes.ExpoTypeIndex.createConeType(session))
    }.symbol

    in hints -> createTopLevelClass(classId, ModuleHintKey, ClassKind.INTERFACE).symbol
    else -> null
  }

  override fun generateConstructors(context: MemberGenerationContext): List<FirConstructorSymbol> {
    val owner = context.owner
    if (!owner.isTypeIndex()) {
      return emptyList()
    }
    // The backend writes the body.
    return listOf(
      createConstructor(owner, ExpoTypeIndexKey, isPrimary = true) {
        visibility = Visibilities.Private
      }.symbol,
    )
  }

  override fun getCallableNamesForClass(
    classSymbol: FirClassSymbol<*>,
    context: MemberGenerationContext,
  ): Set<Name> = when {
    classSymbol.isHint() -> setOfNotNull(Identifiers.Hints.MEMBER, packageMember)
    classSymbol.isTypeIndex() -> setOfNotNull(
      SpecialNames.INIT,
      Identifiers.Names.FIND,
      packageMember.takeIf { classSymbol.classId == typeIndex },
    )
    else -> emptySet()
  }

  override fun generateFunctions(
    callableId: CallableId,
    context: MemberGenerationContext?,
  ): List<FirNamedFunctionSymbol> {
    val owner = context?.owner ?: return emptyList()
    val unit = session.builtinTypes.unitType.coneType

    if (owner.isTypeIndex()) {
      val function = when (callableId.callableName) {
        // Concrete: the backend gives it an empty body. Only its name matters.
        packageMember -> createMemberFunction(owner, ExpoTypeIndexKey, packageMember, returnType = unit)

        Identifiers.Names.FIND -> createMemberFunction(
          owner,
          ExpoTypeIndexKey,
          Identifiers.Names.FIND,
          returnType = session.builtinTypes.nullableAnyType.coneType,
        ) {
          status { isOverride = true }
          valueParameter(Name.identifier(Identifiers.Literals.CLASS_NAME_PARAMETER), session.builtinTypes.stringType.coneType)
        }

        else -> return emptyList()
      }
      return listOf(function.symbol)
    }

    if (!owner.isHint()) {
      return emptyList()
    }
    if (callableId.callableName == packageMember) {
      val function = createMemberFunction(
        owner = owner,
        key = ModuleHintKey,
        name = packageMember,
        returnType = unit,
      ) {
        modality = Modality.ABSTRACT
      }
      return listOf(function.symbol)
    }
    if (callableId.callableName != Identifiers.Hints.MEMBER) {
      return emptyList()
    }
    val module = hints[owner.classId]
      ?: return emptyList()

    val function = createMemberFunction(
      owner,
      ModuleHintKey,
      Identifiers.Hints.MEMBER,
      returnType = module.constructType(
        emptyArray(),
        isMarkedNullable = false
      ),
    ) {
      modality = Modality.ABSTRACT
    }

    return listOf(function.symbol)
  }

  private fun FirClassSymbol<*>.isHint(): Boolean =
    (origin as? FirDeclarationOrigin.Plugin)?.key == ModuleHintKey

  private fun FirClassSymbol<*>.isTypeIndex(): Boolean =
    (origin as? FirDeclarationOrigin.Plugin)?.key == ExpoTypeIndexKey
}
