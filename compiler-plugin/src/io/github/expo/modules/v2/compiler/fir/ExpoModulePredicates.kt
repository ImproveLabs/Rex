package io.github.expo.modules.v2.compiler.fir

import io.github.expo.modules.v2.compiler.Identifiers
import org.jetbrains.kotlin.fir.FirSession
import org.jetbrains.kotlin.fir.extensions.FirDeclarationPredicateRegistrar
import org.jetbrains.kotlin.fir.extensions.FirExtensionSessionComponent
import org.jetbrains.kotlin.fir.extensions.predicate.DeclarationPredicate
import org.jetbrains.kotlin.fir.extensions.predicate.LookupPredicate
import org.jetbrains.kotlin.fir.extensions.predicateBasedProvider
import org.jetbrains.kotlin.fir.symbols.impl.FirClassSymbol

/**
 * Indexes every `@ExpoModule` class, so [ModuleHintGenerator] can enumerate them without walking
 * the module: declaring a hint per module needs the whole set up front.
 */
class ExpoModulePredicates(session: FirSession) : FirExtensionSessionComponent(session) {
  val predicate: LookupPredicate = LookupPredicate.create {
    annotated(Identifiers.FqNames.EXPO_MODULE_ANNOTATION)
  }

  /** The same, for asking whether one class is a module, as [ExpoDefinitionGenerator] does. */
  val declarationPredicate: DeclarationPredicate = DeclarationPredicate.create {
    annotated(Identifiers.FqNames.EXPO_MODULE_ANNOTATION)
  }

  override fun FirDeclarationPredicateRegistrar.registerPredicates() {
    register(predicate)
    register(declarationPredicate)
  }
}

val FirSession.expoModulePredicates: ExpoModulePredicates by
  FirSession.sessionComponentAccessor<ExpoModulePredicates>()

fun FirClassSymbol<*>.isExpoModule(session: FirSession): Boolean =
  session.predicateBasedProvider.matches(session.expoModulePredicates.declarationPredicate, this)
