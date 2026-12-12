// Written by hand in the form rex-codegen generates (REX.md, Appendix A), until it generates this file.
package rex.extra

import dev.improve.rex.Rex
import dev.improve.rex.RexPin
import dev.improve.rex.RexSpec
import io.github.expo.modules.v2.Module
import rex.extra.shared.Anchor
import rex.extra.shared.Placement

@RexSpec(name = "Placements")
abstract class PlacementsSpec : Module() {
  /** Moves a placement across, keeping what it is attached to. */
  @Rex @RexPin(fingerprint = "1e18e3af938b23cb", shape = "(bD)b")
  abstract fun nudge(placement: Placement, dx: Double): Placement

  /** The anchors a placement can have, one of each case. */
  @Rex @RexPin(fingerprint = "381ad7520f413c25", shape = "()b")
  abstract fun anchors(): List<Anchor>
}
