package rexc.test

import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import dev.improve.rexc.RexcHost

/**
 * Rexc beside other JNI users, and capabilities a consumer relies on that had no test of their own (the Rust side is
 * rust/rexc-android-testkit/src/coexistence.rs). Runs on the desktop JVM and on ART.
 */
class CoexistenceTest {
  private lateinit var host: RexcHost

  @BeforeTest
  fun start() {
    host = RexcHost.start(RexcTestApp.modules)
  }

  @AfterTest
  fun stop() {
    host.close()
  }

  private fun report(): Map<String, String> {
    val report = RustKit.coexistence(RexcHost.apiPointer, host.nativePointer)
    println(report)
    return report.lines().filter { ": " in it }.associate { it.substringBefore(": ") to it.substringAfter(": ") }
  }

  @Test
  fun rexcCallsFromRustKeepWorkingOnThreadsOtherLibrariesAttachAndDetach() {
    val lines = report()
    // 200 rounds of attach, call, detach, call: every call answered, and Rexc re-attached after the detach.
    assertEquals("wrong=0 detached_after_call=0", lines["jna_cycle"])
    assertEquals("\"Hello, attached elsewhere\"", lines["attached_elsewhere"])
    assertEquals("attached_before=false add=5", lines["foreign_thread"])
  }

  @Test
  fun closuresTakeAndReturnUnionsAndByteArraysAndNestTwoLevels() {
    val lines = report()
    assertEquals("Index(42)", lines["union_closure"])
    assertEquals("[250, 3, 2, 1]", lines["bytes_closure"])
    assertEquals("5", lines["reentrant_two_levels"])
  }

  @Test
  fun aStoredClosureReEntersItselfThroughARexcMember() {
    // Kotlin -> handler(3) -> Rust -> pressKey(2) -> Kotlin -> handler(2) -> ... -> handler(0): one closure, four
    // frames deep, each with its own record argument on the thread's shared buffer.
    assertEquals("installed=true pressed=true seen=3:key 3>2:key 2>1:key 1>0:key 0", report()["reentrant_same_closure"])
  }

  @Test
  fun kotlinExceptionsReachRustWithStableCodes() {
    val lines = report()
    // A JavaScriptThrowable's code, a plain exception's class name, and a Rust closure's own code through Kotlin.
    assertEquals("ERR_TEST_CODED|Thrown|failed now with ERR_TEST_CODED", lines["coded_error"])
    assertEquals("java.lang.IllegalStateException|Thrown|no code here", lines["plain_error"])
    assertEquals("ERR_FROM_RUST|Thrown|refused 7", lines["closure_error"])
  }

  @Test
  fun twoBlockingCallsOnOneInstanceRunAtOnce() {
    assertEquals("peaks=[\"2\", \"2\"] overlapped=true", report()["two_blocking"])
  }

  @Test
  fun oneRustCallSiteCallsKotlinsAdder() {
    assertEquals("3", RustKit.counterSum(RexcHost.apiPointer, host.nativePointer))
  }

  @Test
  fun rustFindsTheHostItselfWithNoPointersHandedOver() {
    // Only the table pointer goes in, to compare with the one Rust finds in the loaded librexc-core.
    assertEquals("3 same_table=true", RustKit.counterSumUnaided(RexcHost.apiPointer))
  }

  @Test
  fun aClosedHostIsNotUsedAndTheNextHostIs() {
    host.close()
    val closed = RustKit.counterSumUnaided(RexcHost.apiPointer)
    host = RexcHost.start(RexcTestApp.modules)
    assertTrue(closed.startsWith("Err(ERR_REXC_NO_HOST"), closed)
    // The module Rust bound to the closed host is bound again to this one.
    assertEquals("3 same_table=true", RustKit.counterSumUnaided(RexcHost.apiPointer))
  }
}
