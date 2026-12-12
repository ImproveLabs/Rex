package rex.test

import kotlin.test.Test
import kotlin.test.assertEquals

class RegistrationTest {
  @Test
  fun `the generated lists name every module discovery finds`() {
    assertEquals(RexTestApp.discovered.map { it.name }.sorted(), RexTestApp.modules.map { it.name }.sorted())
  }
}
