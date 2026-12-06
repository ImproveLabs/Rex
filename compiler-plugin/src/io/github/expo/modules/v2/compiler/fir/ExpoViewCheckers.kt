package io.github.expo.modules.v2.compiler.fir

import io.github.expo.modules.v2.compiler.Identifiers
import io.github.expo.modules.v2.compiler.fir.diagnostics.ExpoViewDiagnostics
import org.jetbrains.kotlin.descriptors.ClassKind
import org.jetbrains.kotlin.descriptors.Modality
import org.jetbrains.kotlin.diagnostics.DiagnosticReporter
import org.jetbrains.kotlin.diagnostics.reportOn
import org.jetbrains.kotlin.fir.FirSession
import org.jetbrains.kotlin.fir.analysis.checkers.context.CheckerContext
import org.jetbrains.kotlin.fir.analysis.checkers.declaration.DeclarationCheckers
import org.jetbrains.kotlin.fir.analysis.checkers.declaration.FirRegularClassChecker
import org.jetbrains.kotlin.fir.analysis.extensions.FirAdditionalCheckersExtension
import org.jetbrains.kotlin.fir.declarations.FirConstructor
import org.jetbrains.kotlin.fir.declarations.FirRegularClass
import org.jetbrains.kotlin.fir.declarations.getAnnotationByClassId
import org.jetbrains.kotlin.fir.declarations.utils.isInner
import org.jetbrains.kotlin.fir.declarations.utils.isLocal
import org.jetbrains.kotlin.fir.resolve.providers.symbolProvider
import org.jetbrains.kotlin.fir.symbols.impl.FirRegularClassSymbol
import org.jetbrains.kotlin.fir.symbols.impl.FirTypeParameterSymbol
import org.jetbrains.kotlin.fir.types.ConeClassLikeType
import org.jetbrains.kotlin.fir.types.ConeKotlinType
import org.jetbrains.kotlin.fir.types.ConeTypeParameterType
import org.jetbrains.kotlin.fir.types.classId
import org.jetbrains.kotlin.fir.types.type
import org.jetbrains.kotlin.name.ClassId

/**
 * Frontend validation for `@ExpoView`, and for the views an `@ExpoModule` lists.
 */
class ExpoViewCheckers(session: FirSession) : FirAdditionalCheckersExtension(session) {
  override val declarationCheckers: DeclarationCheckers = object : DeclarationCheckers() {
    override val regularClassCheckers: Set<FirRegularClassChecker> = setOf(ExpoViewClassChecker, ModuleViewsChecker)
  }

  private object ExpoViewClassChecker : ExpoDeclarationChecker<FirRegularClass>() {
    override fun checkDeclaration(
      declaration: FirRegularClass,
      context: CheckerContext,
      reporter: DiagnosticReporter,
    ) {
      val session = context.session
      if (!declaration.symbol.isExpoView(session)) {
        return
      }

      val rejected = when {
        declaration.classKind != ClassKind.CLASS -> "not a class"
        declaration.status.modality == Modality.ABSTRACT -> "an abstract class"
        declaration.status.modality == Modality.SEALED -> "a sealed class"
        declaration.isInner -> "an inner class"
        declaration.isLocal -> "a local class"
        declaration.typeParameters.isNotEmpty() -> "a generic class"
        declaration.symbol.isViewProps(session) -> "a @ViewProps class"
        declaration.symbol.isRecord(session) -> "an @Record class"
        else -> null
      }
      if (rejected != null) {
        reporter.reportOn(declaration.source, ExpoViewDiagnostics.EXPO_VIEW_ON_UNSUPPORTED_DECLARATION, rejected, context)
        return
      }

      val props = declaration.symbol.nativeViewProps(session)
      if (props == null) {
        reporter.reportOn(declaration.source, ExpoViewDiagnostics.EXPO_VIEW_NOT_A_NATIVE_VIEW, context)
        return
      }
      val propsClass = props.type?.classId?.let(session::regularClass)
      if (propsClass == null || !propsClass.isViewProps(session)) {
        reporter.reportOn(
          declaration.source,
          ExpoViewDiagnostics.EXPO_VIEW_PROPS_NOT_VIEW_PROPS,
          props.type?.classId?.shortClassName?.asString() ?: "the type argument",
          context,
        )
      }

      val contextConstructors = declaration.declarations
        .filterIsInstance<FirConstructor>()
        .count { it.valueParameters.size == 1 }
      if (contextConstructors != 1) {
        reporter.reportOn(declaration.source, ExpoViewDiagnostics.EXPO_VIEW_WITHOUT_CONTEXT_CONSTRUCTOR, context)
      }
    }
  }

