package dev.rexspike.app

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
 * Rex in a real Expo SDK 59 app (React Native 0.89, Hermes, new architecture) on ART. Names are
 * ordered: a and b depend on the state Application.onCreate left. Every React host here is
 * headless (no Activity, no surface); the Activity in h is a plain one.
 */
@RunWith(AndroidJUnit4::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class RexExpoAppTest {
  private val app: Application
    get() = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as Application

  private fun log(line: String) {
    Log.i("RexBench", line)
  }

  private fun state(id: String): JSONObject {
    val text = RexProbe.command(id, "state")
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

  private val env = "package=dev.rexspike.app activity=none context=RexAndroidContext"

  @Test
  fun a_rexStartsInApplicationOnCreateAndRustCallsBeforeAnyReactHost() {
    log("boot: reactHostsAtBoot=${RexProbe.reactHostsAtBoot} report=${RexProbe.bootReport}")
    assertEquals("no React host existed when Rust made its first calls", 0, RexProbe.reactHostsAtBoot)
    assertFalse("the JSI bridge was not loaded yet", RexProbe.jsBridgeLoadedAtBoot)
    assertFalse("React Native was not loaded yet", RexProbe.reactNativeLoadedAtBoot)
    val boot = RexProbe.bootReport
    assertTrue(boot, boot.startsWith("bound add=5 greet=\"Hello, boot\" centroid=Point { x: 1.0, y: 2.0 } setNote=() note=\"from-rust\" constructions=1 identity="))
    assertTrue(boot, boot.contains("env=[$env] subscribed=true"))
    assertEquals("RexSpike", RexProbe.rexModuleNames())
    assertEquals(1, RexProbe.rexConstructions())
    assertEquals(0, RexProbe.plainConstructions())
  }

  @Test
  fun b_hermesCallsTheSameInstanceAndPlainExpoModuleStaysStock() {
    val id = RexProbe.startHost(app)
    try {
      val s = state(id)
      assertEquals("set from Rust in Application.onCreate, read from JS", "from-rust", s.getString("note"))
      assertEquals(RexProbe.kotlinIdentity(), s.getInt("identity"))
      assertEquals(RexProbe.kotlinIdentity().toString(), RexProbe.rustIdentity())
      assertEquals(1, s.getInt("constructions"))
      assertEquals(1, RexProbe.rexConstructions())
      assertEquals(5, s.getInt("add"))
      assertEquals("Hello, js", s.getString("greet"))
      assertEquals(1.0, s.getJSONObject("centroid").getDouble("x"), 0.0)
      assertEquals("the @JS member is there for JS", "function", s.getString("jsOnly"))
      assertEquals(env, s.getString("environment"))
      // The plain @ExpoModule: Expo created it for this host, in the host's AppExpoContext.
      assertEquals("serial=1 context=ReactExpoContext cache=cache", s.getString("plain"))
      assertEquals(1, RexProbe.plainConstructions())

      assertEquals("from-js", RexProbe.command(id, "setNote", "from-js"))
      assertEquals("set from JS, read from Rust", "\"from-js\"", RexProbe.rustNote())
      assertEquals("()", RexProbe.rustSetNote("from-rust-again"))
      assertEquals("from-rust-again", state(id).getString("note"))
    } finally {
      RexProbe.destroyHost(id)
    }
  }

  @Test
  fun c_oneEmitReachesRustAndJavaScriptOnceAndListenerCountsCombine() {
    val id = RexProbe.startHost(app)
    try {
      assertEquals("ok", RexProbe.command(id, "subPing"))
      val rustBefore = RexProbe.rustPings()
      assertEquals("()", RexProbe.rustPing(41))
      assertEquals("emitted from Rust", "41:rust", RexProbe.command(id, "pings"))
      assertEquals("ok", RexProbe.command(id, "emitPing", "42"))
      assertEquals("41:rust,42:js-$id", RexProbe.command(id, "pings"))
      waitFor("Rust's two pings") { RexProbe.rustPings().split(",").size >= rustBefore.split(",").filter(String::isNotEmpty).size + 2 }
      val rustNew = RexProbe.rustPings().removePrefix(rustBefore).removePrefix(",")
      log("rust pings after: $rustNew")
      assertEquals("Ping { count: 41, source: \"rust\" },Ping { count: 42, source: \"js-$id\" }", rustNew)

      // onPulse: only these subscriptions. Each order must start observing once and stop once.
      val orders = listOf("R+ J+ R- J-", "R+ J+ J- R-", "J+ R+ R- J-", "J+ R+ J- R-")
      for (order in orders) {
        val before = RexProbe.pulseObservers()
        val steps = order.split(" ").map { step ->
          when (step) {
            "R+" -> RexProbe.rustPulseSubscribe().let { RexProbe.pulseObservers() }
            "R-" -> RexProbe.rustPulseUnsubscribe().let { RexProbe.pulseObservers() }
            "J+" -> RexProbe.command(id, "subPulse")
            "J-" -> RexProbe.command(id, "unsubPulse")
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
      RexProbe.destroyHost(id)
    }
  }

  @Test
  fun d_reloadAndHostTeardownKeepTheInstanceAndTheRustSubscription() {
    val identity = RexProbe.kotlinIdentity()
    val first = RexProbe.startHost(app)
    assertEquals("ok", RexProbe.command(first, "subPing"))
    val plainBefore = RexProbe.plainConstructions()

    val reloaded = RexProbe.reloadHost(first)
    assertNotEquals(first, reloaded)
    val s = state(reloaded)
    assertEquals(identity, s.getInt("identity"))
    assertEquals(1, s.getInt("constructions"))
    assertEquals("stock: a new plain instance per runtime", plainBefore + 1, RexProbe.plainConstructions())
    // The old runtime's listener went with it; Rust's subscription from onCreate still delivers.
    assertEquals("()", RexProbe.rustPing(51))
    waitFor("Rust got 51") { RexProbe.rustPings().contains("count: 51") }
    assertEquals("", RexProbe.command(reloaded, "pings"))
    assertTrue(RexProbe.pingObservers(), RexProbe.pingObservers().startsWith("observed=true starts=1 "))

    RexProbe.destroyHost(reloaded)
    assertEquals(identity, RexProbe.kotlinIdentity())
    assertEquals("()", RexProbe.rustPing(52))
    waitFor("Rust got 52 with no React host") { RexProbe.rustPings().contains("count: 52") }

    val recreated = RexProbe.startHost(app)
    try {
      val t = state(recreated)
      assertEquals(identity, t.getInt("identity"))
      assertEquals(1, t.getInt("constructions"))
      assertEquals(1, RexProbe.rexConstructions())
      assertEquals("()", RexProbe.rustPing(53))
      waitFor("Rust got 53") { RexProbe.rustPings().contains("count: 53") }
    } finally {
      RexProbe.destroyHost(recreated)
    }
  }

  @Test
  fun e_twoReactHostsAtOnceShareTheInstanceWithTheirOwnListeners() {
    val a = RexProbe.startHost(app)
    val b = RexProbe.startHost(app)
    try {
      val sa = state(a)
      val sb = state(b)
      assertEquals(RexProbe.kotlinIdentity(), sa.getInt("identity"))
      assertEquals(RexProbe.kotlinIdentity(), sb.getInt("identity"))
      assertEquals(1, RexProbe.rexConstructions())
      assertNotEquals("each host has its own plain module", sa.getString("plain"), sb.getString("plain"))

      assertEquals("ok", RexProbe.command(a, "subPing"))
      assertEquals("ok", RexProbe.command(b, "subPing"))
      assertEquals("()", RexProbe.rustPing(61))
      assertEquals("61:rust", RexProbe.command(a, "pings"))
      assertEquals("61:rust", RexProbe.command(b, "pings"))
      assertEquals("ok", RexProbe.command(a, "unsubPing"))
      assertEquals("()", RexProbe.rustPing(62))
      assertEquals("61:rust", RexProbe.command(a, "pings"))
      assertEquals("61:rust,62:rust", RexProbe.command(b, "pings"))
      waitFor("Rust got 61 and 62 once each") { RexProbe.rustPings().contains("count: 62") }
      assertEquals(1, Regex("count: 61,").findAll(RexProbe.rustPings() + ",").count())
      assertEquals(1, Regex("count: 62,").findAll(RexProbe.rustPings() + ",").count())
    } finally {
      RexProbe.destroyHost(a)
      RexProbe.destroyHost(b)
    }
    assertEquals(1, RexProbe.rexConstructions())
  }

  @Test
  fun f_aJavaScriptFunctionAndARustClosureGoToTheSameMember() {
    val id = RexProbe.startHost(app)
    try {
      assertEquals("8", RexProbe.command(id, "apply", "7"))
      assertEquals("70", RexProbe.rustApply(7))
      assertEquals(6, RexProbe.kotlinApply(7))
    } finally {
      RexProbe.destroyHost(id)
    }
  }

  @Test
  fun g_autolinkingFindsTheModuleAndRustBindsFromItsCompileTimeManifest() {
    val discovered = RexProbe.discoveredModules()
    log("discovered: $discovered")
    assertTrue(discovered, discovered.split(",").containsAll(listOf("RexSpikeModule", "PlainSpikeModule")))
    assertEquals("only the @RexModule is Rex's", "RexSpike", RexProbe.rexModuleNames())
    // The generated bindings bind every member by name, shape and fingerprint, or fail.
    assertTrue(RexProbe.bootReport.startsWith("bound "))
  }

  @Test
  fun h_androidContextAndCurrentActivityWithAndWithoutAReactHost() {
    assertEquals("no React host, no Activity", env, RexProbe.rustEnvironment())
    val instrumentation = InstrumentationRegistry.getInstrumentation()
    val intent = Intent(app, ProbeActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    val activity = instrumentation.startActivitySync(intent)
    try {
      val withActivity = env.replace("activity=none", "activity=ProbeActivity")
      waitFor("Rex sees the Activity") { RexProbe.rustEnvironment() == withActivity }
      val id = RexProbe.startHost(app)
      try {
        assertEquals("with a React host, from JS", withActivity, state(id).getString("environment"))
        assertEquals("with a React host, from Rust", withActivity, RexProbe.rustEnvironment())
      } finally {
        RexProbe.destroyHost(id)
      }
      assertEquals("after the host is gone", withActivity, RexProbe.rustEnvironment())
    } finally {
      instrumentation.runOnMainSync { activity.finish() }
    }
    waitFor("the Activity is gone", 10_000) { RexProbe.rustEnvironment() == env }
  }

  @Test
  fun z_benchmark() {
    log("device=${android.os.Build.MANUFACTURER} ${android.os.Build.MODEL} sdk=${android.os.Build.VERSION.SDK_INT}")
    RexProbe.nativeBench().forEach(::log)
    val id = RexProbe.startHost(app)
    try {
      val result = JSONObject(RexProbe.command(id, "bench", "200000", timeoutMs = 600_000))
      for (name in result.keys()) {
        val rounds = result.getJSONArray(name)
        log(RexProbe.line(name, List(rounds.length()) { rounds.getDouble(it) }, null))
      }
    } finally {
      RexProbe.destroyHost(id)
    }
    assertFalse(RexProbe.hostErrors(), RexProbe.hostErrors().isNotEmpty())
  }
}
