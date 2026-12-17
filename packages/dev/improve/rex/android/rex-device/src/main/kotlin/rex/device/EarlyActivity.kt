package rex.device

import android.app.Activity
import android.os.Bundle
import dev.improve.rex.PerActivity
import dev.improve.rex.RexActivities

/**
 * An activity that reads what Rex knows of it before calling `super.onCreate`, as an app's activity does when it
 * sets up per-activity modules first: its id, its per-activity state and whether it is the activity in front.
 * `EarlyActivityTest` reads what it saw.
 */
class EarlyActivity : Activity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    val id = RexActivities.activityId(this)?.value
    val state = states?.getOrNull(this)
    val front = RexActivities.currentActivity === this
    beforeSuper = "id=$id|state=$state|front=$front"
    super.onCreate(savedInstanceState)
    afterSuper = "id=${RexActivities.activityId(this)?.value}"
  }

  companion object {
    /** The per-activity state the test made, read before `super.onCreate`. */
    @Volatile var states: PerActivity<String>? = null

    @Volatile var beforeSuper = ""

    @Volatile var afterSuper = ""
  }
}
