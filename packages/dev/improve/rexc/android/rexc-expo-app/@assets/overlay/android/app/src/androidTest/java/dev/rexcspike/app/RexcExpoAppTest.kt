package dev.rexcspike.app

import android.app.Application
import android.content.Intent
import android.os.SystemClock
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.FixMethodOrder
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.MethodSorters

/**
 * Rexc in a real Expo SDK 59 app (React Native 0.89, Hermes, new architecture) on ART. Names are
 * ordered: a and b depend on the state Application.onCreate left. Every React host here is
 * headless (no Activity, no surface); the Activity in h is a plain one.
 */
@RunWith(AndroidJUnit4::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class RexcExpoAppTest {
  private val app: Application
    get() = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as Application

  private fun log(line: String) {
    Log.i("RexcBench", line)
  }

  private fun state(id: String): JSONObject {
    val text = RexcProbe.command(id, "state")
    log("state[$id] $text")
    return JSONObject(text)
  }

  private fun waitFor(what: String, timeoutMs: Long = 10_000, condition: () -> Boolean) {
    val deadline = SystemClock.uptimeMillis() + timeoutMs
    while (!condition()) {
      check(SystemClock.uptimeMillis() < deadline) { "timed out waiting for $what" }
      SystemClock.sleep(20)
    }
  }

  private val env = "package=dev.rexcspike.app activity=none context=RexcAndroidContext"

  @Test
  fun a_rexcStartsInApplicationOnCreateAndRustCallsBeforeAnyReactHost() {
    log("boot: reactHostsAtBoot=${RexcProbe.reactHostsAtBoot} report=${RexcProbe.bootReport}")
    assertEquals("no React host existed when Rust made its first calls", 0, RexcProbe.reactHostsAtBoot)
    assertFalse("the JSI bridge was not loaded yet", RexcProbe.jsBridgeLoadedAtBoot)
    assertFalse("React Native was not loaded yet", RexcProbe.reactNativeLoadedAtBoot)
    val boot = RexcProbe.bootReport
    assertTrue(boot, boot.startsWith("bound add=5 greet=\"Hello, boot\" centroid=Point { x: 1.0, y: 2.0 } setNote=() note=\"from-rust\" constructions=1 identity="))
    assertTrue(boot, boot.contains("env=[$env] subscribed=true"))
    assertEquals("RexcSpike", RexcProbe.rexcModuleNames())
    assertEquals(1, RexcProbe.rexcConstructions())
    assertEquals(0, RexcProbe.plainConstructions())
  }

  @Test
  fun b_hermesCallsTheSameInstanceAndPlainExpoModuleStaysStock() {
    val id = RexcProbe.startHost(app)
    try {
      val s = state(id)
      assertEquals("set from Rust in Application.onCreate, read from JS", "from-rust", s.getString("note"))
      assertEquals(RexcProbe.kotlinIdentity(), s.getInt("identity"))
      assertEquals(RexcProbe.kotlinIdentity().toString(), RexcProbe.rustIdentity())
      assertEquals(1, s.getInt("constructions"))
      assertEquals(1, RexcProbe.rexcConstructions())
      assertEquals(5, s.getInt("add"))
      assertEquals("Hello, js", s.getString("greet"))
      assertEquals(1.0, s.getJSONObject("centroid").getDouble("x"), 0.0)
      assertEquals("the @JS member is there for JS", "function", s.getString("jsOnly"))
      assertEquals(env, s.getString("environment"))
      // The plain @ExpoModule: Expo created it for this host, in the host's AppExpoContext.
      assertEquals("serial=1 context=ReactExpoContext cache=cache", s.getString("plain"))
      assertEquals(1, RexcProbe.plainConstructions())

      assertEquals("from-js", RexcProbe.command(id, "setNote", "from-js"))
      assertEquals("set from JS, read from Rust", "\"from-js\"", RexcProbe.rustNote())
      assertEquals("()", RexcProbe.rustSetNote("from-rust-again"))
      assertEquals("from-rust-again", state(id).getString("note"))
    } finally {
      RexcProbe.destroyHost(id)
    }
  }

  @Test
  fun c_oneEmitReachesRustAndJavaScriptOnceAndListenerCountsCombine() {
    val id = RexcProbe.startHost(app)
    try {
      assertEquals("ok", RexcProbe.command(id, "subPing"))
      val rustBefore = RexcProbe.rustPings()
      assertEquals("()", RexcProbe.rustPing(41))
      assertEquals("emitted from Rust", "41:rust", RexcProbe.command(id, "pings"))
      assertEquals("ok", RexcProbe.command(id, "emitPing", "42"))
      assertEquals("41:rust,42:js-$id", RexcProbe.command(id, "pings"))
      waitFor("Rust's two pings") { RexcProbe.rustPings().split(",").size >= rustBefore.split(",").filter(String::isNotEmpty).size + 2 }
      val rustNew = RexcProbe.rustPings().removePrefix(rustBefore).removePrefix(",")
      log("rust pings after: $rustNew")
      assertEquals("Ping { count: 41, source: \"rust\" },Ping { count: 42, source: \"js-$id\" }", rustNew)

      // onPulse: only these subscriptions. Each order must start observing once and stop once.
      val orders = listOf("R+ J+ R- J-", "R+ J+ J- R-", "J+ R+ R- J-", "J+ R+ J- R-")
      for (order in orders) {
        val before = RexcProbe.pulseObservers()
        val steps = order.split(" ").map { step ->
          when (step) {
            "R+" -> RexcProbe.rustPulseSubscribe().let { RexcProbe.pulseObservers() }
            "R-" -> RexcProbe.rustPulseUnsubscribe().let { RexcProbe.pulseObservers() }
            "J+" -> RexcProbe.command(id, "subPulse")
            "J-" -> RexcProbe.command(id, "unsubPulse")
            else -> error(step)
          }
        }
        log("order $order: before [$before] steps $steps")
        val starts = Regex("starts=(\\d+)").find(before)!!.groupValues[1].toInt()
        val stops = Regex("stops=(\\d+)").find(before)!!.groupValues[1].toInt()
        assertEquals("observed=true starts=${starts + 1} stops=$stops", steps[0])
        assertEquals("observed=true starts=${starts + 1} stops=$stops", steps[1])
        assertEquals("observed=true starts=${starts + 1} stops=$stops", steps[2])
        assertEquals("observed=false starts=${starts + 1} stops=${stops + 1}", steps[3])
      }
    } finally {
      RexcProbe.destroyHost(id)
    }
  }

  @Test
  fun d_reloadAndHostTeardownKeepTheInstanceAndTheRustSubscription() {
    val identity = RexcProbe.kotlinIdentity()
    val first = RexcProbe.startHost(app)
    assertEquals("ok", RexcProbe.command(first, "subPing"))
    val plainBefore = RexcProbe.plainConstructions()

    val reloaded = RexcProbe.reloadHost(first)
    assertNotEquals(first, reloaded)
    val s = state(reloaded)
    assertEquals(identity, s.getInt("identity"))
    assertEquals(1, s.getInt("constructions"))
    assertEquals("stock: a new plain instance per runtime", plainBefore + 1, RexcProbe.plainConstructions())
    // The old runtime's listener went with it; Rust's subscription from onCreate still delivers.
    assertEquals("()", RexcProbe.rustPing(51))
    waitFor("Rust got 51") { RexcProbe.rustPings().contains("count: 51") }
    assertEquals("", RexcProbe.command(reloaded, "pings"))
    assertTrue(RexcProbe.pingObservers(), RexcProbe.pingObservers().startsWith("observed=true starts=1 "))

    RexcProbe.destroyHost(reloaded)
    assertEquals(identity, RexcProbe.kotlinIdentity())
    assertEquals("()", RexcProbe.rustPing(52))
    waitFor("Rust got 52 with no React host") { RexcProbe.rustPings().contains("count: 52") }

    val recreated = RexcProbe.startHost(app)
    try {
      val t = state(recreated)
      assertEquals(identity, t.getInt("identity"))
      assertEquals(1, t.getInt("constructions"))
      assertEquals(1, RexcProbe.rexcConstructions())
      assertEquals("()", RexcProbe.rustPing(53))
      waitFor("Rust got 53") { RexcProbe.rustPings().contains("count: 53") }
    } finally {
      RexcProbe.destroyHost(recreated)
    }
  }

  @Test
  fun e_twoReactHostsAtOnceShareTheInstanceWithTheirOwnListeners() {
    val a = RexcProbe.startHost(app)
    val b = RexcProbe.startHost(app)
    try {
      val sa = state(a)
      val sb = state(b)
      assertEquals(RexcProbe.kotlinIdentity(), sa.getInt("identity"))
      assertEquals(RexcProbe.kotlinIdentity(), sb.getInt("identity"))
      assertEquals(1, RexcProbe.rexcConstructions())
      assertNotEquals("each host has its own plain module", sa.getString("plain"), sb.getString("plain"))

      assertEquals("ok", RexcProbe.command(a, "subPing"))
      assertEquals("ok", RexcProbe.command(b, "subPing"))
      assertEquals("()", RexcProbe.rustPing(61))
      assertEquals("61:rust", RexcProbe.command(a, "pings"))
      assertEquals("61:rust", RexcProbe.command(b, "pings"))
      assertEquals("ok", RexcProbe.command(a, "unsubPing"))
      assertEquals("()", RexcProbe.rustPing(62))
      assertEquals("61:rust", RexcProbe.command(a, "pings"))
      assertEquals("61:rust,62:rust", RexcProbe.command(b, "pings"))
      waitFor("Rust got 61 and 62 once each") { RexcProbe.rustPings().contains("count: 62") }
      assertEquals(1, Regex("count: 61,").findAll(RexcProbe.rustPings() + ",").count())
      assertEquals(1, Regex("count: 62,").findAll(RexcProbe.rustPings() + ",").count())
    } finally {
      RexcProbe.destroyHost(a)
      RexcProbe.destroyHost(b)
    }
    assertEquals(1, RexcProbe.rexcConstructions())
  }

  @Test
  fun f_aJavaScriptFunctionAndARustClosureGoToTheSameMember() {
    val id = RexcProbe.startHost(app)
    try {
      assertEquals("8", RexcProbe.command(id, "apply", "7"))
      assertEquals("70", RexcProbe.rustApply(7))
      assertEquals(6, RexcProbe.kotlinApply(7))
    } finally {
      RexcProbe.destroyHost(id)
    }
  }

  @Test
  fun g_autolinkingFindsTheModuleAndRustBindsFromItsCompileTimeManifest() {
    val discovered = RexcProbe.discoveredModules()
    log("discovered: $discovered")
    assertTrue(discovered, discovered.split(",").containsAll(listOf("RexcSpikeModule", "PlainSpikeModule")))
    assertEquals("only the @RexcModule is Rexc's", "RexcSpike", RexcProbe.rexcModuleNames())
    // The generated bindings bind every member by name, shape and fingerprint, or fail.
    assertTrue(RexcProbe.bootReport.startsWith("bound "))
  }

  @Test
  fun h_androidContextAndCurrentActivityWithAndWithoutAReactHost() {
    assertEquals("no React host, no Activity", env, RexcProbe.rustEnvironment())
    val instrumentation = InstrumentationRegistry.getInstrumentation()
    val intent = Intent(app, ProbeActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    val activity = instrumentation.startActivitySync(intent)
    try {
      val withActivity = env.replace("activity=none", "activity=ProbeActivity")
      waitFor("Rexc sees the Activity") { RexcProbe.rustEnvironment() == withActivity }
      val id = RexcProbe.startHost(app)
      try {
        assertEquals("with a React host, from JS", withActivity, state(id).getString("environment"))
        assertEquals("with a React host, from Rust", withActivity, RexcProbe.rustEnvironment())
      } finally {
        RexcProbe.destroyHost(id)
      }
      assertEquals("after the host is gone", withActivity, RexcProbe.rustEnvironment())
    } finally {
      instrumentation.runOnMainSync { activity.finish() }
    }
    waitFor("the Activity is gone", 10_000) { RexcProbe.rustEnvironment() == env }
  }

  @Test
  fun z_benchmark() {
    log("device=${android.os.Build.MANUFACTURER} ${android.os.Build.MODEL} sdk=${android.os.Build.VERSION.SDK_INT}")
    RexcProbe.nativeBench().forEach(::log)
    val id = RexcProbe.startHost(app)
    try {
      val result = JSONObject(RexcProbe.command(id, "bench", "200000", timeoutMs = 600_000))
      for (name in result.keys()) {
        val rounds = result.getJSONArray(name)
        log(RexcProbe.line(name, List(rounds.length()) { rounds.getDouble(it) }, null))
      }
    } finally {
      RexcProbe.destroyHost(id)
    }
    assertFalse(RexcProbe.hostErrors(), RexcProbe.hostErrors().isNotEmpty())
  }
}
