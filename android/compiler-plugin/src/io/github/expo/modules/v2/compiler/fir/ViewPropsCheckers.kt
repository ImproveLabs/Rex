package io.github.expo.modules.v2.compiler.fir

import io.github.expo.modules.v2.compiler.fir.diagnostics.ViewPropsDiagnostics
import org.jetbrains.kotlin.descriptors.ClassKind
import org.jetbrains.kotlin.descriptors.Modality
import org.jetbrains.kotlin.diagnostics.DiagnosticReporter
import org.jetbrains.kotlin.diagnostics.reportOn
import org.jetbrains.kotlin.fir.FirSession
import org.jetbrains.kotlin.fir.analysis.checkers.context.CheckerContext
import org.jetbrains.kotlin.fir.analysis.checkers.declaration.DeclarationCheckers
import org.jetbrains.kotlin.fir.analysis.checkers.declaration.FirRegularClassChecker
import org.jetbrains.kotlin.fir.analysis.extensions.FirAdditionalCheckersExtension
import org.jetbrains.kotlin.fir.declarations.FirProperty
import org.jetbrains.kotlin.fir.declarations.FirRegularClass
import org.jetbrains.kotlin.fir.declarations.primaryConstructorIfAny
import org.jetbrains.kotlin.fir.declarations.utils.hasBackingField
import org.jetbrains.kotlin.fir.declarations.utils.isInner
import org.jetbrains.kotlin.fir.declarations.utils.isLocal
import org.jetbrains.kotlin.fir.resolve.providers.symbolProvider
import org.jetbrains.kotlin.fir.symbols.impl.FirRegularClassSymbol
import org.jetbrains.kotlin.fir.types.classId
import org.jetbrains.kotlin.fir.types.coneType
import org.jetbrains.kotlin.name.StandardClassIds

/**
 * Frontend validation for `@ViewProps`. The value types of the props are checked in the backend,
 * as those of `@JS` functions are.
 */
class ViewPropsCheckers(session: FirSession) : FirAdditionalCheckersExtension(session) {
  override val declarationCheckers: DeclarationCheckers = object : DeclarationCheckers() {
    override val regularClassCheckers: Set<FirRegularClassChecker> = setOf(ViewPropsClassChecker)
  }

  private object ViewPropsClassChecker : ExpoDeclarationChecker<FirRegularClass>() {
    /** MUST match `ViewPropsDecoder.MAX_PROPS` in `:api`. */
    private const val MAX_PROPS = 1024

    override fun checkDeclaration(
      declaration: FirRegularClass,
      context: CheckerContext,
      reporter: DiagnosticReporter,
    ) {
      val session = context.session
      if (!declaration.symbol.isViewProps(session)) {
        return
      }

      if (!checkClassShape(declaration, context, reporter)) {
        return
      }

      val constructor = declaration.primaryConstructorIfAny(session)
      if (constructor == null || constructor.valueParameterSymbols.any { !it.hasDefaultValue }) {
        reporter.reportOn(
          declaration.source,
          ViewPropsDiagnostics.VIEW_PROPS_WITHOUT_DEFAULTS_CONSTRUCTOR,
          context,
        )
      }

      var count = 0
      for (property in declaration.declarations.filterIsInstance<FirProperty>()) {
        if (!property.isProp()) {
          continue
        }
        count++
        val shape = propShape(property) ?: continue
        reporter.reportOn(property.source, ViewPropsDiagnostics.VIEW_PROP_UNSUPPORTED_SHAPE, shape, context)
      }

      if (count > MAX_PROPS) {
        reporter.reportOn(declaration.source, ViewPropsDiagnostics.VIEW_PROPS_TOO_MANY_PROPS, count.toString(), context)
      }
    }

    /** A property that holds a value: one with a backing field, or a delegate. Not a computed one. */
    private fun FirProperty.isProp(): Boolean =
      hasBackingField || delegate != null

    private fun propShape(property: FirProperty): String? = when {
      property.isVar ->
        "be a `var` - the props are shared between threads, so only the generated code sets them"

      property.delegate != null ->
        "be delegated - each commit copies the props, and a copy would share the delegate"

      property.returnTypeRef.coneType.containsLambdaType() ->
        "hold a function type - view events are not supported yet"

      else -> null
    }

    private fun checkClassShape(
      declaration: FirRegularClass,
      context: CheckerContext,
      reporter: DiagnosticReporter,
    ): Boolean {
      val session = context.session
      val rejected = when {
        declaration.classKind == ClassKind.INTERFACE -> "an interface"
        declaration.classKind == ClassKind.ENUM_CLASS -> "an enum class"
        declaration.classKind == ClassKind.ANNOTATION_CLASS -> "an annotation class"
        declaration.classKind == ClassKind.OBJECT -> "an object"
        declaration.status.modality == Modality.ABSTRACT -> "an abstract class"
        declaration.status.modality == Modality.SEALED -> "a sealed class"
        declaration.status.modality == Modality.OPEN -> "an open class"
        declaration.status.isInline || declaration.status.isValue -> "a value class"
        declaration.isInner -> "an inner class"
        declaration.isLocal -> "a local class"
        declaration.symbol.isRecord(session) -> "an @Record class"
        else -> null
      }

      if (rejected != null) {
        reporter.reportOn(
          declaration.source,
          ViewPropsDiagnostics.VIEW_PROPS_ON_UNSUPPORTED_DECLARATION,
          rejected,
          context,
        )
        return false
      }

      if (declaration.typeParameters.isNotEmpty()) {
        reporter.reportOn(declaration.source, ViewPropsDiagnostics.VIEW_PROPS_WITH_TYPE_PARAMETERS, context)
        return false
      }

      val superclass = declaration.superTypeRefs.firstOrNull { typeRef ->
        val classId = typeRef.coneType.classId ?: return@firstOrNull false
        val symbol = session.symbolProvider.getClassLikeSymbolByClassId(classId) as? FirRegularClassSymbol
        symbol?.classKind == ClassKind.CLASS && classId != StandardClassIds.Any
      }
      if (superclass != null) {
        reporter.reportOn(declaration.source, ViewPropsDiagnostics.VIEW_PROPS_WITH_SUPERCLASS, context)
        return false
      }

      return true
    }
  }
}
