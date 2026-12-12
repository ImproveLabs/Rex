package io.github.expo.modules.v2.compiler.fir

import org.jetbrains.kotlin.fir.extensions.FirDeclarationGenerationExtension
import org.jetbrains.kotlin.fir.extensions.FirExtensionRegistrar

/** [packageName] is the plugin's `packageName` option, which the module hints record. */
class ExpoModulesV2FirRegistrar(
  private val packageName: String? = null
) : FirExtensionRegistrar() {
  override fun ExtensionRegistrarContext.configurePlugin() {
    +::RecordPredicates
    +::UnionPredicates
    +::JSPredicates
    +::SharedObjectPredicates
    +::EventPredicates
    +::ExpoModulePredicates
    +::ViewPropsPredicates
    +::ExpoViewPredicates
    +::RecordSupertypeGenerator
    +::RecordCodecGenerator
    +::UnionSupertypeGenerator
    +::UnionCodecGenerator
    +::ViewPropsSupertypeGenerator
    +::ViewPropsDecoderGenerator
    +::ExpoViewTypeGenerator
    +FirDeclarationGenerationExtension.Factory { session -> ModuleHintGenerator(session, packageName) }
    +::RecordCheckers
    +::UnionCheckers
    +::JSCheckers
    +::ExpoModuleCheckers
    +::BufferModeCheckers
    +::RexCheckers
    +::RexUnionCheckers
    +::SharedObjectCheckers
    +::EventCheckers
    +::ConstantCheckers
    +::ModuleDiscoveryCheckers
    +::ViewPropsCheckers
    +::ExpoViewCheckers
  }
}
