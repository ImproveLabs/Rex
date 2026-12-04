package io.github.expo.modules.v2.react.views

import android.view.View
import com.facebook.react.bridge.ReadableArray
import com.facebook.react.uimanager.ReactStylesDiffMap
import com.facebook.react.uimanager.SimpleViewManager
import com.facebook.react.uimanager.ThemedReactContext
import com.facebook.react.uimanager.ViewManagerDelegate

class ExpoViewManager<V : ExpoNativeView<P>, P : Any>(
  private val definition: ExpoViewDefinition<V, P>,
) : SimpleViewManager<V>() {
  override fun getName(): String {
    return definition.name
  }

  override fun createViewInstance(reactContext: ThemedReactContext): V {
    return definition.createView(reactContext)
  }

  override fun updateProperties(viewToUpdate: V, props: ReactStylesDiffMap) {
    handle = 0L

    super.updateProperties(viewToUpdate, props)

    viewToUpdate.apply {
      mount(handle, decoder)
      mountInitialIfNeeded(decoder)
    }
  }

  override fun getDelegate(): ViewManagerDelegate<V> {
    @Suppress("UNCHECKED_CAST")
    return ExpoPropsDelegate(super.getDelegate() as ViewManagerDelegate<View>) as ViewManagerDelegate<V>
  }

  private val decoder = definition.decoder

  // Scratch for one update, on the UI thread only.
  private var handle = 0L

  /** Keeps the handle of the view's props; passes the base view props on to [base]. */
  private inner class ExpoPropsDelegate(private val base: ViewManagerDelegate<View>) : ViewManagerDelegate<View> {
    @Suppress("INAPPLICABLE_JVM_NAME")
    @JvmName("kotlinCompat\$setProperty")
    override fun setProperty(view: View, propName: String, value: Any?) {
      if (propName == PROPS_HANDLE_KEY) {
        // A double, as every number a `ReadableNativeMap` holds. Handles stay below 2^53.
        handle = (value as? Double)?.toLong() ?: 0L
      } else {
        base.setProperty(view, propName, value)
      }
    }

    @Suppress("INAPPLICABLE_JVM_NAME")
    @JvmName("kotlinCompat\$receiveCommand")
    override fun receiveCommand(view: View, commandName: String, args: ReadableArray) =
      base.receiveCommand(view, commandName, args)
  }

  companion object {
    /** Must stay in sync with `kPropsHandleKey` in `ExpoViewComponentDescriptor.h`. */
    const val PROPS_HANDLE_KEY = "__expoViewProps"
  }
}
