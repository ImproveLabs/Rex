package dev.improve.rexc.extra

import android.app.Activity
import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.react.androidContext
import io.github.expo.modules.v2.react.currentActivity
import io.github.expo.modules.v2.react.reactContext
import java.lang.ref.WeakReference
import dev.improve.rexc.ActivityId
import dev.improve.rexc.Rexc
import dev.improve.rexc.RexcModule
import dev.improve.rexc.perActivity
import dev.improve.rexc.requireCurrentActivity

/**
 * A per-activity service, as the smallest model: ONE app-wide instance (Rust and every
 * React host call it) with state per live activity from [perActivity]. Rust passes the activity's
 * typed id in each call; after the activity is destroyed a call with it fails with ERR_ACTIVITY_GONE.
 */
@RexcModule
class ActivityServicesModule : ActivityServicesSpec() {
  private class Services(activity: Activity) {
    val activity = WeakReference(activity)
    val name: String = activity.javaClass.simpleName
    @Volatile var calls = 0
  }

  private val services = perActivity(onDestroyed = { id, _ -> onActivityChange.emit(ActivityChange(id, "destroyed")) }) { id, activity ->
    Services(activity).also { onActivityChange.emit(ActivityChange(id, "created")) }
  }

  override fun activities(): List<ActivityId> = services.ids

  override fun describe(activity: ActivityId): String {
    val state = services[activity]
    state.calls++
    return "${state.name}#${state.calls}:${if (state.activity.get()?.isFinishing == true) "finishing" else "live"}"
  }

  override fun environment(): String =
    "package=${androidContext.packageName}|front=${currentActivity?.javaClass?.simpleName ?: "none"}"

  override fun front(): String = requireCurrentActivity().javaClass.simpleName

  override fun reactPackage(): String = reactContext.packageName
}
