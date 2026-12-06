package io.github.expo.modules.v2.benchmark.jmh

import io.github.expo.modules.v2.ViewProps
import io.github.expo.modules.v2.views.PropsDiff
import io.github.expo.modules.v2.views.ViewPropsStage
import io.github.expo.modules.v2.views.viewPropsDecoderFor
import kotlinx.benchmark.Benchmark
import kotlinx.benchmark.Scope
import kotlinx.benchmark.Setup
import kotlinx.benchmark.State
import kotlin.reflect.KProperty1

/** A view's props, compiled by the plugin like an app's. */
@ViewProps
class BenchDiffProps(val title: String = "Untitled") {
  val subtitle: String = ""
  val color: Int = 0
  val radius: Double = 4.0
  val visible: Boolean = true
  val opacity: Float = 1f
  val fontSize: Double = 14.0
  val accent: Int = 0
}

/**
 * What a view's `didUpdateProps` pays to ask whether a prop changed, by each way it can name one:
 *
 * - [byIndex]: `diff.changed(7)`, the bit test the others come down to.
 * - [byProperty]: `diff.changed(BenchDiffProps::accent)`, which the compiler plugin turns into [byIndex].
 * - [byHeldProperty]: the same reference read from a field, which the plugin can't resolve, so the
 *   call finds the prop by name.
 * - [byName]: `diff.changed("accent")`.
 * - [byLambda]: `diff.changed { accent }`, which the compiler plugin also turns into [byIndex].
 * - [byDerivedLambda]: `diff.changed { title.length }`, which the plugin leaves as it is, so the call
 *   runs the lambda on the old and the new props and compares the results.
 *
 * The `each` variants ask about all 8 props, as a view that checks each of its props on every update.
 */
@State(Scope.Benchmark)
class PropsDiffBenchmark {
  private lateinit var diff: PropsDiff<BenchDiffProps>
  private var heldProperty: KProperty1<BenchDiffProps, *> = BenchDiffProps::accent

  @Setup
  fun setUp() {
    val decoder = viewPropsDecoderFor<BenchDiffProps>()
    val mounted = checkNotNull(decoder.mount(ViewPropsStage.put(BenchDiffProps()), null)).new
    diff = checkNotNull(decoder.mount(ViewPropsStage.put(BenchDiffProps(title = "Other")), mounted))
  }

  @Benchmark
  fun byIndex(): Boolean = diff.changed(7)

  @Benchmark
  fun byProperty(): Boolean = diff.changed(BenchDiffProps::accent)

  @Benchmark
  fun byHeldProperty(): Boolean = diff.changed(heldProperty)

  @Benchmark
  fun byName(): Boolean = diff.changed("accent")

  @Benchmark
  fun byLambda(): Boolean = diff.changed { accent }

  @Benchmark
  fun byDerivedLambda(): Boolean = diff.changed { title.length }

  @Benchmark
  fun eachByLambda(): Int {
    var count = 0
    if (diff.changed { title }) count++
    if (diff.changed { subtitle }) count++
    if (diff.changed { color }) count++
    if (diff.changed { radius }) count++
    if (diff.changed { visible }) count++
    if (diff.changed { opacity }) count++
    if (diff.changed { fontSize }) count++
    if (diff.changed { accent }) count++
    return count
  }

  @Benchmark
  fun eachByProperty(): Int {
    var count = 0
    if (diff.changed(BenchDiffProps::title)) count++
    if (diff.changed(BenchDiffProps::subtitle)) count++
    if (diff.changed(BenchDiffProps::color)) count++
    if (diff.changed(BenchDiffProps::radius)) count++
    if (diff.changed(BenchDiffProps::visible)) count++
    if (diff.changed(BenchDiffProps::opacity)) count++
    if (diff.changed(BenchDiffProps::fontSize)) count++
    if (diff.changed(BenchDiffProps::accent)) count++
    return count
  }

  @Benchmark
  fun eachByName(): Int {
    var count = 0
    if (diff.changed("title")) count++
    if (diff.changed("subtitle")) count++
    if (diff.changed("color")) count++
    if (diff.changed("radius")) count++
    if (diff.changed("visible")) count++
    if (diff.changed("opacity")) count++
    if (diff.changed("fontSize")) count++
    if (diff.changed("accent")) count++
    return count
  }
}
