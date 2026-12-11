package io.github.expo.modules.v2.compiler.fir

import io.github.expo.modules.v2.compiler.Identifiers
import org.jetbrains.kotlin.fir.FirSession
import org.jetbrains.kotlin.fir.extensions.FirDeclarationPredicateRegistrar
import org.jetbrains.kotlin.fir.extensions.FirExtensionSessionComponent
import org.jetbrains.kotlin.fir.extensions.predicate.DeclarationPredicate
import org.jetbrains.kotlin.fir.extensions.predicate.LookupPredicate
import org.jetbrains.kotlin.fir.extensions.predicateBasedProvider
import org.jetbrains.kotlin.fir.symbols.impl.FirClassSymbol

class ViewPropsPredicates(session: FirSession) : FirExtensionSessionComponent(session) {
  val predicate: DeclarationPredicate = DeclarationPredicate.create {
    annotated(Identifiers.FqNames.VIEW_PROPS_ANNOTATION)
  }

  /** The same, for enumerating every such class, as [ModuleHintGenerator] does. */
  val lookupPredicate: LookupPredicate = LookupPredicate.create {
    annotated(Identifiers.FqNames.VIEW_PROPS_ANNOTATION)
  }

  override fun FirDeclarationPredicateRegistrar.registerPredicates() {
    register(predicate)
    register(lookupPredicate)
  }
}

val FirSession.viewPropsPredicates: ViewPropsPredicates by FirSession.sessionComponentAccessor<ViewPropsPredicates>()

fun FirClassSymbol<*>.isViewProps(session: FirSession): Boolean =
  session.predicateBasedProvider.matches(session.viewPropsPredicates.predicate, this)

/**
 * Whether the plugin generates a decoder for this `@ViewProps` class: a plain class, not generic,
 * not a value class, which cannot be cloned, and not a `@Record`, which has a companion codec of its
 * own. The checker reports the others.
 */
fun FirClassSymbol<*>.canCarryAViewPropsDecoder(session: FirSession): Boolean =
  classKind == org.jetbrains.kotlin.descriptors.ClassKind.CLASS &&
    typeParameterSymbols.isEmpty() &&
    !rawStatus.isInline && !rawStatus.isValue &&
    !isRecord(session)
