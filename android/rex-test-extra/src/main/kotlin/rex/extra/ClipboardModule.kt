package rex.extra

import io.github.expo.modules.v2.Module
import dev.improve.rex.Rex
import dev.improve.rex.RexModule

/** Added in a new file of a new Gradle project; no list names it. */
@RexModule(name = "Clipboard")
class ClipboardModule : Module() {
  @Volatile
  private var text: String = ""

  @Rex
  fun write(value: String) {
    text = value
  }

  @Rex
  fun read(): String = text
}
