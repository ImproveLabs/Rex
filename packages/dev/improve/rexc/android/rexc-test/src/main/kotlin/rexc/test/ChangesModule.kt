package rexc.test

import dev.improve.rexc.RexcModule
import rexc.extra.shared.Anchor
import rexc.extra.shared.Placement

/**
 * A union Rust declares (rexc-android-mocks' declarations, generated into `Types.kt` as a `@RexcUnion`)
 * through every kind of member, both ways: a parameter and a result, a closure's argument and result, a property and
 * an event. JavaScript can't pass it, so each is `@RS`.
 */
@RexcModule
class ChangesModule : ChangesSpec() {
  override fun echo(change: Change): Change = change

  override fun relay(change: Change, through: RexcCallback_Change_To_Change_248cf5c3699dc6ab): Change = through(change)

  override fun announce(change: Change) {
    onChange(change)
  }

  override var last: Change? = null

  override fun aim(aim: Aim): Aim = aim

  override fun place(placement: Placement): Placement {
    onPlaced(placement)
    return placement
  }

  override fun reanchor(placement: Placement, through: RexcCallback_Placement_To_Anchor_5845bf7df32ec9af): Placement =
    placement.copy(anchor = through(placement))

  override fun sizes(sizes: Sizes): Sizes = sizes

  override fun pastSizes(): Sizes = Sizes(small = 256, medium = 0, large = 0, maybe = null, many = emptyList(), named = emptyMap())

  override fun seen(): Int = 1
}
