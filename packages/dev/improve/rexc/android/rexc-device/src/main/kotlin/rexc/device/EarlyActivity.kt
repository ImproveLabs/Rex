package rexc.device

import android.app.Activity
import android.os.Bundle
import dev.improve.rexc.PerActivity
import dev.improve.rexc.RexcActivities

/**
 * An activity that reads what Rexc knows of it before calling `super.onCreate`, as an app's activity does when it
 * sets up per-activity modules first: its id, its per-activity state and whether it is the activity in front.
 * `EarlyActivityTest` reads what it saw.
 */
class EarlyActivity : Activity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    val id = RexcActivities.activityId(this)?.value
    val state = states?.getOrNull(this)
    val front = RexcActivities.currentActivity === this
    beforeSuper = "id=$id|state=$state|front=$front"
    super.onCreate(savedInstanceState)
    afterSuper = "id=${RexcActivities.activityId(this)?.value}"
  }

  companion object {
    /** The per-activity state the test made, read before `super.onCreate`. */
    @Volatile var states: PerActivity<String>? = null

    @Volatile var beforeSuper = ""

    @Volatile var afterSuper = ""
  }
}
