package rex.test

import dev.improve.rex.Rex
import dev.improve.rex.RexModule
import dev.improve.rex.RexUnion
import dev.improve.rex.RustOnly
import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.Record
import rex.extra.shared.Anchor
import rex.extra.shared.Placement

/**
 * A union Rust declares (`rust/rex-android-testkit/src/changes.rs`, generated into `Changes.kt` as a `@RexUnion`)
 * through every kind of member, both ways: a parameter and a result, a closure's argument and result, a property and
 * an event. JavaScript can't pass it, so each is `@RustOnly`.
 */
@RexModule
class ChangesModule : ChangesSpec() {
  override fun echo(change: Change): Change = change

  override fun relay(change: Change, through: (Change) -> Change): Change = through(change)

  override fun announce(change: Change) {
    onChange(change)
  }

  override var last: Change? = null

  override fun aim(aim: Aim): Aim = aim

  override fun place(placement: Placement): Placement {
    onPlaced(placement)
    return placement
  }

  override fun reanchor(placement: Placement, through: (Placement) -> Anchor): Placement =
    placement.copy(anchor = through(placement))

  override fun sizes(sizes: Sizes): Sizes = sizes

  override fun pastSizes(): Sizes = Sizes(small = 256, medium = 0, large = 0, maybe = null, many = emptyList(), named = emptyMap())

  override fun seen(): Int = 1
}

/** A `@RexUnion` Kotlin declares whose cases hold the `@Union` [Target]: one directly, one in a record. */
@RexUnion
sealed interface Aim {
  @JvmInline
  value class At(val value: Target) : Aim

  @Record
  data class Toward(val target: Target, val previous: Target?, val path: List<Target>) : Aim

  data object Away : Aim
}
