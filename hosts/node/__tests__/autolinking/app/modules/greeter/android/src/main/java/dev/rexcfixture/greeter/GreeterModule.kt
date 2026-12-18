package dev.rexcfixture.greeter

import dev.improve.rexc.RexcModule

@RexcModule
class GreeterModule : GreeterSpec() {
  override fun greet(name: String): String = "Hello, $name, from Kotlin"
}
