package io.github.expo.modules.v2.testapp.loadprobe

import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.ExpoSharedObject
import io.github.expo.modules.v2.ExpoView
import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.Record
import io.github.expo.modules.v2.SharedObject
import io.github.expo.modules.v2.ViewProps
import io.github.expo.modules.v2.discoveredExpoTypes
import io.github.expo.modules.v2.moduleDefinitionOf
import io.github.expo.modules.v2.modules.ModuleDefinition
import io.github.expo.modules.v2.ExpoTypeIndex
import io.github.expo.modules.v2.views.NativeView

/*
 * The fixture ClassLoadingTest loads through its own class loader, to see which of these classes each
 * step of an app's startup loads. Keep it in its own package: the test's loader defines exactly the
 * classes of this package itself.
 */

@ViewProps
class ProbeProps {
  val label: String = ""
}

@ExpoView
class ProbeView(val context: Any) : NativeView<ProbeProps>

@ViewProps
class UnusedProps {
  val count: Int = 0
}

@ExpoView
class UnusedView(val context: Any) : NativeView<UnusedProps>

/** Returned by a function: JavaScript only meets it when it calls `item()`. */
@ExpoSharedObject
class ProbeItem : SharedObject() {
  @JS
  fun value(): Int = 1
}

/** Listed in `classes`, so the module object exposes its class; never constructed here. */
@ExpoSharedObject
class ListedItem @JS constructor() : SharedObject() {
  @JS
  fun value(): Int = 2
}

/** A function argument nobody calls with. */
@Record
data class ProbePoint(val x: Int = 0, val y: Int = 0) : io.github.expo.modules.v2.records.Record

@ExpoModule(name = "Probe", classes = [ListedItem::class], views = [ProbeView::class, UnusedView::class])
class ProbeModule : Module() {
  @JS
  fun answer(): Int = 42

  @JS
  fun item(): ProbeItem = ProbeItem()

  @JS
  fun move(point: ProbePoint): Int = point.x
}

/** A module the app ships but JavaScript never reads. */
@ExpoModule(name = "UnusedProbe")
class UnusedProbeModule : Module() {
  @JS
  fun answer(): Int = 0
}

/** The entry point the test calls through its loader. */
object ProbeEntry {
  fun definitions(): List<ModuleDefinition<*>> =
    listOf(moduleDefinitionOf<ProbeModule>(), moduleDefinitionOf<UnusedProbeModule>())

  /** This compilation's shared object, record and union classes, as a host registers them. */
  fun types(): ExpoTypeIndex = discoveredExpoTypes()
}
