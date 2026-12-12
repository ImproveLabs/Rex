package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.Record
import dev.improve.rex.Rex
import dev.improve.rex.RexModule
import dev.improve.rex.RexPin
import dev.improve.rex.RexSpec
import dev.improve.rex.RustOnly

@Record
data class Tick(val count: Int)

/**
 * What only Rust calls or hears has no TypeScript: the report, and so the generated declarations, keep `add`,
 * `counter` and `onTick`, and leave out every `@RustOnly` function, property and event.
 */
@RexSpec(name = "Split")
abstract class SplitSpec : Module() {
    @Event @RexPin(fingerprint = "0000000000000001")
    val onTick = event<Tick>()

    @Event @RustOnly @RexPin(fingerprint = "0000000000000002")
    val onFrame = event<Tick>()

    @Rex @RexPin(fingerprint = "0000000000000003", shape = "(II)I")
    abstract fun add(a: Int, b: Int): Int

    @Rex @RustOnly @RexPin(fingerprint = "0000000000000004", shape = "(I)b")
    abstract fun sample(index: Int): Tick

    @Rex @get:RexPin(fingerprint = "0000000000000005", shape = "()I") @set:RexPin(fingerprint = "0000000000000006", shape = "(I)V")
    abstract var counter: Int

    @Rex @RustOnly @get:RexPin(fingerprint = "0000000000000007", shape = "()I") @set:RexPin(fingerprint = "0000000000000008", shape = "(I)V")
    abstract var rustCounter: Int
}

@RexModule
class SplitModule : SplitSpec() {
    override fun add(a: Int, b: Int): Int = a + b

    override fun sample(index: Int): Tick = Tick(index)

    override var counter: Int = 0

    override var rustCounter: Int = 0
}

fun box(): String = "OK"
