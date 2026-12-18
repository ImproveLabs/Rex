package rexc.test

import io.github.expo.modules.v2.async.AsyncContext
import io.github.expo.modules.v2.testsupport.HermesRuntime
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertSame
import kotlin.test.assertTrue
import dev.improve.rexc.RexcHost

/**
 * JavaScript (Hermes, through Expo's unchanged JSI bridge) and Rust call the SAME instance, which
 * Rexc created before any runtime existed and which outlives every runtime.
 */
class JavaScriptAndRustTest {
  private lateinit var host: RexcHost
  private lateinit var module: RexcTestModule

  @BeforeTest
  fun start() {
    // Rust first: Rexc creates every module with no JavaScript anywhere.
    host = RexcHost.start(RexcTestApp.modules)
    module = host.instance("RexcTest") as RexcTestModule
    if (!bridgeLoaded) {
      // The first test of this JVM: nothing has loaded the JSI bridge yet.
      assertFalse(RexcHost.isLibraryLoaded("expo-modules-v2"))
      bridgeLoaded = true
    }
    // Then, only because this process wants JavaScript, the JSI bridge on top of librexc-core.
    RexcHost.loadJavaScriptBridge()
  }

  @AfterTest
  fun stop() = host.close()

  /** A runtime is only a client of the host: it serves the context Rexc already filled. */
  private fun runtime() = HermesRuntime(AsyncContext(), host.context)

  private companion object {
    var bridgeLoaded = false
  }

  private fun HermesRuntime.text(script: String): String = evaluate("String($script)").getString()

  @Test
  fun `a @RexcUnion crosses Kotlin and Rust both ways, unions inside it too, and @RS members stay out of JavaScript`() {
    val report = RustKit.changes(host)
    assertFalse("FAILED" in report, report)
    assertEquals(31, report.lines().count { it.endsWith(": ok") }, report)
    assertTrue("last cleared: Ok(None)" in report, report)
    assertTrue("subscribe_all heard: [Count(9)]" in report, report)
    runtime().use { js ->
      assertEquals("1", js.text("expo.modules.Changes.seen()"))
      // A type another crate declares, which JavaScript can pass: one Kotlin class for both modules that use it.
      assertEquals("7", js.text("expo.modules.Changes.place({ x: 1, y: 2, anchor: 7 }).anchor"))
      assertEquals("3", js.text("expo.modules.Placements.nudge({ x: 1, y: 2, anchor: 'room' }, 2).x"))
      // Rust's u32 is a Long in Kotlin and a number in JavaScript, every value of it.
      assertEquals(
        "4294967295",
        js.text("expo.modules.Changes.sizes({ small: 255, medium: 65535, large: 4294967295, maybe: null, many: [], named: {} }).large"),
      )
      for (member in listOf("echo", "relay", "announce", "last")) {
        assertEquals("false", js.text("'$member' in expo.modules.Changes"), member)
      }
      // Listening to a @RS event fails at once, naming why, rather than never firing.
      val listened = js.text(
        "(() => { try { expo.modules.Changes.addListener('change', () => {}); return 'added' } " +
          "catch (error) { return error.message } })()",
      )
      assertTrue("'change' is @RS" in listened, listened)
    }
  }

  @Test
  fun `Adder keeps @RS and @JS members on the right sides`() {
    runtime().use { js ->
      assertEquals("false", js.text("'bumpFromRust' in expo.modules.Adder"))
      js.evaluate("expo.modules.Adder.bumpFromJs()")
      assertEquals("bump_from_rust=4 rust_tick=3", RustKit.adderAudience(host))
      val rustTick = js.text(
        "(() => { try { expo.modules.Adder.addListener('rustTick', () => {}); return 'added' } " +
          "catch (error) { return error.message } })()",
      )
      assertTrue("'rustTick' is @RS" in rustTick, rustTick)
      assertEquals(
        "added",
        js.text("(() => { expo.modules.Adder.addListener('jsTick', () => {}); return 'added' })()"),
      )
    }
  }

  @Test
  fun `JavaScript and Rust call one instance, and @JS members run on it too`() {
    runtime().use { js ->
      assertEquals("5", js.text("expo.modules.RexcTest.add(2, 3)"))
      assertTrue("counterAfter=41" in RustKit.sync(host)) // Rust sets counter = 41
      assertEquals("41", js.text("expo.modules.RexcTest.counter"))
      assertEquals("42", js.text("expo.modules.RexcTest.bump()")) // @JS-only member
      assertEquals("STRING:counter=42", js.text("expo.modules.RexcTest.kindOf('x')"))
      assertEquals(42, module.counter)
      assertTrue("counterBefore=42" in RustKit.sync(host))
      assertEquals("{\"x\":1,\"y\":2}", js.text("JSON.stringify(expo.modules.RexcTest.centroid([{x:0,y:0},{x:2,y:4}]))"))
      // Installed closures (`#[rexc(installed)]`) are Rust-only and never exposed to JavaScript.
      for (member in listOf("installProfiles", "installInstalledInt", "profiles", "profilesOrNull", "installedInt", "installedIntOrNull")) {
        assertEquals("false", js.text("'$member' in expo.modules.RexcTest"), member)
      }
    }
  }

