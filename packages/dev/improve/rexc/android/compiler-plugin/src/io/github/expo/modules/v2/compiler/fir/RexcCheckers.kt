package io.github.expo.modules.v2.compiler.fir

import io.github.expo.modules.v2.compiler.Identifiers
import io.github.expo.modules.v2.compiler.fir.diagnostics.RexcDiagnostics
import org.jetbrains.kotlin.diagnostics.DiagnosticReporter
import org.jetbrains.kotlin.diagnostics.reportOn
import org.jetbrains.kotlin.fir.FirSession
import org.jetbrains.kotlin.fir.analysis.checkers.context.CheckerContext
import org.jetbrains.kotlin.fir.analysis.checkers.declaration.DeclarationCheckers
import org.jetbrains.kotlin.fir.analysis.checkers.declaration.FirDeclarationChecker
import org.jetbrains.kotlin.fir.analysis.checkers.declaration.FirPropertyChecker
import org.jetbrains.kotlin.fir.analysis.checkers.declaration.FirRegularClassChecker
import org.jetbrains.kotlin.fir.analysis.extensions.FirAdditionalCheckersExtension
import org.jetbrains.kotlin.fir.declarations.FirCallableDeclaration
import org.jetbrains.kotlin.fir.declarations.FirFunction
import org.jetbrains.kotlin.fir.declarations.FirProperty
import org.jetbrains.kotlin.fir.declarations.FirRegularClass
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
 * Rexc: a `@Rexc` member is also called from Rust, so every type it takes or returns must cross
 * without a JavaScript runtime. A type that only means something to one - a JSI handle, a
 * JavaScript function, a typed array view - is an error pointing at `@JS`.
 */
class RexcCheckers(session: FirSession) : FirAdditionalCheckersExtension(session) {
  override val declarationCheckers: DeclarationCheckers = object : DeclarationCheckers() {
    override val functionCheckers: Set<FirDeclarationChecker<FirFunction>> = setOf(RexcFunctionChecker)
    override val propertyCheckers: Set<FirPropertyChecker> = setOf(RexcPropertyChecker)
    override val regularClassCheckers: Set<FirRegularClassChecker> = setOf(RexcModuleChecker)
  }

  /** A `@RexcModule` class implements a module declared in Rust: it extends the generated Spec. */
  private object RexcModuleChecker : ExpoDeclarationChecker<FirRegularClass>() {
    override fun checkDeclaration(declaration: FirRegularClass, context: CheckerContext, reporter: DiagnosticReporter) {
      val session = context.session
      if (declaration.getAnnotationByClassId(Identifiers.Classes.RexcModuleAnnotation, session) == null) {
        return
      }
      val extendsSpec = declaration.superTypeRefs.any { reference ->
        reference.coneType.toRegularClassSymbol(session)?.hasAnnotation(Identifiers.Classes.RexcSpecAnnotation, session) == true
      }
      if (!extendsSpec) {
        reporter.reportOn(declaration.source, RexcDiagnostics.REXC_MODULE_WITHOUT_SPEC, context)
      }
    }
  }

  private object RexcFunctionChecker : ExpoDeclarationChecker<FirFunction>() {
    override fun checkDeclaration(declaration: FirFunction, context: CheckerContext, reporter: DiagnosticReporter) {
      if (declaration.symbol !is FirNamedFunctionSymbol) {
        return
      }
      if (declaration.getAnnotationByClassId(Identifiers.Classes.RexcPinAnnotation, context.session) != null &&
        declaration.getAnnotationByClassId(Identifiers.Classes.RexcAnnotation, context.session) == null &&
        !inSpec(declaration, context.session)
      ) {
        reporter.reportOn(declaration.source, RexcDiagnostics.REXC_MEMBER_OUTSIDE_SPEC, context)
        return
      }
      // A lambda parameter is Rust's too: Rust passes a closure (`Closure`), Kotlin receives the same
      // plain lambda type. What the lambda takes and returns must cross like any other value.
      val types = declaration.valueParameters.flatMap { parameter ->
        val type = parameter.returnTypeRef.coneType
        if (type.isLambdaType()) type.typeArguments.mapNotNull { it.type } else listOf(type)
      } + declaration.returnTypeRef.coneType
      val direct = direct(declaration)
      check(declaration, types, context, reporter, direct, direct + lambdaDirect(declaration))
    }

