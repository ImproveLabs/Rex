package io.github.expo.modules.v2.compiler.fir.diagnostics

import io.github.expo.modules.v2.compiler.fir.ExpoDiagnosticsContainer
import io.github.expo.modules.v2.compiler.fir.expoRendererMap
import org.jetbrains.kotlin.diagnostics.SourceElementPositioningStrategies
import org.jetbrains.kotlin.diagnostics.error0
import org.jetbrains.kotlin.diagnostics.error1
import org.jetbrains.kotlin.diagnostics.error2
import org.jetbrains.kotlin.diagnostics.rendering.BaseDiagnosticRendererFactory
import org.jetbrains.kotlin.diagnostics.rendering.CommonRenderers
import org.jetbrains.kotlin.psi.KtDeclaration

/** Rexc: the frontend diagnostics [io.github.expo.modules.v2.compiler.fir.RexcCheckers] reports. */
object RexcDiagnostics : ExpoDiagnosticsContainer() {
  val REXC_MEMBER_WITH_JS_ONLY_TYPE by error1<KtDeclaration, String>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )
  val REXC_MEMBER_OUTSIDE_SPEC by error0<KtDeclaration>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )
  val REXC_MODULE_WITHOUT_SPEC by error0<KtDeclaration>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )
  val REXC_UNION_IN_JAVASCRIPT by error1<KtDeclaration, String>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )
  val REXC_RS_MISPLACED by error0<KtDeclaration>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )
  val REXC_UNSIGNED_INTEGER by error2<KtDeclaration, String, String>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )

  override fun getRendererFactory(): BaseDiagnosticRendererFactory = RexcDiagnosticMessages

  init {
    registerRenderer()
  }
}

object RexcDiagnosticMessages : BaseDiagnosticRendererFactory() {
  override val MAP by expoRendererMap("Rexc") {
    put(
      RexcDiagnostics.REXC_MEMBER_WITH_JS_ONLY_TYPE,
      "@Rexc members are called from Rust too, which has no JavaScript runtime: {0}. Mark the " +
        "member @JS to keep it JavaScript-only",
      CommonRenderers.STRING,
    )
    put(
      RexcDiagnostics.REXC_MEMBER_OUTSIDE_SPEC,
      "REXC_MEMBER_OUTSIDE_SPEC: what Rust calls or hears is declared in Rust (#[rexc::module]) and reaches Kotlin " +
        "through the generated Spec. @Rexc, @RexcPin and a Rexc module's @Event appear only in a generated @RexcSpec " +
        "class: declare the member in the Rust trait and regenerate, or use @JS for a JavaScript-only member",
    )
    put(
      RexcDiagnostics.REXC_MODULE_WITHOUT_SPEC,
      "REXC_MODULE_WITHOUT_SPEC: a @RexcModule class implements a module declared in Rust, so it extends the " +
        "generated Spec (class CounterModule : CounterSpec()). Declare the module with #[rexc::module] and " +
        "regenerate, or make this a plain @ExpoModule",
    )
    put(
      RexcDiagnostics.REXC_UNION_IN_JAVASCRIPT,
      "{0} is a @RexcUnion, which only Rust can pass - JavaScript can't tell its cases apart. Mark the " +
        "member @RS to keep it from JavaScript, or make the union an @Union",
      CommonRenderers.STRING,
    )
    put(
      RexcDiagnostics.REXC_RS_MISPLACED,
      "@RS only applies to a @Rexc member, an @Event, or a generated @RexcSpec member with no @JS",
    )
    put(
      RexcDiagnostics.REXC_UNSIGNED_INTEGER,
      "{0}, one of Kotlin's unsigned integers, does not cross to Rust - take {1}. Where Rust needs the value " +
        "unsigned, declare the type in Rust with a u8, u16 or u32 field: rexc-codegen gives Kotlin an Int or a Long for it",
      CommonRenderers.STRING,
      CommonRenderers.STRING,
    )
  }
}