  @Test
  fun `one lambda parameter takes a JavaScript function or a Rust closure`() {
    runtime().use { js ->
      // Expo's path, unchanged: a JavaScript function, called on the JavaScript thread.
      js.evaluate("expo.modules.RexcTest.onKey((e) => e.code === 7 && e.name === 'key 7');")
      assertEquals("true", js.text("expo.modules.RexcTest.pressKey(7)"))
      assertEquals("false", js.text("expo.modules.RexcTest.pressKey(8)"))
      assertEquals("true", js.text("expo.modules.RexcTest.twice((x) => x * 3, 2) === 18"))
      // JavaScript functions behind primitive `fun interface`s: boxed, as every JavaScript call is, through the same slots.
      assertEquals(
        "-189 99.75 -0.5 true false",
        js.text(
          "expo.modules.RexcTest.primitives((x) => x * 3, (a, b, c, d, e) => a + 2 + c + d + (e ? 100 : 0), () => {}, " +
            "(v) => v / 2 ** 41, (d) => Object.is(d, -0))",
        ),
      )
      // Then Rust replaces the handler with a closure: the same member, the same lambda type.
      assertTrue("pressKey(4): true" in RustKit.closures(host))
    }
  }

  @Test
  fun `one emit reaches JavaScript and Rust`() {
    runtime().use { js ->
      js.evaluate("globalThis.seen = []; globalThis.sub = expo.modules.RexcTest.addListener('tick', (t) => seen.push(t.count + ':' + t.label));")
      val sink = RustKit.subscribe(host)
      module.emitTick(1) // Kotlin, on the JS thread
      RustKit.emit(host, 2) // Rust, on the JS thread: ticks 1 and 2
      assertEquals("1:tick 1,1:tick 1,2:tick 2", js.text("seen.join()"))
      assertEquals("1:tick 1:None,1:tick 1:None,2:tick 2:Some((2.0, 0.0))", RustKit.received(sink))
      RustKit.unsubscribe(sink)
    }
  }

  @Test
  fun `the hooks follow one count across JavaScript and Rust, in all four orders`() {
    runtime().use { js ->
      val addJs = { js.evaluate("globalThis.sub = expo.modules.RexcTest.addListener('tick', () => {});") }
      val removeJs = { js.evaluate("sub.remove();") }
      var sink = 0L
      val addRust = { sink = RustKit.subscribe(host) }
      val removeRust = { RustKit.unsubscribe(sink) }
      val orders = mapOf(
        "JS first, JS leaves first" to listOf(addJs, addRust, removeJs, removeRust),
        "JS first, Rust leaves first" to listOf(addJs, addRust, removeRust, removeJs),
        "Rust first, Rust leaves first" to listOf(addRust, addJs, removeRust, removeJs),
        "Rust first, JS leaves first" to listOf(addRust, addJs, removeJs, removeRust),
      )
      for ((order, steps) in orders) {
        val starts = module.starts.get()
        val stops = module.stops.get()
        val observed = mutableListOf<Boolean>()
        for (step in steps) {
          step()
          observed += module.onTick.isObserved
        }
        assertEquals(1, module.starts.get() - starts, "$order: onStartObserving")
        assertEquals(1, module.stops.get() - stops, "$order: onStopObserving")
        assertEquals(listOf(true, true, true, false), observed, "$order: isObserved")
      }
    }
  }

  @Test
  fun `the instance and Rust's subscription survive runtimes being torn down and replaced`() {
    val sink = RustKit.subscribe(host)
    module.emitTick(1)
    runtime().use { js ->
      assertSame(module, host.instance("RexcTest"))
      js.evaluate("expo.modules.RexcTest.bump()")
      module.emitTick(2)
    } // a reload: the runtime goes, the module stays
    assertTrue(module.onTick.isObserved, "Rust still observes")
    module.emitTick(3)
    runtime().use { js ->
      assertEquals("2", js.text("expo.modules.RexcTest.bump()")) // the same instance's state
      module.emitTick(4)
    }
    module.emitTick(5)
    assertEquals(5, Regex(":tick ").findAll(RustKit.received(sink)).count(), RustKit.received(sink))
    assertEquals(1, module.starts.get())
    RustKit.unsubscribe(sink)
    assertEquals(1, module.stops.get())
  }

  @Test
  fun `two runtimes at once share the instance, each with its own listeners`() {
    runtime().use { a ->
      runtime().use { b ->
        a.evaluate("globalThis.seen = []; globalThis.sub = expo.modules.RexcTest.addListener('tick', (t) => seen.push('a' + t.count));")
        b.evaluate("globalThis.seen = []; globalThis.sub = expo.modules.RexcTest.addListener('tick', (t) => seen.push('b' + t.count));")
        val sink = RustKit.subscribe(host)
        assertEquals(1, module.starts.get())
        module.emitTick(7)
        assertEquals("a7", a.text("seen.join()"))
        assertEquals("b7", b.text("seen.join()"))
        assertEquals("7:tick 7:None", RustKit.received(sink))
        a.text("expo.modules.RexcTest.bump()")
        assertEquals("2", b.text("expo.modules.RexcTest.bump()"))
        a.evaluate("sub.remove()")
        RustKit.unsubscribe(sink)
        assertEquals(0, module.stops.get(), "b still listens")
        b.evaluate("sub.remove()")
        assertEquals(1, module.stops.get())
      }
    }
  }
}
