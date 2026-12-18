package rexc.test

import java.util.concurrent.TimeUnit
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import dev.improve.rexc.RexcHost
import rexc.extra.ClipboardModule

/**
 * Rust calls the Kotlin modules in a process that never loads JSI, Hermes or React Native: only
 * librexc-core and the Rust test kit. This class runs in a JVM of its own (`forkEvery = 1`).
 */
class NoJavaScriptTest {
  private lateinit var host: RexcHost

  @BeforeTest
  fun start() {
    host = RexcHost.start(RexcTestApp.modules)
  }

  @AfterTest
  fun stop() {
    host.close()
    assertNoJavaScript()
  }

  private fun assertNoJavaScript() {
    for (library in listOf("expo-modules-v2", "hermes", "jsi", "reactnative", "expo-test-support")) {
      assertFalse(RexcHost.isLibraryLoaded(library), "$library must not be loaded")
    }
    assertTrue(RexcHost.isLibraryLoaded("rexc-core"))
  }

  private fun module() = host.instance("RexcTest") as RexcTestModule

  @Test
  fun `Rust makes synchronous calls of every transport`() {
    val report = RustKit.sync(host).lines().filter { it.isNotEmpty() }.associate { it.substringBefore('=') to it.substringAfter('=') }
    println(report)
    assertEquals("5", report["add"])
    assertEquals("6.0", report["scale"])
    assertEquals("true", report["isEven"])
    assertEquals("\"Hello, Rexc\"", report["greet"])
    assertEquals("\"Hello, Zażółć\"", report["greetUnicode"])
    assertEquals("Some(\"Hi, Rust\")", report["maybeGreet"])
    assertEquals("None", report["maybeGreetNone"])
    assertEquals("Point { x: 1.0, y: 2.0 }", report["centroid"])
    assertEquals("\"fast:#7\"", report["describeIndex"])
    assertEquals("\"slow:(1.0,2.0)\"", report["describeAt"])
    assertEquals("\"fast:none\"", report["describeNone"])
    assertEquals("Index(4) At { x: 3.0, y: -3.0 } None", report["pick"])
    assertEquals("0", report["counterBefore"])
    assertEquals("41", report["counterAfter"])
    assertEquals("\"Rexc\"", report["title"])
    // The instance Rust changed is the one Rexc owns.
    assertEquals(41, module().counter)
    assertNoJavaScript()
  }

  @Test
  fun `Rust awaits suspend functions and gets error codes and cancels by dropping the future`() {
    val report = RustKit.asyncCalls(host)
    println(report)
    assertTrue("doubleLater=42" in report, report)
    assertTrue("doubleLaterNow=10" in report, report)
    assertTrue("fail=E_TEST|failed with E_TEST" in report, report)
    assertTrue("hangPending=true" in report, report)
    assertTrue("inFlight=[0, 2, 4, 6, 8, 10, 12, 14]" in report, report)
    // Dropping the Rust future cancelled the Kotlin coroutine.
    assertTrue(module().hangCancelled.await(5, TimeUnit.SECONDS), "hang() was not cancelled")
  }

  @Test
  fun `Rust calls from many threads at once`() {
    val report = RustKit.threads(host, threads = 8, iterations = 2_000)
    println(report)
    assertTrue("failures=0" in report, report)
    // Kotlin ran on each calling Rust thread: nothing hopped to a JavaScript thread.
    val names = report.substringAfter("kotlinThreads=[").substringBefore("]").split(", ")
    assertEquals(8, names.toSet().size, report)
    assertFalse(names.any { "Test worker" in it }, report)
  }

  @Test
  fun `Rust subscribes to an event and the hooks follow its subscription`() {
    val module = module()
    assertFalse(module.onTick.isObserved)
    val sink = RustKit.subscribe(host)
    assertEquals(1, module.starts.get())
    assertTrue(module.onTick.isObserved)

    module.emitTick(1) // from Kotlin, on this thread
    assertEquals("(),()", RustKit.emit(host, 2)) // from Rust, which emits tick 1 then 2
    val worker = Thread { module.emitTick(3) }.apply { start() } // from another Kotlin thread
    worker.join()
    assertEquals("1:tick 1:None,1:tick 1:None,2:tick 2:Some((2.0, 0.0)),3:tick 3:None", RustKit.received(sink))

    RustKit.unsubscribe(sink)
    assertEquals(1, module.stops.get())
    assertFalse(module.onTick.isObserved)
  }

  @Test
  fun `a Rust call made inside an emit inside a buffered Rust call keeps both buffers intact`() {
    val report = RustKit.reentrant(host)
    println(report)
    assertEquals(
      "outer=Ok(Tick { count: 9, label: \"outer echoed\", at: Some(Point { x: 5.0, y: 6.0 }) }) " +
        "nested=[\"outer|Ok((9.0, 2.0))|Ok(\\\"Hello, outer\\\")\"] stale=Err(\"ERR_REXC_STALE_RESULT\")",
      report,
    )
  }

  @Test
  fun `a module in another Gradle project is found with no list edited`() {
    assertTrue(host.instance("Clipboard") is ClipboardModule)
    assertEquals("()|\"copied from Rust\"|Some(\"copied from Rust\")|true|true", RustKit.clipboard(host))
    // Every module got the Rexc-owned context at creation, before any JavaScript runtime existed.
    assertTrue(host.moduleNames.all { host.instance(it)!!.context === host.context })
    assertEquals("copied from Rust", (host.instance("Clipboard") as ClipboardModule).read())
  }

  @Test
  fun `the compiler stamps only Rexc members into the table the runtime reads`() {
    val members = host.bind("RexcTest")!!.rexcMembers
    assertTrue("function:add" in members)
    assertFalse(members.any { it.endsWith(":kindOf") })
    assertFalse(members.any { it.endsWith(":bump") })
    // The table is a compile-time constant: the runtime reads no annotation to build it.
    assertTrue(host.instance("RexcTest")!!.`rexc$ExpoModulesV2`()!!.isNotEmpty())
  }
}
