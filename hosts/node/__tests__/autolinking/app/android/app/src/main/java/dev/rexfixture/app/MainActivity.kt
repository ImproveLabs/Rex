package dev.rexfixture.app

import android.app.Activity
import android.os.Bundle
import dev.improve.rex.RexAndroidContext
import dev.rexfixture.greeter.GreeterModule

class MainActivity : Activity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    val greeter = RexAndroidContext.current?.instance(GreeterModule::class.java) as GreeterModule
    title = greeter.greet("Rex")
  }
}
