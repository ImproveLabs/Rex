package io.github.expo.modules.v2.compiler.fir.diagnostics

import io.github.expo.modules.v2.compiler.fir.ExpoDiagnosticsContainer
import io.github.expo.modules.v2.compiler.fir.expoRendererMap
import org.jetbrains.kotlin.diagnostics.SourceElementPositioningStrategies
import org.jetbrains.kotlin.diagnostics.error0
import org.jetbrains.kotlin.diagnostics.error1
import org.jetbrains.kotlin.diagnostics.rendering.BaseDiagnosticRendererFactory
import org.jetbrains.kotlin.diagnostics.rendering.CommonRenderers
import org.jetbrains.kotlin.psi.KtClassLikeDeclaration
import org.jetbrains.kotlin.psi.KtDeclaration

/**
 * The frontend diagnostics [io.github.expo.modules.v2.compiler.fir.ViewPropsCheckers] reports.
 */
object ViewPropsDiagnostics : ExpoDiagnosticsContainer() {
  val VIEW_PROPS_ON_UNSUPPORTED_DECLARATION by error1<KtClassLikeDeclaration, String>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )
  val VIEW_PROPS_WITH_TYPE_PARAMETERS by error0<KtClassLikeDeclaration>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )
  val VIEW_PROPS_WITH_SUPERCLASS by error0<KtClassLikeDeclaration>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )
  val VIEW_PROPS_WITHOUT_DEFAULTS_CONSTRUCTOR by error0<KtClassLikeDeclaration>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )
  val VIEW_PROPS_TOO_MANY_PROPS by error1<KtClassLikeDeclaration, String>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )
  val VIEW_PROP_UNSUPPORTED_SHAPE by error1<KtDeclaration, String>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )

  override fun getRendererFactory(): BaseDiagnosticRendererFactory = ViewPropsDiagnosticMessages

  init {
    registerRenderer()
  }
}

object ViewPropsDiagnosticMessages : BaseDiagnosticRendererFactory() {
  override val MAP by expoRendererMap("ExpoModulesV2") {
    put(
      ViewPropsDiagnostics.VIEW_PROPS_ON_UNSUPPORTED_DECLARATION,
      "@ViewProps only applies to a final, non-inner, top-level or nested class - this is {0}",
      CommonRenderers.STRING,
    )
    put(
      ViewPropsDiagnostics.VIEW_PROPS_WITH_TYPE_PARAMETERS,
      "@ViewProps cannot be used on a generic class - the decoder converts each prop with one fixed type",
    )
    put(
      ViewPropsDiagnostics.VIEW_PROPS_WITH_SUPERCLASS,
      "A @ViewProps class cannot extend another class - the decoder sets only the props the class " +
        "itself declares",
    )
    put(
      ViewPropsDiagnostics.VIEW_PROPS_WITHOUT_DEFAULTS_CONSTRUCTOR,
      "A @ViewProps class needs a primary constructor whose parameters all have default values - a " +
        "view starts from the props that constructor makes",
    )
    put(
      ViewPropsDiagnostics.VIEW_PROPS_TOO_MANY_PROPS,
      "A @ViewProps class declares at most 1024 props - this one declares {0}",
      CommonRenderers.STRING,
    )
    put(
      ViewPropsDiagnostics.VIEW_PROP_UNSUPPORTED_SHAPE,
      "A prop of a @ViewProps class cannot {0}",
      CommonRenderers.STRING,
    )
  }
}
