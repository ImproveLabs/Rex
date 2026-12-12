package rex.test

import dev.improve.rex.Rex
import dev.improve.rex.RexModule
import dev.improve.rex.RexUnion
import dev.improve.rex.RustOnly
import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.Record

/**
 * A union Rust declares (`rust/rex-android-testkit/src/changes.rs`, generated into `Changes.kt` as a `@RexUnion`)
 * through every kind of member, both ways: a parameter and a result, a closure's argument and result, a property and
 * an event. JavaScript can't pass it, so each is `@RustOnly`.
 */
@RexModule(name = "Changes")
class ChangesModule : Module() {
  @Event
  @RustOnly
  val onChange = event<Change>()

  @Rex
  @RustOnly
  fun echo(change: Change): Change = change

  /** Kotlin hands the change to Rust's closure and returns what it answers. */
  @Rex
  @RustOnly
  fun relay(change: Change, through: (Change) -> Change): Change = through(change)

  @Rex
  @RustOnly
  fun announce(change: Change) {
    onChange(change)
  }

  @Rex
  @RustOnly
  var last: Change? = null

  /** A union Kotlin declares, holding another union directly and in a record: Rust's codec is generated for it. */
  @Rex
  @RustOnly
  fun aim(aim: Aim): Aim = aim

  /** JavaScript still sees what is not `@RustOnly`. */
  @Rex
  fun seen(): Int = 1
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
