package io.github.expo.modules.v2.compiler.fir

import io.github.expo.modules.v2.compiler.Identifiers
import org.jetbrains.kotlin.descriptors.ClassKind
import org.jetbrains.kotlin.fir.FirSession
import org.jetbrains.kotlin.fir.extensions.FirDeclarationPredicateRegistrar
import org.jetbrains.kotlin.fir.extensions.FirExtensionSessionComponent
import org.jetbrains.kotlin.fir.extensions.predicate.DeclarationPredicate
import org.jetbrains.kotlin.fir.extensions.predicateBasedProvider
import org.jetbrains.kotlin.fir.symbols.impl.FirClassSymbol

class ExpoViewPredicates(session: FirSession) : FirExtensionSessionComponent(session) {
  val predicate: DeclarationPredicate = DeclarationPredicate.create {
    annotated(Identifiers.FqNames.EXPO_VIEW_ANNOTATION)
  }

  override fun FirDeclarationPredicateRegistrar.registerPredicates() {
    register(predicate)
  }
}

val FirSession.expoViewPredicates: ExpoViewPredicates by FirSession.sessionComponentAccessor<ExpoViewPredicates>()

fun FirClassSymbol<*>.isExpoView(session: FirSession): Boolean =
  session.predicateBasedProvider.matches(session.expoViewPredicates.predicate, this)

/**
 * Whether the plugin generates a view definition for this `@ExpoView` class: a plain class, not
 * generic, and none of the classes that get generated members of their own. The checker reports the
 * others.
 */
fun FirClassSymbol<*>.canCarryAViewDefinition(session: FirSession): Boolean =
  classKind == ClassKind.CLASS &&
    typeParameterSymbols.isEmpty() &&
    !isRecord(session) &&
    !isViewProps(session)
