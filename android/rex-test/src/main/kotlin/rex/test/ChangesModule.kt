package rex.test

import dev.improve.rex.Rex
import dev.improve.rex.RexModule
import dev.improve.rex.RustOnly
import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.Module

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

  /** JavaScript still sees what is not `@RustOnly`. */
  @Rex
  fun seen(): Int = 1
}
