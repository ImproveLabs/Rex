package rexc.extra

import dev.improve.rexc.Rexc
import dev.improve.rexc.RexcModule
import io.github.expo.modules.v2.Module
import rexc.extra.shared.Anchor
import rexc.extra.shared.Placement

/**
 * A module of this Gradle project using types another crate declares in Rust (`rust/rexc-shared-types`), whose Kotlin
 * that crate writes here once (`shared/SharedTypes.kt`). The `Changes` module of `rexc-test` uses them too: one Kotlin
 * class each, one Rust type each.
 */
@RexcModule
class PlacementsModule : PlacementsSpec() {
  override fun nudge(placement: Placement, dx: Double): Placement = placement.copy(x = placement.x + dx)

  override fun anchors(): List<Anchor> = listOf(Anchor.Room, Anchor.Window(7), Anchor.Hand(left = true, offset = 0.25))
}
