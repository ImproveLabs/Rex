package rexc.test

import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import dev.improve.rexc.RexcHost

/**
 * Platform objects (`SharedRef<T>`) in both directions, through members, closures, a property and an event (the Rust
 * side is rust/rexc-android-testkit/src/shared_refs.rs; DESIGN.md, "Platform objects"). Runs on the desktop JVM and
 * on ART.
 */
class SharedRefTest {
  private lateinit var host: RexcHost

  @BeforeTest
  fun start() {
    host = RexcHost.start(RexcTestApp.modules)
  }

  @AfterTest
  fun stop() {
    RustKit.dropToken()
    host.close()
  }

  private fun module() = host.instance("RexcTest") as RexcTestModule

  private fun report(): Map<String, String> {
    val report = RustKit.sharedRefs(RexcHost.apiPointer, host.nativePointer)
    println(report)
    return report.lines().filter { ": " in it }.associate { it.substringBefore(": ") to it.substringAfter(": ") }
  }

  @Test
  fun rustHoldsAndUsesKotlinObjectsAndHandsItsOwnBack() {
    val lines = report()
    // Kotlin -> Rust: a member's result, used through JNI on a thread the VM never saw, then passed back.
    assertEquals("Token(a) name=a", lines["member"])
    assertEquals("none=true some=Token(b) name_of_none=none", lines["nullable"])
    // A suspend member's result: Kotlin lends the handle until Rust has decoded it, then Rust holds its own.
    assertEquals("Token(f)", lines["async_result"])
    // A closure's argument is lent for the call; the reference Rust took of its own outlives it.
    assertEquals("Token(c) kept=Token(c)", lines["closure_arg"])
    assertEquals("Token(e)", lines["event"])
    assertEquals("Token(a) cleared=true", lines["property"])
    // Rust -> Kotlin: an object Rust made, as a closure's result and a member's argument, and the same object back.
    assertEquals("String:from rust | null", lines["closure_result"])
    assertEquals("String:from rust", lines["rust_object_arg"])
    assertEquals("same=true", lines["held"])
    assertEquals("true", lines["held_none"])
    // The wrong class for SharedRef<Token>: refused by Kotlin with a code Rust can match.
    assertEquals("java.lang.IllegalArgumentException|Thrown", lines["wrong_class"])
  }

  @Test
  fun aReferenceRustHoldsKeepsTheObjectAliveUntilRustDropsIt() {
    assertEquals("Token(kept)", RustKit.keepToken(RexcHost.apiPointer, host.nativePointer, "kept"))
    val token = checkNotNull(module().lastToken)
    repeat(5) { collect() }
    assertNotNull(token.get(), "collected while Rust held it")

    assertEquals(true, RustKit.dropToken())
    val deadline = System.nanoTime() + 10_000_000_000
    while (token.get() != null && System.nanoTime() < deadline) collect()
    assertNull(token.get(), "still reachable after Rust dropped its reference: a leaked global reference")
  }

  private fun collect() {
    System.gc()
    System.runFinalization()
    Thread.sleep(20)
  }
}
