package io.github.expo.modules.v2.async

import io.github.expo.kolibri.CalledFromNative
import io.github.expo.modules.v2.args.Bridge
import io.github.expo.modules.v2.args.Trampoline
import io.github.expo.modules.v2.core.ExpoModulesV2
import io.github.expo.modules.v2.errors.ThrowableHelper
import io.github.expo.modules.v2.types.TypeDescriptor
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineName
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.plus

@CalledFromNative(by = "expo-modules-v2/jni/JAsyncContext.h")
// Rex: open, so a host with no JavaScript runtime (Rust) can receive settles and event deliveries.
open class AsyncContext(val scheduler: JSScheduler = DefaultJSScheduler()) {
  val dispatcher: JSDispatcher = JSDispatcher(scheduler)

  val scope: CoroutineScope =
    CoroutineScope(SupervisorJob() + dispatcher + CoroutineName("expo-modules-v2"))

  internal val exportScope: CoroutineScope = scope + Dispatchers.Unconfined

  /** The native `JavaScriptRuntime`, or 0 once it is gone. Only read on the JS thread. */
  @Volatile
  internal var runtimePointer: Long = 0
    private set

  internal fun attach(pointer: Long) {
    runtimePointer = pointer
  }

  fun createPromise(id: Long): PromiseHandle = PromiseHandle(id, this)

  /**
   * The handles for the [count] promises from [firstId] on, in id order. Native code takes one per
   * async call, so a call into Kotlin makes many handles instead of one.
   */
  @CalledFromNative(by = "expo-modules-v2/jni/JAsyncContext.h")
  fun createPromises(firstId: Long, count: Int): Array<PromiseHandle> =
    Array(count) { PromiseHandle(firstId + it, this) }

  @CalledFromNative(by = "expo-modules-v2/jni/JAsyncContext.h")
  fun invalidate() {
    runtimePointer = 0
    val listeners = synchronized(closeListeners) {
      isClosed = true
      closeListeners
        .toList()
        .also { closeListeners.clear() }
    }
    scope.cancel(CancellationException("The JavaScript runtime was closed"))
    scheduler.close()
    listeners.forEach { it.onRuntimeClosed() }
  }

  private val closeListeners = LinkedHashSet<RuntimeCloseListener>()
  private var isClosed = false

  internal fun addCloseListener(listener: RuntimeCloseListener): Boolean =
    synchronized(closeListeners) {
      if (isClosed) {
        false
      } else {
        closeListeners.add(listener)
        true
      }
    }

  internal fun removeCloseListener(listener: RuntimeCloseListener) {
    synchronized(closeListeners) { closeListeners.remove(listener) }
  }

  /**
   * The settle that belongs to the host function still on the stack, if it has one already.
   *
   * A single slot is enough: one window is one trampoline call is one promise, and a promise
   * settles once. A nested window saves the enclosing one's and puts it back when it closes.
   */
  private var inlineSettle: Runnable? = null

  /**
   * The thread currently running a `suspend` trampoline, or null when none is.
   *
   * A body that never suspends settles on this thread while the trampoline is still on the stack.
   */
  @Volatile
  private var inlineThread: Thread? = null

  /**
   * Hands [job] to the JS thread, or holds it until the [inlineWindow] it was settled in closes,
   * when the JS thread is already inside the very call it belongs to.
   */
  internal fun postSettle(job: Runnable) {
    if (inlineThread === Thread.currentThread() && inlineSettle == null) {
      inlineSettle = job
      return
    }
    scheduler.post(job)
  }

  /**
   * Runs [body], the start of an export, with settles on this thread held back until it returns.
   * The held settle is then delivered before the trampoline returns, so the native caller finds the
   * outcome in place and hands JavaScript a promise that is born settled - without a separate
   * call back into Kotlin to collect it.
   */
  internal inline fun <T> inlineWindow(body: AsyncContext.() -> T): T {
    // A body can call a JavaScript function that starts another async export, so windows nest. Each
    // has its own held settle: the inner one must neither deliver nor drop the outer one's, which
    // belongs to a host function still further up the stack. Both are back in place when it closes.
    val enclosingThread = inlineThread
    val enclosingSettle = inlineSettle
    inlineSettle = null
    try {
      val result = try {
        inlineThread = Thread.currentThread()
        body()
      } catch (throwable: Throwable) {
        // The trampoline fails and the native caller rejects the promise; a settle held so far
        // must not leak into the next call.
        inlineSettle = null
        throw throwable
      } finally {
        inlineThread = enclosingThread
      }
      drainInlineSettle()
      return result
    } finally {
      inlineSettle = enclosingSettle
    }
  }

  private fun drainInlineSettle() {
    val job = inlineSettle ?: return
    // Cleared before it runs: a settle that throws must not leave the slot occupied for the
    // next call.
    inlineSettle = null
    job.run()
  }

  /** Runs on the JS thread. [buffered] mirrors the transport the export's return type declared. */
  internal open fun resolveOnJSThread(
    id: Long,
    value: Any?,
    type: TypeDescriptor,
    buffered: Boolean,
  ) {
    val pointer = runtimePointer
    if (pointer == 0L) {
      return
    }

    try {
      when {
        buffered -> nativeResolveBuffered(pointer, id, Trampoline.writeResult(value, type))
        type === TypeDescriptor.Bool -> nativeResolveBoolean(pointer, id, value as Boolean)
        type is TypeDescriptor.Primitive -> nativeResolveNumber(pointer, id, (value as Number).toDouble())
        else -> nativeResolve(pointer, id, Bridge.toJni(value, type))
      }
    } catch (throwable: Throwable) {
      // The body succeeded but its result would not cross. JS must still see one settled promise,
      // so the conversion failure becomes the rejection.
      rejectOnJSThread(
        id,
        ThrowableHelper.codeOf(throwable),
        ThrowableHelper.messageOf(throwable),
        throwable.stackTraceToString(),
      )
    }
  }

  internal open fun rejectOnJSThread(id: Long, code: String, message: String, stack: String?, throwable: Throwable?) {
    rejectOnJSThread(id, code, message, stack)
  }

  /** Runs on the JS thread. */
  internal open fun rejectOnJSThread(id: Long, code: String, message: String, stack: String?) {
    val pointer = runtimePointer
    if (pointer == 0L) {
      return
    }
    nativeReject(pointer, id, code, message, stack)
  }

  /** Rex: hands one emit to this context's host. A JavaScript runtime converts it for its listeners. */
  internal open fun deliverEvent(
    event: io.github.expo.modules.v2.events.Event<*>,
    name: String,
    descriptor: TypeDescriptor,
    useBuffer: Boolean,
    payload: Any?,
  ) = io.github.expo.modules.v2.events.EventSupport.deliver(this, event, name, descriptor, useBuffer, payload)

  private companion object {
    init {
      ExpoModulesV2.load()
    }

    @JvmStatic
    private external fun nativeResolveBuffered(runtimePointer: Long, id: Long, payloadLength: Int)

    @JvmStatic
    private external fun nativeResolve(runtimePointer: Long, id: Long, value: Any?)

    @JvmStatic
    private external fun nativeResolveNumber(runtimePointer: Long, id: Long, value: Double)

    @JvmStatic
    private external fun nativeResolveBoolean(runtimePointer: Long, id: Long, value: Boolean)

    @JvmStatic
    private external fun nativeReject(
      runtimePointer: Long,
      id: Long,
      code: String,
      message: String,
      stack: String?,
    )
  }
}
