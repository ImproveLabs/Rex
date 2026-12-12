package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.Record
import dev.improve.rex.Rex
import dev.improve.rex.RexModule
import dev.improve.rex.RustOnly

@Record
data class Tick(val count: Int)

/**
 * What only Rust calls or hears has no TypeScript: the report, and so the generated declarations, keep `add`,
 * `counter` and `onTick`, and leave out every `@RustOnly` function, property and event.
 */
@RexModule(name = "Split")
class SplitModule : Module() {
    @Event
    val onTick = event<Tick>()

    @Event
    @RustOnly
    val onFrame = event<Tick>()

    @Rex
    fun add(a: Int, b: Int): Int = a + b

    @Rex
    @RustOnly
    fun sample(index: Int): Tick = Tick(index)

    @Rex
    var counter: Int = 0

    @Rex
    @RustOnly
    var rustCounter: Int = 0
}

fun box(): String = "OK"
