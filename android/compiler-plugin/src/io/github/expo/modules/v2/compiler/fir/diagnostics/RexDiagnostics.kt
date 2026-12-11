package io.github.expo.modules.v2.compiler.fir.diagnostics

import io.github.expo.modules.v2.compiler.fir.ExpoDiagnosticsContainer
import io.github.expo.modules.v2.compiler.fir.expoRendererMap
import org.jetbrains.kotlin.diagnostics.SourceElementPositioningStrategies
import org.jetbrains.kotlin.diagnostics.error0
import org.jetbrains.kotlin.diagnostics.error1
import org.jetbrains.kotlin.diagnostics.rendering.BaseDiagnosticRendererFactory
import org.jetbrains.kotlin.diagnostics.rendering.CommonRenderers
import org.jetbrains.kotlin.psi.KtDeclaration

/** Rex: the frontend diagnostics [io.github.expo.modules.v2.compiler.fir.RexCheckers] reports. */
object RexDiagnostics : ExpoDiagnosticsContainer() {
  val REX_MEMBER_WITH_JS_ONLY_TYPE by error1<KtDeclaration, String>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )
  val REX_MEMBER_OUTSIDE_REX_MODULE by error0<KtDeclaration>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )

  override fun getRendererFactory(): BaseDiagnosticRendererFactory = RexDiagnosticMessages

  init {
    registerRenderer()
  }
}

object RexDiagnosticMessages : BaseDiagnosticRendererFactory() {
  override val MAP by expoRendererMap("Rex") {
    put(
      RexDiagnostics.REX_MEMBER_WITH_JS_ONLY_TYPE,
      "@Rex members are called from Rust too, which has no JavaScript runtime: {0}. Mark the " +
        "member @JS to keep it JavaScript-only",
      CommonRenderers.STRING,
    )
    put(
      RexDiagnostics.REX_MEMBER_OUTSIDE_REX_MODULE,
      "@Rex only applies to members of a @RexModule class - Rust reaches modules through the Rex " +
        "registry. Annotate the class @RexModule, or use @JS",
    )
  }
}