    // The types a member takes or returns as itself: where a Rexc buffer may stand (shape code `X`, or for a suspend
    // member's result a handle in the binary buffer, lent until Rust has decoded it).
    private fun direct(declaration: FirFunction): List<ConeKotlinType> =
      declaration.valueParameters.map { it.returnTypeRef.coneType }.filterNot { it.isLambdaType() } +
        declaration.returnTypeRef.coneType

    // What a non-suspend lambda parameter takes and returns as itself, a `Promise` result aside: where a platform
    // object (a `SharedRef`) may also stand. Its handle rides the binary buffer, lent for the call or given as the
    // result (DESIGN.md, "Platform objects").
    private fun lambdaDirect(declaration: FirFunction): List<ConeKotlinType> =
      declaration.valueParameters.map { it.returnTypeRef.coneType }
        .filter { it.isLambdaType() && it.classId?.asString()?.startsWith("kotlin/coroutines/") != true }
        .filterNot { lambda -> lambda.typeArguments.lastOrNull()?.type?.classId == Identifiers.Classes.Promise }
        .flatMap { lambda -> lambda.typeArguments.mapNotNull { it.type } }
  }

  private object RexcPropertyChecker : ExpoDeclarationChecker<FirProperty>() {
    override fun checkDeclaration(declaration: FirProperty, context: CheckerContext, reporter: DiagnosticReporter) {
      val session = context.session
      // A Rexc module's events are the Spec's: one declared in the implementing class is not Rust's to hear.
      val owner = declaration.containingClass()
      if (declaration.getAnnotationByClassId(Identifiers.Classes.EventAnnotation, session) != null &&
        owner?.hasAnnotation(Identifiers.Classes.RexcModuleAnnotation, session) == true
      ) {
        reporter.reportOn(declaration.source, RexcDiagnostics.REXC_MEMBER_OUTSIDE_SPEC, context)
        return
      }
      val pinned = listOfNotNull(declaration, declaration.getter, declaration.setter)
        .any { it.getAnnotationByClassId(Identifiers.Classes.RexcPinAnnotation, session) != null }
      if (pinned && !inSpec(declaration, session)) {
        reporter.reportOn(declaration.source, RexcDiagnostics.REXC_MEMBER_OUTSIDE_SPEC, context)
        return
      }
      declaration.returnTypeRef.coneType.let { check(declaration, listOf(it), context, reporter, listOf(it), listOf(it)) }
    }
  }

