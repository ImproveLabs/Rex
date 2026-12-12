package dev.improve.rex.extra

import android.app.Activity
import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.Record
import io.github.expo.modules.v2.react.androidContext
import io.github.expo.modules.v2.react.currentActivity
import io.github.expo.modules.v2.react.reactContext
import java.lang.ref.WeakReference
import dev.improve.rex.ActivityId
import dev.improve.rex.Rex
import dev.improve.rex.RexModule
import dev.improve.rex.perActivity
import dev.improve.rex.requireCurrentActivity

@Record
data class ActivityChange(val activity: ActivityId, val state: String)

/**
 * A per-activity service, as the smallest model: ONE app-wide instance (Rust and every
 * React host call it) with state per live activity from [perActivity]. Rust passes the activity's
 * typed id in each call; after the activity is destroyed a call with it fails with ERR_ACTIVITY_GONE.
 */
@RexModule(name = "ActivityServices")
class ActivityServicesModule : Module() {
  private class Services(activity: Activity) {
    val activity = WeakReference(activity)
    val name: String = activity.javaClass.simpleName
    @Volatile var calls = 0
  }

  @Event
  val onActivityChange = event<ActivityChange>()

  private val services = perActivity(onDestroyed = { id, _ -> onActivityChange.emit(ActivityChange(id, "destroyed")) }) { id, activity ->
    Services(activity).also { onActivityChange.emit(ActivityChange(id, "created")) }
  }

  @Rex
  fun activities(): List<ActivityId> = services.ids

  /** Uses the per-activity state: fails once the activity is gone. */
  @Rex
  fun describe(activity: ActivityId): String {
    val state = services[activity]
    state.calls++
    return "${state.name}#${state.calls}:${if (state.activity.get()?.isFinishing == true) "finishing" else "live"}"
  }

  /** The app-wide context and the activity in front, the same with and without React. */
  @Rex
  fun environment(): String =
    "package=${androidContext.packageName}|front=${currentActivity?.javaClass?.simpleName ?: "none"}"

  /** Needs the activity in front: ERR_NO_ACTIVITY in a process with none (a service's own process). */
  @Rex
  fun front(): String = requireCurrentActivity().javaClass.simpleName

  /** Needs React Native's context, which a Rex host's module never has: ERR_NO_REACT_CONTEXT. */
  @Rex
  fun reactPackage(): String = reactContext.packageName
}
