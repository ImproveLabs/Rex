package rexc.test

import dev.improve.rexc.RexcHost
import dev.improve.rexc.RexcNotInstalledException
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import kotlin.test.assertTrue

/**
 * Installed closures (`#[rexc(installed)]`): the Spec owns the property, `...OrNull` returns null before Rust installs,
 * reading the property before install throws `ERR_REXC_NOT_INSTALLED` naming module and member, and Rust installs
 * (and reinstalls) with one call that detaches on success. Runs on the desktop JVM and on ART.
 */
class InstalledClosureTest {
  private lateinit var host: RexcHost

  @BeforeTest
  fun start() {
    host = RexcHost.start(RexcTestApp.modules)
  }

  @AfterTest
  fun stop() {
    host.close()
  }

  @Test
  fun `installed closures throw before install and work after install and reinstall`() {
    val module = host.instance("RexcTest") as RexcTestModule

    // Direct Kotlin check before Rust installs anything.
    assertNull(module.profilesOrNull)
    assertNull(module.installedIntOrNull)
    val missingProfiles = assertFailsWith<RexcNotInstalledException> { module.profiles }
    assertEquals("ERR_REXC_NOT_INSTALLED", missingProfiles.code)
    assertTrue("RexcTest" in missingProfiles.message.orEmpty(), missingProfiles.message)
    assertTrue("profiles" in missingProfiles.message.orEmpty(), missingProfiles.message)
    val missingInt = assertFailsWith<RexcNotInstalledException> { module.installedInt }
    assertEquals("ERR_REXC_NOT_INSTALLED", missingInt.code)
    assertTrue("RexcTest" in missingInt.message.orEmpty(), missingInt.message)
    assertTrue("installedInt" in missingInt.message.orEmpty(), missingInt.message)

    // Full Rust-driven lifecycle: before install, install (no detach), call, reinstall.
    val report = RustKit.installed(host)
    println(report)
    val lines = report.lines()
    fun line(prefix: String) = lines.single { it.startsWith(prefix) }.removePrefix(prefix).trim()

    assertEquals("false", line("before hasProfiles:"))
    assertEquals("false", line("before hasInstalledInt:"))
    assertTrue("ERR_REXC_NOT_INSTALLED" in line("before createProfile:"), report)
    assertTrue("RexcTest" in line("before createProfile:") && "profiles" in line("before createProfile:"), report)
    assertTrue("ERR_REXC_NOT_INSTALLED" in line("before callInstalledInt:"), report)
    assertTrue("RexcTest" in line("before callInstalledInt:") && "installedInt" in line("before callInstalledInt:"), report)

    assertEquals("()", line("installProfiles:"))
    assertEquals("true", line("after hasProfiles:"))
    assertEquals("true", line("createProfile(4):"))
    assertEquals("false", line("createProfile(3):"))
    assertEquals("()", line("releaseProfile(7):"))
    assertEquals("7", line("released:"))

    assertEquals("()", line("reinstallProfiles:"))
    assertEquals("false", line("after reinstall createProfile(4):"))
    assertEquals("true", line("after reinstall createProfile(3):"))
    assertEquals("()", line("after reinstall releaseProfile(2):"))
    assertEquals("27", line("releasedAfter:"))

    assertEquals("()", line("installInstalledInt:"))
    assertEquals("true", line("after hasInstalledInt:"))
    assertEquals("20", line("callInstalledInt(10):"))
    assertEquals("()", line("reinstallInstalledInt:"))
    assertEquals("110", line("after reinstall callInstalledInt(10):"))

    // Direct Kotlin check after install.
    assertEquals(115, module.installedInt(15))
    assertEquals(115, module.installedIntOrNull?.invoke(15))
    assertTrue(module.profiles.create(KeyEvent(5, "odd")))

    // The replaced first closure is no longer referenced by the Spec and gets collected.
    val deadline = System.nanoTime() + 10_000_000_000
    while (!RustKit.installedReplacedDropped() && System.nanoTime() < deadline) {
      System.gc()
      System.runFinalization()
      Thread.sleep(20)
    }
    assertTrue(RustKit.installedReplacedDropped(), "replaced installed closure was not collected after reinstall")
  }
}
