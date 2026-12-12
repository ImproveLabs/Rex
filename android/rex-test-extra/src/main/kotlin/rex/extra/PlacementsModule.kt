package rex.extra

import dev.improve.rex.Rex
import dev.improve.rex.RexModule
import io.github.expo.modules.v2.Module
import rex.extra.shared.Anchor
import rex.extra.shared.Placement

/**
 * A module of this Gradle project using types another crate declares in Rust (`rust/rex-shared-types`), whose Kotlin
 * that crate writes here once (`shared/SharedTypes.kt`). The `Changes` module of `rex-test` uses them too: one Kotlin
 * class each, one Rust type each.
 */
@RexModule(name = "Placements")
class PlacementsModule : Module() {
  /** Moves a placement across, keeping what it is attached to. */
  @Rex
  fun nudge(placement: Placement, dx: Double): Placement = placement.copy(x = placement.x + dx)

  /** The anchors a placement can have, one of each case. */
  @Rex
  fun anchors(): List<Anchor> = listOf(Anchor.Room, Anchor.Window(7), Anchor.Hand(left = true, offset = 0.25))
}
