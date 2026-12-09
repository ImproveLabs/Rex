package io.github.expo.modules.v2.compiler.fir.diagnostics

import io.github.expo.modules.v2.compiler.fir.ExpoDiagnosticsContainer
import io.github.expo.modules.v2.compiler.fir.expoRendererMap
import org.jetbrains.kotlin.diagnostics.error0
import org.jetbrains.kotlin.diagnostics.rendering.BaseDiagnosticRendererFactory
import org.jetbrains.kotlin.psi.KtElement

/**
 * The frontend diagnostics [io.github.expo.modules.v2.compiler.fir.ModuleDiscoveryCheckers] reports.
 */
object ModuleDiscoveryDiagnostics : ExpoDiagnosticsContainer() {
  val MODULE_DISCOVERY_REFERENCE by error0<KtElement>()
  val MODULE_DEFINITION_OF_NOT_A_MODULE by error0<KtElement>()
  val CODEC_FOR_NOT_A_RECORD by error0<KtElement>()
  val VIEW_PROPS_DECODER_FOR_NOT_VIEW_PROPS by error0<KtElement>()

  override fun getRendererFactory(): BaseDiagnosticRendererFactory = ModuleDiscoveryDiagnosticMessages

  init {
    registerRenderer()
  }
}

object ModuleDiscoveryDiagnosticMessages : BaseDiagnosticRendererFactory() {
  override val MAP by expoRendererMap("ExpoModulesV2") {
    put(
      ModuleDiscoveryDiagnostics.MODULE_DISCOVERY_REFERENCE,
      "discoveredExpoModules(), discoveredExpoPackages(), discoveredExpoTypes(), moduleDefinitionOf(), " +
        "codecFor() and viewPropsDecoderFor() can only be called " +
        "directly: the compiler plugin replaces each call with what it found, and a reference would " +
        "still point at the function, which throws - call it, for example in a lambda " +
        "`{ discoveredExpoPackages() }`",
    )
    put(
      ModuleDiscoveryDiagnostics.VIEW_PROPS_DECODER_FOR_NOT_VIEW_PROPS,
      "viewPropsDecoderFor<P>() needs a @ViewProps class as P - the compiler plugin replaces the call " +
        "with the decoder it generated for that class; for a class known only at runtime, call " +
        "viewPropsDecoderFor(clazz)",
    )
    put(
      ModuleDiscoveryDiagnostics.CODEC_FOR_NOT_A_RECORD,
      "codecFor<T>() needs a @Record class as T - the compiler plugin replaces the call with the codec " +
        "it generated for that class; for a class known only at runtime, call codecFor(clazz)",
    )
    put(
      ModuleDiscoveryDiagnostics.MODULE_DEFINITION_OF_NOT_A_MODULE,
      "moduleDefinitionOf<T>() needs an @ExpoModule class as T - the compiler plugin replaces the call " +
        "with the definition it generated for that class, so T cannot be a type parameter or any other type",
    )
  }
}
