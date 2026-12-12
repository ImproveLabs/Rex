// Written by hand in the form rex-codegen generates (REX.md, Appendix A), until it generates this file.
package dev.improve.rex.extra

import dev.improve.rex.ActivityId
import dev.improve.rex.Rex
import dev.improve.rex.RexPin
import dev.improve.rex.RexSpec
import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.Module

@RexSpec(name = "ActivityServices")
abstract class ActivityServicesSpec : Module() {
  @Event @RexPin(fingerprint = "2f5e04b81f64694d")
  val onActivityChange = event<ActivityChange>()

  @Rex @RexPin(fingerprint = "7532dd20ea550a9e", shape = "()b")
  abstract fun activities(): List<ActivityId>

  /** Uses the per-activity state: fails once the activity is gone. */
  @Rex @RexPin(fingerprint = "8160df788d4199ba", shape = "(b)S")
  abstract fun describe(activity: ActivityId): String

  /** The app-wide context and the activity in front, the same with and without React. */
  @Rex @RexPin(fingerprint = "1e5c2dbfbeb5543c", shape = "()S")
  abstract fun environment(): String

  /** Needs the activity in front: ERR_NO_ACTIVITY in a process with none (a service's own process). */
  @Rex @RexPin(fingerprint = "1e5c2dbfbeb5543c", shape = "()S")
  abstract fun front(): String

  /** Needs React Native's context, which a Rex host's module never has: ERR_NO_REACT_CONTEXT. */
  @Rex @RexPin(fingerprint = "1e5c2dbfbeb5543c", shape = "()S")
  abstract fun reactPackage(): String
}
