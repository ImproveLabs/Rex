package io.github.expo.modules.v2.compiler.fir

import io.github.expo.modules.v2.compiler.Identifiers
import io.github.expo.modules.v2.compiler.fir.diagnostics.ModuleDiscoveryDiagnostics
import org.jetbrains.kotlin.diagnostics.DiagnosticReporter
import org.jetbrains.kotlin.diagnostics.reportOn
import org.jetbrains.kotlin.fir.FirSession
import org.jetbrains.kotlin.fir.analysis.checkers.context.CheckerContext
import org.jetbrains.kotlin.fir.analysis.checkers.expression.ExpressionCheckers
import org.jetbrains.kotlin.fir.analysis.checkers.expression.FirCallableReferenceAccessChecker
import org.jetbrains.kotlin.fir.analysis.checkers.expression.FirFunctionCallChecker
import org.jetbrains.kotlin.fir.analysis.extensions.FirAdditionalCheckersExtension
import org.jetbrains.kotlin.fir.declarations.getAnnotationByClassId
import org.jetbrains.kotlin.fir.expressions.FirCallableReferenceAccess
import org.jetbrains.kotlin.fir.expressions.FirFunctionCall
import org.jetbrains.kotlin.fir.references.toResolvedCallableSymbol
import org.jetbrains.kotlin.fir.resolve.providers.symbolProvider
import org.jetbrains.kotlin.fir.symbols.impl.FirCallableSymbol
import org.jetbrains.kotlin.fir.symbols.impl.FirNamedFunctionSymbol
import org.jetbrains.kotlin.fir.symbols.impl.FirRegularClassSymbol
import org.jetbrains.kotlin.fir.types.ConeClassLikeType
import org.jetbrains.kotlin.fir.types.classId
import org.jetbrains.kotlin.fir.types.resolvedType
import org.jetbrains.kotlin.fir.types.type

/**
 * Frontend validation for `discoveredExpoModules()`, `discoveredExpoPackages()`,
 * `discoveredExpoTypes()`, `moduleDefinitionOf<T>()`, `codecFor<T>()` and `viewPropsDecoderFor<P>()`. The
 * IR transformer replaces
 * calls to them; a callable reference such as
 * `::discoveredExpoPackages` is not a call, so it would keep pointing at the function, which throws at
 * runtime. A `moduleDefinitionOf<T>()` call is replaced by `T`'s generated definition, so `T` has to be
 * an `@ExpoModule` class the compiler can see here, not a type parameter.
 */
class ModuleDiscoveryCheckers(session: FirSession) : FirAdditionalCheckersExtension(session) {
  override val expressionCheckers: ExpressionCheckers = object : ExpressionCheckers() {
    override val callableReferenceAccessCheckers: Set<FirCallableReferenceAccessChecker> =
      setOf(ModuleDiscoveryReferenceChecker)

    override val functionCallCheckers: Set<FirFunctionCallChecker> = setOf(ModuleDefinitionOfChecker)
  }

  private object ModuleDiscoveryReferenceChecker : ExpoExpressionChecker<FirCallableReferenceAccess>() {
    private val intrinsics = setOf(
      Identifiers.Callables.discoveredExpoModules,
      Identifiers.Callables.discoveredExpoPackages,
      Identifiers.Callables.discoveredExpoTypes,
      Identifiers.Callables.moduleDefinitionOf,
    )

    override fun checkExpression(
      expression: FirCallableReferenceAccess,
      context: CheckerContext,
      reporter: DiagnosticReporter,
    ) {
      val symbol = expression.calleeReference.toResolvedCallableSymbol() ?: return
      if (symbol.callableId in intrinsics || symbol.isIntrinsicCodecFor() || symbol.isIntrinsicViewPropsDecoderFor()) {
        reporter.reportOn(expression.source, ModuleDiscoveryDiagnostics.MODULE_DISCOVERY_REFERENCE, context)
      }
    }
  }

  private object ModuleDefinitionOfChecker : ExpoExpressionChecker<FirFunctionCall>() {
    override fun checkExpression(
      expression: FirFunctionCall,
      context: CheckerContext,
      reporter: DiagnosticReporter,
    ) {
      val symbol = expression.calleeReference.toResolvedCallableSymbol() ?: return
      val session = context.session
      // `ModuleDefinition<T>` or `RecordCodec<T>`: its argument is `T`, written or inferred.
      val argument = (expression.resolvedType as? ConeClassLikeType)?.typeArguments?.singleOrNull()?.type
      val named = (argument as? ConeClassLikeType)
        ?.classId
        ?.let(session.symbolProvider::getClassLikeSymbolByClassId) as? FirRegularClassSymbol

      when {
        symbol.callableId == Identifiers.Callables.moduleDefinitionOf ->
          if (named == null || named.expoModuleAnnotation(session) == null) {
            reporter.reportOn(expression.source, ModuleDiscoveryDiagnostics.MODULE_DEFINITION_OF_NOT_A_MODULE, context)
          }

        symbol.isIntrinsicCodecFor() ->
          if (named == null || named.getAnnotationByClassId(Identifiers.Classes.RecordAnnotation, session) == null) {
            reporter.reportOn(expression.source, ModuleDiscoveryDiagnostics.CODEC_FOR_NOT_A_RECORD, context)
          }

        symbol.isIntrinsicViewPropsDecoderFor() ->
          if (named == null || named.getAnnotationByClassId(Identifiers.Classes.ViewPropsAnnotation, session) == null) {
            reporter.reportOn(expression.source, ModuleDiscoveryDiagnostics.VIEW_PROPS_DECODER_FOR_NOT_VIEW_PROPS, context)
          }
      }
    }
  }
}

/** `codecFor<T>()`, which the plugin expands - not `codecFor(clazz)`, an ordinary lookup. */
private fun FirCallableSymbol<*>.isIntrinsicCodecFor(): Boolean =
  callableId == Identifiers.Callables.codecFor && (this as? FirNamedFunctionSymbol)?.valueParameterSymbols?.isEmpty() == true

/** `viewPropsDecoderFor<P>()`, which the plugin expands - not `viewPropsDecoderFor(clazz)`, an ordinary lookup. */
private fun FirCallableSymbol<*>.isIntrinsicViewPropsDecoderFor(): Boolean =
  callableId == Identifiers.Callables.viewPropsDecoderFor &&
    (this as? FirNamedFunctionSymbol)?.valueParameterSymbols?.isEmpty() == true
