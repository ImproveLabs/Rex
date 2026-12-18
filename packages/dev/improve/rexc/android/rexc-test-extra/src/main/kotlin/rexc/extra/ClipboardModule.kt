package rexc.extra

import io.github.expo.modules.v2.Module
import dev.improve.rexc.Rexc
import dev.improve.rexc.RexcModule

/** Added in a new file of a new Gradle project; no list names it. */
@RexcModule
class ClipboardModule : ClipboardSpec() {
  @Volatile
  private var text: String = ""

  override fun write(value: String) {
    text = value
  }

  override fun read(): String = text

  override fun entry(name: String): String = throw ClipboardMissingException(name, 120)

  override suspend fun entryLater(): String = throw ClipboardBusyException("Try again", listOf("a", "b"))
}
