package io.github.expo.modules.v2.compiler.fir.diagnostics

import io.github.expo.modules.v2.compiler.fir.ExpoDiagnosticsContainer
import io.github.expo.modules.v2.compiler.fir.expoRendererMap
import org.jetbrains.kotlin.diagnostics.SourceElementPositioningStrategies
import org.jetbrains.kotlin.diagnostics.error0
import org.jetbrains.kotlin.diagnostics.error1
import org.jetbrains.kotlin.diagnostics.rendering.BaseDiagnosticRendererFactory
import org.jetbrains.kotlin.diagnostics.rendering.CommonRenderers
import org.jetbrains.kotlin.psi.KtClassLikeDeclaration

/**
 * The frontend diagnostics [io.github.expo.modules.v2.compiler.fir.ExpoViewCheckers] reports.
 */
object ExpoViewDiagnostics : ExpoDiagnosticsContainer() {
  val EXPO_VIEW_ON_UNSUPPORTED_DECLARATION by error1<KtClassLikeDeclaration, String>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )
  val EXPO_VIEW_NOT_A_NATIVE_VIEW by error0<KtClassLikeDeclaration>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )
  val EXPO_VIEW_PROPS_NOT_VIEW_PROPS by error1<KtClassLikeDeclaration, String>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )
  val EXPO_VIEW_WITHOUT_CONTEXT_CONSTRUCTOR by error0<KtClassLikeDeclaration>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )
  val EXPO_MODULE_VIEW_NOT_EXPO_VIEW by error1<KtClassLikeDeclaration, String>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )
  val EXPO_MODULE_DUPLICATE_VIEW_NAME by error1<KtClassLikeDeclaration, String>(
    SourceElementPositioningStrategies.DECLARATION_NAME,
  )

  override fun getRendererFactory(): BaseDiagnosticRendererFactory = ExpoViewDiagnosticMessages

  init {
    registerRenderer()
  }
}

object ExpoViewDiagnosticMessages : BaseDiagnosticRendererFactory() {
  override val MAP by expoRendererMap("ExpoModulesV2") {
    put(
      ExpoViewDiagnostics.EXPO_VIEW_ON_UNSUPPORTED_DECLARATION,
      "@ExpoView only applies to a non-abstract, non-generic, top-level or nested class - this is {0}",
      CommonRenderers.STRING,
    )
    put(
      ExpoViewDiagnostics.EXPO_VIEW_NOT_A_NATIVE_VIEW,
      "An @ExpoView class has to be a NativeView of its props, such as ExpoNativeView<CardProps> on Android",
    )
    put(
      ExpoViewDiagnostics.EXPO_VIEW_PROPS_NOT_VIEW_PROPS,
      "The props of an @ExpoView class have to be a @ViewProps class - {0} is not one",
      CommonRenderers.STRING,
    )
    put(
      ExpoViewDiagnostics.EXPO_VIEW_WITHOUT_CONTEXT_CONSTRUCTOR,
      "An @ExpoView class needs exactly one constructor that takes one parameter, the platform's " +
        "context - the generated view definition creates the view with it",
    )
    put(
      ExpoViewDiagnostics.EXPO_MODULE_VIEW_NOT_EXPO_VIEW,
      "The views of @ExpoModule have to be @ExpoView classes - {0} is not one",
      CommonRenderers.STRING,
    )
    put(
      ExpoViewDiagnostics.EXPO_MODULE_DUPLICATE_VIEW_NAME,
      "More than one view of this module is named ''{0}'' - give one of them another name with @ExpoView(name = ...)",
      CommonRenderers.STRING,
    )
  }
}
