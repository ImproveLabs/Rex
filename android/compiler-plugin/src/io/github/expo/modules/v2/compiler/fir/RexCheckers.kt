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
import org.jetbrains.kotlin.fir.declarations.hasAnnotation
import org.jetbrains.kotlin.fir.resolve.toRegularClassSymbol
import org.jetbrains.kotlin.fir.symbols.impl.FirNamedFunctionSymbol
import org.jetbrains.kotlin.fir.types.ConeKotlinType
import org.jetbrains.kotlin.fir.types.classId
import org.jetbrains.kotlin.fir.types.coneType
import org.jetbrains.kotlin.fir.types.isMarkedNullable
import org.jetbrains.kotlin.fir.types.type
import org.jetbrains.kotlin.name.ClassId
import org.jetbrains.kotlin.name.FqName

/**
 * Rex: a `@Rex` member is also called from Rust, so every type it takes or returns must cross
 * without a JavaScript runtime. A type that only means something to one - a JSI handle, a
 * JavaScript function, a typed array view - is an error pointing at `@JS`.
 */
class RexCheckers(session: FirSession) : FirAdditionalCheckersExtension(session) {
  override val declarationCheckers: DeclarationCheckers = object : DeclarationCheckers() {
    override val functionCheckers: Set<FirDeclarationChecker<FirFunction>> = setOf(RexFunctionChecker)
    override val propertyCheckers: Set<FirPropertyChecker> = setOf(RexPropertyChecker)
  }

  private object RexFunctionChecker : ExpoDeclarationChecker<FirFunction>() {
    override fun checkDeclaration(declaration: FirFunction, context: CheckerContext, reporter: DiagnosticReporter) {
      if (declaration.symbol !is FirNamedFunctionSymbol) {
        return
      }
      // A lambda parameter is Rust's too: Rust passes a closure (`Closure`), Kotlin receives the same
      // plain lambda type. What the lambda takes and returns must cross like any other value.
      val types = declaration.valueParameters.flatMap { parameter ->
        val type = parameter.returnTypeRef.coneType
        if (type.isLambdaType()) type.typeArguments.mapNotNull { it.type } else listOf(type)
      } + declaration.returnTypeRef.coneType
      check(declaration, types, context, reporter, direct(declaration))
    }

    // The types a member takes or returns as itself: where a Rex buffer may stand (shape code `X`).
    private fun direct(declaration: FirFunction): List<ConeKotlinType> =
      declaration.valueParameters.map { it.returnTypeRef.coneType }.filterNot { it.isLambdaType() } +
        (if (declaration.status.isSuspend) emptyList() else listOf(declaration.returnTypeRef.coneType))
  }

  private object RexPropertyChecker : ExpoDeclarationChecker<FirProperty>() {
    override fun checkDeclaration(declaration: FirProperty, context: CheckerContext, reporter: DiagnosticReporter) {
      declaration.returnTypeRef.coneType.let { check(declaration, listOf(it), context, reporter, listOf(it)) }
    }
  }

  private companion object {
    fun check(
      declaration: FirCallableDeclaration,
      types: List<ConeKotlinType>,
      context: CheckerContext,
      reporter: DiagnosticReporter,
      direct: List<ConeKotlinType> = emptyList(),
    ) {
      val session = context.session
      if (declaration.getAnnotationByClassId(Identifiers.Classes.RexAnnotation, session) == null) {
        return
      }
      val owner = declaration.containingClass()
      if (owner == null || !owner.hasAnnotation(Identifiers.Classes.RexModuleAnnotation, session)) {
        reporter.reportOn(declaration.source, RexDiagnostics.REX_MEMBER_OUTSIDE_REX_MODULE, context)
        return
      }
      for (type in types) {
        val reason = jsOnlyReason(type, session, direct.any { it === type }) ?: continue
        reporter.reportOn(declaration.source, RexDiagnostics.REX_MEMBER_WITH_JS_ONLY_TYPE, reason, context)
        return
      }
    }

    /** Why [type], or a type nested in it, cannot cross to Rust; null when it can. */
    fun jsOnlyReason(type: ConeKotlinType, session: FirSession, direct: Boolean = false): String? {
      if (type.isLambdaType()) {
        return "a function type can only be a parameter: Kotlin cannot hand a lambda to Rust, nor take a lambda inside another value"
      }
      val classId = type.classId
      when (classId) {
        Identifiers.Classes.JavaScriptValue, Identifiers.Classes.JavaScriptObject, Identifiers.Classes.JavaScriptFunction ->
          return "${classId.shortClassName} is a handle into a JavaScript runtime"
        ANY -> return "Any crosses as a dynamically typed JavaScript value (Rust has no dynamic codec yet)"
      }
      val symbol = type.toRegularClassSymbol(session)
      if (symbol != null) {
        // Rex buffers: shared memory Rust holds by a global reference (DESIGN.md, "Buffers").
        if (symbol.classId == REX_BUFFER) {
          return when {
            !direct -> "a RexBuffer crosses to Rust only as a parameter or a non-suspend result of its own, not inside another value or a lambda"
            type.isMarkedNullable -> "a RexBuffer crosses to Rust only non-null"
            else -> null
          }
        }
        if (symbol.isSubtypeOfClass(Identifiers.Classes.TypedArray, session)) {
          return "${symbol.classId.shortClassName} is a view of a JavaScript ArrayBuffer - take a primitive array"
        }
        if (symbol.isSubtypeOfClass(Identifiers.Classes.SharedObject, session)) {
          return "${symbol.classId.shortClassName} is a shared object, whose lifetime JavaScript's garbage collector owns (no Rust owner yet)"
        }
      }
      for (argument in type.typeArguments) {
        jsOnlyReason(argument.type ?: continue, session)?.let { return it }
      }
      return null
    }

    val ANY: ClassId = ClassId.topLevel(FqName("kotlin.Any"))
    val REX_BUFFER: ClassId = ClassId.topLevel(FqName("dev.improve.rex.RexBuffer"))
  }
}
