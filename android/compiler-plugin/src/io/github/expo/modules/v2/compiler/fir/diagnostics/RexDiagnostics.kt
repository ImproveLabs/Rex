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

/** Rex: the frontend diagnostics [io.github.expo.modules.v2.compiler.fir.RexCheckers] reports. */
object RexDiagnostics : ExpoDiagnosticsContainer() {
  val REX_MEMBER_WITH_JS_ONLY_TYPE by error1<KtDeclaration, String>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )
  val REX_MEMBER_OUTSIDE_SPEC by error0<KtDeclaration>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )
  val REX_MODULE_WITHOUT_SPEC by error0<KtDeclaration>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )
  val REX_UNION_IN_JAVASCRIPT by error1<KtDeclaration, String>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )
  val REX_RUST_ONLY_MISPLACED by error0<KtDeclaration>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )
  val REX_UNSIGNED_INTEGER by error2<KtDeclaration, String, String>(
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
      RexDiagnostics.REX_MEMBER_OUTSIDE_SPEC,
      "REX_MEMBER_OUTSIDE_SPEC: what Rust calls or hears is declared in Rust (#[rex::module]) and reaches Kotlin " +
        "through the generated Spec. @Rex, @RexPin and a Rex module's @Event appear only in a generated @RexSpec " +
        "class: declare the member in the Rust trait and regenerate, or use @JS for a JavaScript-only member",
    )
    put(
      RexDiagnostics.REX_MODULE_WITHOUT_SPEC,
      "REX_MODULE_WITHOUT_SPEC: a @RexModule class implements a module declared in Rust, so it extends the " +
        "generated Spec (class CounterModule : CounterSpec()). Declare the module with #[rex::module] and " +
        "regenerate, or make this a plain @ExpoModule",
    )
    put(
      RexDiagnostics.REX_UNION_IN_JAVASCRIPT,
      "{0} is a @RexUnion, which only Rust can pass - JavaScript can't tell its cases apart. Mark the " +
        "member @RustOnly to keep it from JavaScript, or make the union an @Union",
      CommonRenderers.STRING,
    )
    put(
      RexDiagnostics.REX_RUST_ONLY_MISPLACED,
      "@RustOnly only applies to a @Rex member or an @Event of a generated @RexSpec class",
    )
    put(
      RexDiagnostics.REX_UNSIGNED_INTEGER,
      "{0}, one of Kotlin's unsigned integers, does not cross to Rust - take {1}. Where Rust needs the value " +
        "unsigned, declare the type in Rust with a u8, u16 or u32 field: rex-codegen gives Kotlin an Int or a Long for it",
      CommonRenderers.STRING,
      CommonRenderers.STRING,
    )
  }
}
