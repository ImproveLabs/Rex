package dev.rexcfixture.app

import android.app.Activity
import android.os.Bundle
import dev.improve.rexc.RexcAndroidContext
import dev.rexcfixture.greeter.GreeterModule

class MainActivity : Activity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    val greeter = RexcAndroidContext.current?.instance(GreeterModule::class.java) as GreeterModule
    title = greeter.greet("Rexc")
  }
}
