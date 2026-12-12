package rex.extra

import io.github.expo.modules.v2.Module
import dev.improve.rex.Rex
import dev.improve.rex.RexModule

/** Added in a new file of a new Gradle project; no list names it. */
@RexModule
class ClipboardModule : ClipboardSpec() {
  @Volatile
  private var text: String = ""

  override fun write(value: String) {
    text = value
  }

  override fun read(): String = text
}
