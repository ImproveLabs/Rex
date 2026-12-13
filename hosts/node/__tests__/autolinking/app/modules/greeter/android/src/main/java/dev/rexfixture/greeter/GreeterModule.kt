package dev.rexfixture.greeter

import dev.improve.rex.RexModule

@RexModule
class GreeterModule : GreeterSpec() {
  override fun greet(name: String): String = "Hello, $name, from Kotlin"
}