  private object ModuleViewsChecker : ExpoDeclarationChecker<FirRegularClass>() {
    override fun checkDeclaration(
      declaration: FirRegularClass,
      context: CheckerContext,
      reporter: DiagnosticReporter,
    ) {
      val session = context.session
      val annotation = declaration.symbol.expoModuleAnnotation(session) ?: return
      // The listed views, then the nested ones, as the backend orders them.
      val nested = declaration.declarations
        .filterIsInstance<FirRegularClass>()
        .map { it.symbol }
        .filter { it.isExpoView(session) }
      val views = (annotation.classListArgument(Identifiers.Names.ARG_VIEWS) + nested).distinct()

      val names = mutableSetOf<String>()
      for (view in views) {
        if (!view.isExpoView(session)) {
          reporter.reportOn(
            declaration.source,
            ExpoViewDiagnostics.EXPO_MODULE_VIEW_NOT_EXPO_VIEW,
            view.name.asString(),
            context,
          )
          continue
        }
        val name = view.getAnnotationByClassId(Identifiers.Classes.ExpoViewAnnotation, session)
          ?.stringArgument(Identifiers.Names.ARG_NAME, session)
          ?.takeIf { it.isNotEmpty() }
          ?: view.name.asString()
        if (!names.add(name)) {
          reporter.reportOn(declaration.source, ExpoViewDiagnostics.EXPO_MODULE_DUPLICATE_VIEW_NAME, name, context)
        }
      }
    }
  }
}

/** The type argument of `NativeView<P>` among a class's supertypes, or null when it is not a `NativeView`. */
internal class NativeViewProps(val type: ConeKotlinType?)

internal fun FirRegularClassSymbol.nativeViewProps(session: FirSession): NativeViewProps? =
  findNativeViewProps(this, emptyMap(), session, mutableSetOf())

/**
 * Walks the supertypes of [symbol] for `NativeView<P>`, carrying what each type parameter stands
 * for, so `CardView : ExpoNativeView<CardProps>`, with `ExpoNativeView<P> : NativeView<P>`, gives
 * `CardProps`.
 */
private fun findNativeViewProps(
  symbol: FirRegularClassSymbol,
  substitution: Map<FirTypeParameterSymbol, ConeKotlinType?>,
  session: FirSession,
  visited: MutableSet<ClassId>,
): NativeViewProps? {
  if (!visited.add(symbol.classId)) {
    return null
  }
  for (superType in symbol.resolvedSuperTypes) {
    val classType = superType as? ConeClassLikeType ?: continue
    val arguments = classType.typeArguments.map { argument ->
      val type = argument.type
      if (type is ConeTypeParameterType) substitution[type.lookupTag.typeParameterSymbol] else type
    }
    if (classType.classId == Identifiers.Classes.NativeView) {
      return NativeViewProps(arguments.firstOrNull())
    }
    val superSymbol = classType.classId?.let(session::regularClass) ?: continue
    val next = superSymbol.typeParameterSymbols.zip(arguments).toMap()
    findNativeViewProps(superSymbol, next, session, visited)?.let { return it }
  }
  return null
}

private fun FirSession.regularClass(classId: ClassId): FirRegularClassSymbol? =
  symbolProvider.getClassLikeSymbolByClassId(classId) as? FirRegularClassSymbol
