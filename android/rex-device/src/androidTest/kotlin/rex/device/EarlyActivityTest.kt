package rex.device

import android.app.Activity
import android.app.Application
import android.content.Intent
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import io.github.expo.modules.v2.Module
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import org.junit.runner.RunWith
import dev.improve.rex.RexActivities
import dev.improve.rex.RexAndroidContext
import dev.improve.rex.perActivity
import rex.test.RexTestApp
import rex.test.RustKit

/**
 * An activity is known to Rex from the start of its own `onCreate` (`onActivityPreCreated`, Android 10 and later):
 * before `super.onCreate` it has its id, its per-activity state, and it is the activity in front when no other is;
 * it is created exactly once (no second id from `onActivityCreated`, and `adopt()` does nothing for it); and Rust's
 * `on_activity` hears one creation.
 */
@RunWith(AndroidJUnit4::class)
class EarlyActivityTest {
  @Test
  fun anActivityHasItsIdAndStateBeforeSuperOnCreateAndIsCreatedOnce() {
    val instrumentation = InstrumentationRegistry.getInstrumentation()
    val app = instrumentation.targetContext.applicationContext as Application
    val host = RexAndroidContext.start(app, RexTestApp.modules)
    try {
      val watch = RustKit.watchActivities(host)
      val creations = ConcurrentHashMap<Int, AtomicInteger>()
      val states = (host.instance("ActivityServices") as Module).perActivity { id, activity ->
        creations.getOrPut(id.value) { AtomicInteger() }.incrementAndGet()
        "${activity.javaClass.simpleName}@${id.value}"
      }
      EarlyActivity.states = states
      val frontBefore = RexActivities.currentActivity

      val activity: Activity = instrumentation.startActivitySync(
        Intent(app, EarlyActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
      )
      instrumentation.waitForIdleSync()
      val id = checkNotNull(RexActivities.id(activity))

      // Before super.onCreate: the id, the state made for it, and the front (when no other activity was).
      assertEquals("id=$id|state=EarlyActivity@$id|front=${frontBefore == null}", EarlyActivity.beforeSuper)
      assertEquals("id=$id", EarlyActivity.afterSuper)
      // Created once: one id, one state, one creation for Rust.
      assertEquals(1, RexActivities.ids.count { it == id })
      assertEquals(1, creations[id]?.get())
      RexActivities.adopt(activity)
      assertEquals(id, RexActivities.id(activity))
      assertEquals(1, RexActivities.ids.count { it == id })
      assertEquals(1, creations[id]?.get())
      val report = RustKit.activityReport(watch, id)
      println("RexEarlyActivity: ${EarlyActivity.beforeSuper} $report")
      val lifecycle = report.substringAfter("lifecycle=").substringBefore("|")
      assertEquals(1, Regex("\"$id:created\"").findAll(lifecycle).count(), report)
      val events = report.substringAfter("events=").substringBefore("|")
      assertEquals(1, Regex("\"$id:created\"").findAll(events).count(), report)

      instrumentation.runOnMainSync { activity.finish() }
      val deadline = System.nanoTime() + 10_000_000_000
      while (id in RexActivities.ids && System.nanoTime() < deadline) {
        instrumentation.waitForIdleSync()
        Thread.sleep(20)
      }
      assertTrue(id !in RexActivities.ids)
      RustKit.unwatchActivities(watch)
    } finally {
      EarlyActivity.states = null
      host.close()
    }
  }
}
