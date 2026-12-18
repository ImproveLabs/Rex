package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.Record
import dev.improve.rexc.Rexc
import dev.improve.rexc.RexcModule
import dev.improve.rexc.RexcPin
import dev.improve.rexc.RexcSpec
import dev.improve.rexc.RS

@Record
data class Tick(val count: Int)

/**
 * What only Rust calls or hears has no TypeScript: the report, and so the generated declarations, keep `add`,
 * `counter` and `onTick`, and leave out every `@RS` function, property and event.
 */
@RexcSpec(name = "Split")
abstract class SplitSpec : Module() {
    @Event @RexcPin(fingerprint = "0000000000000001")
    val onTick = event<Tick>()

    @Event @RS @RexcPin(fingerprint = "0000000000000002")
    val onFrame = event<Tick>()

    @Rexc @RexcPin(fingerprint = "0000000000000003", shape = "(II)I")
    abstract fun add(a: Int, b: Int): Int

    @RS @RexcPin(fingerprint = "0000000000000004", shape = "(I)b")
    abstract fun sample(index: Int): Tick

    @Rexc @get:RexcPin(fingerprint = "0000000000000005", shape = "()I") @set:RexcPin(fingerprint = "0000000000000006", shape = "(I)V")
    abstract var counter: Int

    @RS @get:RexcPin(fingerprint = "0000000000000007", shape = "()I") @set:RexcPin(fingerprint = "0000000000000008", shape = "(I)V")
    abstract var rustCounter: Int
}

@RexcModule
class SplitModule : SplitSpec() {
    override fun add(a: Int, b: Int): Int = a + b

    override fun sample(index: Int): Tick = Tick(index)

    override var counter: Int = 0

    override var rustCounter: Int = 0
}

fun box(): String = "OK"
