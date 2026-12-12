package rex.device

import android.app.Application
import android.content.Intent
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlin.test.Test
import io.github.expo.modules.v2.Module
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue
import org.junit.runner.RunWith
import dev.improve.rex.ActivityGoneException
import dev.improve.rex.ActivityId
import dev.improve.rex.RexActivities
import dev.improve.rex.RexAndroidContext
import dev.improve.rex.perActivity
import dev.improve.rex.extra.ActivityServicesModule
import rex.test.RexTestApp
import rex.test.RustKit

/**
 * The Activity-scoped model on ART, with no React Native: one app-wide module instance keeps state
 * per activity, keyed by the id Rex gives each activity; Rust hears the lifecycle as events, calls
 * with an id, and gets ERR_ACTIVITY_GONE once that activity is destroyed.
 */
@RunWith(AndroidJUnit4::class)
class ActivityScopedTest {
  @Test
  fun rustAddressesPerActivityStateByIdAndGetsAnErrorOnceTheActivityIsGone() {
    val instrumentation = InstrumentationRegistry.getInstrumentation()
    val app = instrumentation.targetContext.applicationContext as Application
    val host = RexAndroidContext.start(app, RexTestApp.modules)
    try {
      assertTrue(RexAndroidContext.current === host, "React hosts would serve the Rex instances")
      assertTrue(host.instance("ActivityServices") is ActivityServicesModule, "discovered: ${host.moduleNames}")
      val watch = RustKit.watchActivities(host)

      val intent = Intent(app, ProbeActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
      val first = instrumentation.startActivitySync(intent)
      val second = instrumentation.startActivitySync(
        Intent(intent).addFlags(Intent.FLAG_ACTIVITY_MULTIPLE_TASK or Intent.FLAG_ACTIVITY_NEW_DOCUMENT),
      )
      instrumentation.waitForIdleSync()
      val firstId = checkNotNull(RexActivities.id(first))
      val secondId = checkNotNull(RexActivities.id(second))

      val live = RustKit.activityReport(watch, firstId)
      println("RexActivity live: $live")
      assertTrue("events=[\"$firstId:created\", \"$secondId:created\"]" in live, live)
      // The same lifecycle straight from Rex (rex::android::on_activity), with no module in between.
      assertTrue("lifecycle=[\"$firstId:created\", \"$secondId:created\"]" in live, live)
      assertTrue("ids=[$firstId, $secondId]" in live, live)
      assertTrue("describe=ProbeActivity#1:live" in live, live)
      // The app id is the build's (`-PrexAppId`), so the test reads it rather than naming it.
      val app = InstrumentationRegistry.getInstrumentation().targetContext.packageName
      assertTrue("package=$app" in live, live)

      // State made while activities are alive is replayed them first (Rex tracks them from its start).
      val late = (host.instance("ActivityServices") as Module).perActivity { id, activity -> "${activity.javaClass.simpleName}@${id.value}" }
      assertEquals(listOf(ActivityId(firstId), ActivityId(secondId)), late.ids)
      assertEquals("ProbeActivity@$secondId", late[ActivityId(secondId)])
      // Straight from the activity, with no id in between.
      assertEquals("ProbeActivity@$firstId", late[first])
      assertEquals(ActivityId(secondId), RexActivities.activityId(second))

      fun finish(activity: android.app.Activity, id: Int) {
        instrumentation.runOnMainSync { activity.finish() }
        val deadline = System.nanoTime() + 10_000_000_000
        while (id in RexActivities.ids && System.nanoTime() < deadline) {
          instrumentation.waitForIdleSync()
          Thread.sleep(20)
        }
      }

      finish(second, secondId)
      val afterSecond = RustKit.activityReport(watch, secondId)
      println("RexActivity after second: $afterSecond")
      assertTrue("\"$secondId:destroyed\"" in afterSecond, afterSecond)
      assertTrue("lifecycle=[\"$firstId:created\", \"$secondId:created\", \"$secondId:destroyed\"]" in afterSecond, afterSecond)
      assertTrue("ids=[$firstId]|" in afterSecond, afterSecond)
      assertTrue("describe=Err(ERR_ACTIVITY_GONE ActivityGone)" in afterSecond, afterSecond)
      assertTrue("describe=ProbeActivity#2:live" in RustKit.activityReport(watch, firstId))
      assertEquals(listOf(ActivityId(firstId)), late.ids)
      assertFailsWith<ActivityGoneException> { late[ActivityId(secondId)] }
      assertEquals(null, late.getOrNull(second))
      assertEquals(null, RexActivities.activityId(second))
      assertFailsWith<IllegalStateException> { late[second] }
      assertEquals("ProbeActivity@$firstId", late.getOrNull(first))

      finish(first, firstId)
      val afterBoth = RustKit.activityReport(watch, firstId)
      println("RexActivity after both: $afterBoth")
      assertTrue("ids=[]|describe=Err(ERR_ACTIVITY_GONE ActivityGone)" in afterBoth, afterBoth)
      assertTrue("front=none" in afterBoth, afterBoth)
      assertTrue("\"$firstId:destroyed\"]|ids" in afterBoth, afterBoth)
      RustKit.unwatchActivities(watch)
    } finally {
      host.close()
    }
    assertEquals(null, RexAndroidContext.current)
  }
}
