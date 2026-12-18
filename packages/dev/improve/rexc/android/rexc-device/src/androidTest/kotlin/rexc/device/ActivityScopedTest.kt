package rexc.device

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
import dev.improve.rexc.ActivityGoneException
import dev.improve.rexc.ActivityId
import dev.improve.rexc.RexcActivities
import dev.improve.rexc.RexcAndroidContext
import dev.improve.rexc.perActivity
import dev.improve.rexc.extra.ActivityServicesModule
import rexc.test.RustKit

/**
 * The Activity-scoped model on ART, with no React Native: one app-wide module instance keeps state
 * per activity, keyed by the id Rexc gives each activity; Rust hears the lifecycle as events, calls
 * with an id, and gets ERR_ACTIVITY_GONE once that activity is destroyed.
 */
@RunWith(AndroidJUnit4::class)
class ActivityScopedTest {
  @Test
  fun rustAddressesPerActivityStateByIdAndGetsAnErrorOnceTheActivityIsGone() {
    val instrumentation = InstrumentationRegistry.getInstrumentation()
    val app = instrumentation.targetContext.applicationContext as Application
    val host = RexcAndroidContext.start(app, RexcDeviceApp.modules)
    try {
      assertTrue(RexcAndroidContext.current === host, "React hosts would serve the Rexc instances")
      assertTrue(host.instance("ActivityServices") is ActivityServicesModule, "started: ${host.moduleNames}")
      val watch = RustKit.watchActivities(host)

      val intent = Intent(app, ProbeActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
      val first = instrumentation.startActivitySync(intent)
      val second = instrumentation.startActivitySync(
        Intent(intent).addFlags(Intent.FLAG_ACTIVITY_MULTIPLE_TASK or Intent.FLAG_ACTIVITY_NEW_DOCUMENT),
      )
      instrumentation.waitForIdleSync()
      val firstId = checkNotNull(RexcActivities.id(first))
      val secondId = checkNotNull(RexcActivities.id(second))

      val live = RustKit.activityReport(watch, firstId)
      println("RexcActivity live: $live")
      assertTrue("events=[\"$firstId:created\", \"$secondId:created\"]" in live, live)
      // The same lifecycle straight from Rexc (rexc::android::on_activity), with no module in between.
      assertTrue("lifecycle=[\"$firstId:created\", \"$secondId:created\"]" in live, live)
      assertTrue("ids=[$firstId, $secondId]" in live, live)
      assertTrue("describe=ProbeActivity#1:live" in live, live)
      // The app id is the build's (`-PrexcAppId`), so the test reads it rather than naming it.
      val app = InstrumentationRegistry.getInstrumentation().targetContext.packageName
      assertTrue("package=$app" in live, live)

      // State made while activities are alive is replayed them first (Rexc tracks them from its start).
      val late = (host.instance("ActivityServices") as Module).perActivity { id, activity -> "${activity.javaClass.simpleName}@${id.value}" }
      assertEquals(listOf(ActivityId(firstId), ActivityId(secondId)), late.ids)
      assertEquals("ProbeActivity@$secondId", late[ActivityId(secondId)])
      // Straight from the activity, with no id in between.
      assertEquals("ProbeActivity@$firstId", late[first])
      assertEquals(ActivityId(secondId), RexcActivities.activityId(second))

      fun finish(activity: android.app.Activity, id: Int) {
        instrumentation.runOnMainSync { activity.finish() }
        val deadline = System.nanoTime() + 10_000_000_000
        while (id in RexcActivities.ids && System.nanoTime() < deadline) {
          instrumentation.waitForIdleSync()
          Thread.sleep(20)
        }
      }

      finish(second, secondId)
      val afterSecond = RustKit.activityReport(watch, secondId)
      println("RexcActivity after second: $afterSecond")
      assertTrue("\"$secondId:destroyed\"" in afterSecond, afterSecond)
      assertTrue("lifecycle=[\"$firstId:created\", \"$secondId:created\", \"$secondId:destroyed\"]" in afterSecond, afterSecond)
      assertTrue("ids=[$firstId]|" in afterSecond, afterSecond)
      assertTrue("describe=Err(ERR_ACTIVITY_GONE ActivityGone)" in afterSecond, afterSecond)
      assertTrue("describe=ProbeActivity#2:live" in RustKit.activityReport(watch, firstId))
      assertEquals(listOf(ActivityId(firstId)), late.ids)
      assertFailsWith<ActivityGoneException> { late[ActivityId(secondId)] }
      assertEquals(null, late.getOrNull(second))
      assertEquals(null, RexcActivities.activityId(second))
      assertFailsWith<IllegalStateException> { late[second] }
      assertEquals("ProbeActivity@$firstId", late.getOrNull(first))

      finish(first, firstId)
      val afterBoth = RustKit.activityReport(watch, firstId)
      println("RexcActivity after both: $afterBoth")
      assertTrue("ids=[]|describe=Err(ERR_ACTIVITY_GONE ActivityGone)" in afterBoth, afterBoth)
      assertTrue("front=none" in afterBoth, afterBoth)
      assertTrue("\"$firstId:destroyed\"]|ids" in afterBoth, afterBoth)
      RustKit.unwatchActivities(watch)
    } finally {
      host.close()
    }
    assertEquals(null, RexcAndroidContext.current)
  }
}
