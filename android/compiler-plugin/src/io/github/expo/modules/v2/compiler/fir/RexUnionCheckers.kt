package io.github.expo.modules.v2.compiler.fir

import io.github.expo.modules.v2.compiler.Identifiers
import io.github.expo.modules.v2.compiler.fir.diagnostics.RexDiagnostics
import org.jetbrains.kotlin.diagnostics.DiagnosticReporter
import org.jetbrains.kotlin.diagnostics.reportOn
import org.jetbrains.kotlin.fir.FirSession
import org.jetbrains.kotlin.fir.analysis.checkers.context.CheckerContext
import org.jetbrains.kotlin.fir.analysis.checkers.declaration.DeclarationCheckers
import org.jetbrains.kotlin.fir.analysis.checkers.declaration.FirDeclarationChecker
import org.jetbrains.kotlin.fir.analysis.checkers.declaration.FirPropertyChecker
import org.jetbrains.kotlin.fir.analysis.extensions.FirAdditionalCheckersExtension
import org.jetbrains.kotlin.fir.declarations.FirCallableDeclaration
import org.jetbrains.kotlin.fir.declarations.FirFunction
import org.jetbrains.kotlin.fir.declarations.FirProperty
import org.jetbrains.kotlin.fir.declarations.getAnnotationByClassId
import org.jetbrains.kotlin.fir.declarations.getSealedClassInheritors
import org.jetbrains.kotlin.fir.declarations.hasAnnotation
import org.jetbrains.kotlin.fir.resolve.providers.symbolProvider
import org.jetbrains.kotlin.fir.resolve.toRegularClassSymbol
import org.jetbrains.kotlin.fir.symbols.impl.FirConstructorSymbol
import org.jetbrains.kotlin.fir.symbols.impl.FirNamedFunctionSymbol
import org.jetbrains.kotlin.fir.symbols.impl.FirRegularClassSymbol
import org.jetbrains.kotlin.fir.types.ConeKotlinType
import org.jetbrains.kotlin.fir.types.coneType
import org.jetbrains.kotlin.fir.types.type
import org.jetbrains.kotlin.name.ClassId

/**
 * Rex: a `@RexUnion` crosses between Kotlin and Rust only. A member or event JavaScript sees - `@JS`,
 * or `@Rex` and `@Event` without `@RustOnly` - may not reach one through its types (its parameters,
 * result, lambdas, type arguments, record fields or union variants). `@RustOnly` itself only means
 * something on a `@Rex` member or an `@Event` of a `@RexModule`.
 */
class RexUnionCheckers(session: FirSession) : FirAdditionalCheckersExtension(session) {
  override val declarationCheckers: DeclarationCheckers = object : DeclarationCheckers() {
    override val functionCheckers: Set<FirDeclarationChecker<FirFunction>> = setOf(FunctionChecker)
    override val propertyCheckers: Set<FirPropertyChecker> = setOf(PropertyChecker)
  }

  private object FunctionChecker : ExpoDeclarationChecker<FirFunction>() {
    override fun checkDeclaration(declaration: FirFunction, context: CheckerContext, reporter: DiagnosticReporter) {
      if (declaration.symbol !is FirNamedFunctionSymbol) {
        return
      }
      val types = declaration.valueParameters.map { it.returnTypeRef.coneType } + declaration.returnTypeRef.coneType
      check(declaration, types, isEvent = false, context, reporter)
    }
  }

  private object PropertyChecker : ExpoDeclarationChecker<FirProperty>() {
    override fun checkDeclaration(declaration: FirProperty, context: CheckerContext, reporter: DiagnosticReporter) {
      val isEvent = declaration.getAnnotationByClassId(Identifiers.Classes.EventAnnotation, context.session) != null
      check(declaration, listOf(declaration.returnTypeRef.coneType), isEvent, context, reporter)
    }
  }

  private companion object {
    fun check(
      declaration: FirCallableDeclaration,
      types: List<ConeKotlinType>,
      isEvent: Boolean,
      context: CheckerContext,
      reporter: DiagnosticReporter,
    ) {
      val session = context.session
      val js = declaration.getAnnotationByClassId(Identifiers.Classes.JSAnnotation, session) != null
      val rex = declaration.getAnnotationByClassId(Identifiers.Classes.RexAnnotation, session) != null
      val rustOnly = declaration.getAnnotationByClassId(Identifiers.Classes.RustOnlyAnnotation, session) != null
      if (rustOnly) {
        val owner = declaration.containingClass()
        val inRexModule = owner != null && owner.hasAnnotation(Identifiers.Classes.RexModuleAnnotation, session)
        if (js || !(rex || isEvent) || !inRexModule) {
          reporter.reportOn(declaration.source, RexDiagnostics.REX_RUST_ONLY_MISPLACED, context)
          return
        }
      }
      val exposed = js || ((rex || isEvent) && !rustOnly)
      if (!exposed) {
        return
      }
      val seen = HashSet<ClassId>()
      for (type in types) {
        val union = rexUnionIn(type, session, seen) ?: continue
        reporter.reportOn(declaration.source, RexDiagnostics.REX_UNION_IN_JAVASCRIPT, union, context)
        return
      }
    }

    /** The name of the first `@RexUnion` [type] reaches, or null. */
    fun rexUnionIn(type: ConeKotlinType, session: FirSession, seen: MutableSet<ClassId>): String? {
      for (argument in type.typeArguments) {
        rexUnionIn(argument.type ?: continue, session, seen)?.let { return it }
      }
      val symbol = type.toRegularClassSymbol(session) ?: return null
      if (!seen.add(symbol.classId)) {
        return null
      }
      if (symbol.isRexUnion(session)) {
        return symbol.classId.shortClassName.asString()
      }
      // What a record or a union carries crosses with it.
      val carriers = when {
        symbol.isRecord(session) -> listOf(symbol)
        symbol.isUnion(session) -> symbol.fir.getSealedClassInheritors(session).mapNotNull { classId ->
          session.symbolProvider.getClassLikeSymbolByClassId(classId) as? FirRegularClassSymbol
        }
        else -> emptyList()
      }
      for (carrier in carriers) {
        val constructor = carrier.declarationSymbols.filterIsInstance<FirConstructorSymbol>().firstOrNull { it.isPrimary }
        for (parameter in constructor?.valueParameterSymbols.orEmpty()) {
          rexUnionIn(parameter.resolvedReturnType, session, seen)?.let { return it }
        }
      }
      return null
    }
  }
}
