package rexc.test

import dev.improve.rexc.RexcModule

/** `Reaches`: a union with a tag, a case of one named value and a case of two, through a parameter and a result. */
@RexcModule
class ReachModule : ReachesSpec() {
  override fun widen(reach: Reach): Reach = when (reach) {
    Reach.Nowhere -> Reach.Start(online = false)
    is Reach.Start -> Reach.Span(from = 0, to = if (reach.online) 2 else 1)
    is Reach.Span -> Reach.Span(from = reach.from - 1, to = reach.to + 1)
  }
}
