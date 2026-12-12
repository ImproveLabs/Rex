// Written by hand in the form rex-codegen generates (REX.md, Appendix A), until it generates this file.
package rex.test

import dev.improve.rex.Rex
import dev.improve.rex.RexPin
import dev.improve.rex.RexSpec
import dev.improve.rex.RustOnly
import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.Module
import rex.extra.shared.Anchor
import rex.extra.shared.Placement

@RexSpec(name = "Changes")
abstract class ChangesSpec : Module() {
  @Event @RustOnly @RexPin(fingerprint = "122d7ffe1eef26b0")
  val onChange = event<Change>()

  @Rex @RustOnly @RexPin(fingerprint = "c435253e1edc2796", shape = "(b)b")
  abstract fun echo(change: Change): Change

  /** Kotlin hands the change to Rust's closure and returns what it answers. */
  @Rex @RustOnly @RexPin(fingerprint = "d7b39626ed268872", shape = "(bf)b")
  abstract fun relay(change: Change, through: (Change) -> Change): Change

  @Rex @RustOnly @RexPin(fingerprint = "1a92b7abd7619df9", shape = "(b)V")
  abstract fun announce(change: Change)

  @Rex @RustOnly @get:RexPin(fingerprint = "1ebc4da24059859a", shape = "()b") @set:RexPin(fingerprint = "08e26a7b3f9020e0", shape = "(b)V")
  abstract var last: Change?

  /** A union Kotlin declares, holding another union directly and in a record: Rust's codec is generated for it. */
  @Rex @RustOnly @RexPin(fingerprint = "9773b8b85c25fe08", shape = "(b)b")
  abstract fun aim(aim: Aim): Aim

  /** Types another crate declares in Rust (`rust/rex-shared-types`), in a member, a closure and an event. */
  @Event @RexPin(fingerprint = "f25c57999a0cc725")
  val onPlaced = event<Placement>()

  @Rex @RexPin(fingerprint = "68c8e3d860c253d8", shape = "(b)b")
  abstract fun place(placement: Placement): Placement

  /** Kotlin hands the placement to Rust's closure and returns the anchor it answers. */
  @Rex @RexPin(fingerprint = "2b902b4decf11103", shape = "(bf)b")
  abstract fun reanchor(placement: Placement, through: (Placement) -> Anchor): Placement

  /** A Rust-declared record of unsigned integers, which Kotlin holds in Int and Long fields. */
  @Rex @RexPin(fingerprint = "3321343c41f3920c", shape = "(b)b")
  abstract fun sizes(sizes: Sizes): Sizes

  /** A `u8` field Kotlin sets past 255: Rust refuses it. */
  @Rex @RexPin(fingerprint = "58a8afe15348555f", shape = "()b")
  abstract fun pastSizes(): Sizes

  /** JavaScript still sees what is not `@RustOnly`. */
  @Rex @RexPin(fingerprint = "b6b685a084509a00", shape = "()I")
  abstract fun seen(): Int
}
