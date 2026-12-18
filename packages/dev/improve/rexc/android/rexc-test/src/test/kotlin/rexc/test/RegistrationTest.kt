package rexc.test

import kotlin.test.Test
import kotlin.test.assertEquals

class RegistrationTest {
  @Test
  fun `the generated lists name every module discovery finds`() {
    assertEquals(RexcTestApp.discovered.map { it.name }.sorted(), RexcTestApp.modules.map { it.name }.sorted())
  }
}
