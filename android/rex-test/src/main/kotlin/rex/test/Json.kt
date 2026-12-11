package rex.test

/** Minimal JSON for the Rex manifests: the merged manifest's reader and writer (build tooling, not runtime). */
object Json {
  fun write(value: Any?): String = StringBuilder().also { write(it, value, 0) }.toString()

  private fun write(out: StringBuilder, value: Any?, indent: Int) {
    when (value) {
      null -> out.append("null")
      is String -> string(out, value)
      is Number, is Boolean -> out.append(value)
      is Map<*, *> -> {
        if (value.isEmpty()) {
          out.append("{}")
          return
        }
        out.append("{\n")
        value.entries.forEachIndexed { index, (key, item) ->
          out.append("  ".repeat(indent + 1))
          string(out, key.toString())
          out.append(": ")
          write(out, item, indent + 1)
          out.append(if (index < value.size - 1) ",\n" else "\n")
        }
        out.append("  ".repeat(indent)).append('}')
      }
      is List<*> -> {
        if (value.isEmpty()) {
          out.append("[]")
          return
        }
        out.append("[\n")
        value.forEachIndexed { index, item ->
          out.append("  ".repeat(indent + 1))
          write(out, item, indent + 1)
          out.append(if (index < value.size - 1) ",\n" else "\n")
        }
        out.append("  ".repeat(indent)).append(']')
      }
      else -> string(out, value.toString())
    }
  }

  private fun string(out: StringBuilder, value: String) {
    out.append('"')
    for (char in value) {
      when (char) {
        '"' -> out.append("\\\"")
        '\\' -> out.append("\\\\")
        '\n' -> out.append("\\n")
        else -> if (char < ' ') out.append("\\u%04x".format(char.code)) else out.append(char)
      }
    }
    out.append('"')
  }

  /** Parses what [write] writes (and ordinary JSON): maps keep their key order. */
  fun parse(text: String): Any? = Parser(text).run { value().also { skip(); check(position == text.length) { "trailing data at $position" } } }

  private class Parser(private val text: String) {
    var position = 0

    fun skip() {
      while (position < text.length && text[position].isWhitespace()) position++
    }

    fun value(): Any? {
      skip()
      return when (val c = text[position]) {
        '{' -> {
          position++
          val map = LinkedHashMap<String, Any?>()
          skip()
          if (text[position] == '}') { position++; return map }
          while (true) {
            skip()
            val key = string()
            skip(); expect(':')
            map[key] = value()
            skip()
            if (text[position++] == '}') return map
          }
          @Suppress("UNREACHABLE_CODE") map
        }
        '[' -> {
          position++
          val list = ArrayList<Any?>()
          skip()
          if (text[position] == ']') { position++; return list }
          while (true) {
            list += value()
            skip()
            if (text[position++] == ']') return list
          }
          @Suppress("UNREACHABLE_CODE") list
        }
        '"' -> string()
        't' -> { position += 4; true }
        'f' -> { position += 5; false }
        'n' -> { position += 4; null }
        else -> {
          val start = position
          while (position < text.length && (text[position].isDigit() || text[position] in "-+.eE")) position++
          val number = text.substring(start, position)
          check(number.isNotEmpty()) { "unexpected '$c' at $start" }
          number.toLongOrNull() ?: number.toDouble()
        }
      }
    }

    private fun expect(char: Char) {
      check(text[position] == char) { "expected '$char' at $position" }
      position++
    }

    private fun string(): String {
      expect('"')
      val out = StringBuilder()
      while (true) {
        when (val c = text[position++]) {
          '"' -> return out.toString()
          '\\' -> when (val escaped = text[position++]) {
            'n' -> out.append('\n')
            't' -> out.append('\t')
            'u' -> { out.append(text.substring(position, position + 4).toInt(16).toChar()); position += 4 }
            else -> out.append(escaped)
          }
          else -> out.append(c)
        }
      }
    }
  }
}