  private companion object {
    fun check(
      declaration: FirCallableDeclaration,
      types: List<ConeKotlinType>,
      context: CheckerContext,
      reporter: DiagnosticReporter,
      direct: List<ConeKotlinType> = emptyList(),
      refDirect: List<ConeKotlinType> = emptyList(),
    ) {
      val session = context.session
      if (declaration.getAnnotationByClassId(Identifiers.Classes.RexcAnnotation, session) == null) {
        return
      }
      if (!inSpec(declaration, session)) {
        reporter.reportOn(declaration.source, RexcDiagnostics.REXC_MEMBER_OUTSIDE_SPEC, context)
        return
      }
      for (type in types) {
        val (unsigned, instead) = unsignedIn(type) ?: continue
        reporter.reportOn(declaration.source, RexcDiagnostics.REXC_UNSIGNED_INTEGER, unsigned, instead, context)
        return
      }
      for (type in types) {
        val reason = jsOnlyReason(type, session, direct.any { it === type }, refDirect.any { it === type }) ?: continue
        reporter.reportOn(declaration.source, RexcDiagnostics.REXC_MEMBER_WITH_JS_ONLY_TYPE, reason, context)
        return
      }
    }

    /** Whether [declaration] is a member of a generated Spec, the one place Rust-callable members are declared. */
    fun inSpec(declaration: FirCallableDeclaration, session: FirSession): Boolean =
      declaration.containingClass()?.hasAnnotation(Identifiers.Classes.RexcSpecAnnotation, session) == true

    /**
     * The first of Kotlin's unsigned integers in [type] or its type arguments, and what to take instead; null when
     * there is none. They are value classes, which the JVM passes as the signed type under a mangled member name.
     */
    fun unsignedIn(type: ConeKotlinType): Pair<String, String>? {
      UNSIGNED[type.classId]?.let { instead -> return type.classId!!.shortClassName.asString() to instead }
      for (argument in type.typeArguments) {
        unsignedIn(argument.type ?: continue)?.let { return it }
      }
      return null
    }

    val UNSIGNED: Map<ClassId, String> = mapOf(
      ClassId.topLevel(FqName("kotlin.UByte")) to "an Int, which holds every UByte",
      ClassId.topLevel(FqName("kotlin.UShort")) to "an Int, which holds every UShort",
      ClassId.topLevel(FqName("kotlin.UInt")) to "a Long, which holds every UInt",
      ClassId.topLevel(FqName("kotlin.ULong")) to "a Long, or a String for values past Long.MAX_VALUE",
    )

    /** Why [type], or a type nested in it, cannot cross to Rust; null when it can. */
    fun jsOnlyReason(type: ConeKotlinType, session: FirSession, direct: Boolean = false, refDirect: Boolean = false): String? {
      if (type.isLambdaType()) {
        return "a function type can only be a parameter: Kotlin cannot hand a lambda to Rust, nor take a lambda inside another value"
      }
      // Platform objects: Rust holds a reference to the object a SharedRef carries (DESIGN.md, "Platform objects"). The
      // type argument is any class, which only Kotlin sees, so it is not checked as a value of its own.
      if (type.classId == Identifiers.Classes.SharedRef) {
        return when {
          !refDirect ->
            "a SharedRef crosses to Rust only on its own: as a parameter, a result (suspend too), a property, or a " +
              "parameter or result of a non-suspend lambda - not inside another value, nor in a suspend or Promise " +
              "lambda. To return one later, declare the member `suspend`"
          type.typeArguments.singleOrNull()?.type?.classId == null ->
            "a SharedRef must name the class it carries, as SharedRef<Surface>"
          else -> null
        }
      }
      val classId = type.classId
      when (classId) {
        Identifiers.Classes.JavaScriptValue, Identifiers.Classes.JavaScriptObject, Identifiers.Classes.JavaScriptFunction ->
          return "${classId.shortClassName} is a handle into a JavaScript runtime"
        ANY -> return "Any crosses as a dynamically typed JavaScript value (Rust has no dynamic codec yet)"
      }
      val symbol = type.toRegularClassSymbol(session)
      if (symbol != null) {
        // Rexc buffers: shared memory Rust holds by a global reference (DESIGN.md, "Buffers").
        if (symbol.classId == REXC_BUFFER) {
          return when {
            !direct ->
              "a RexcBuffer crosses to Rust only as a parameter or a result of its own (suspend too), not inside " +
                "another value or a lambda. To return one later, declare the member `suspend`, not a Promise"
            type.isMarkedNullable -> "a RexcBuffer crosses to Rust only non-null"
            else -> null
          }
        }
        if (symbol.isSubtypeOfClass(Identifiers.Classes.TypedArray, session)) {
          return "${symbol.classId.shortClassName} is a view of a JavaScript ArrayBuffer - take a primitive array"
        }
        if (symbol.isSubtypeOfClass(Identifiers.Classes.SharedRef, session)) {
          val name = symbol.classId.shortClassName
          return "declare SharedRef<T> itself, not $name: Rexc creates a RexcSharedRef when Rust hands an object over, " +
            "and cannot create a $name"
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
    val REXC_BUFFER: ClassId = ClassId.topLevel(FqName("dev.improve.rexc.RexcBuffer"))
  }
}
