package rex.test

import dev.improve.rex.RexHost

/** The Rust test kit (`rust/rex-android-testkit`): each entry runs Rust code against [RexHost]. */
object RustKit {
  init {
    // On the desktop JVM the test task names the built library; on Android it is packaged in the APK.
    val path = System.getProperty("rex.testkit")
    if (path != null) System.load(path) else System.loadLibrary("rex_android_testkit")
  }

  /** The floor: ns per hand-written JNI static call of [rawAdd] from Rust, no Rex. */
  @JvmStatic external fun rawFloor(iterations: Int): Double

  @JvmStatic fun rawAdd(a: Int, b: Int): Int = a + b

  /** The floor for a call that hands back a buffer: ns per hand-written JNI static call of [rawBuffer] from Rust. */
  @JvmStatic external fun rawBufferFloor(iterations: Int): Double

  private val rawBuffer: java.nio.ByteBuffer = java.nio.ByteBuffer.allocateDirect(640)

  @JvmStatic fun rawBuffer(): java.nio.ByteBuffer = rawBuffer

  @JvmStatic external fun sync(api: Long, host: Long): String
  @JvmStatic external fun asyncCalls(api: Long, host: Long): String
  @JvmStatic external fun threads(api: Long, host: Long, threads: Int, iterations: Int): String
  @JvmStatic external fun subscribe(api: Long, host: Long): Long
  @JvmStatic external fun received(sink: Long): String
  @JvmStatic external fun unsubscribe(sink: Long)
  @JvmStatic external fun emit(api: Long, host: Long, count: Int): String
  @JvmStatic external fun bench(api: Long, host: Long, iterations: Int): String
  @JvmStatic external fun loop(api: Long, host: Long, kind: Int, iterations: Int): Long
  @JvmStatic external fun drift(api: Long, host: Long, module: String): String
  @JvmStatic external fun clipboard(api: Long, host: Long): String
  @JvmStatic external fun reentrant(api: Long, host: Long): String
  @JvmStatic external fun coexistence(api: Long, host: Long): String
  @JvmStatic external fun sharedRefs(api: Long, host: Long): String
  @JvmStatic external fun keepToken(api: Long, host: Long, name: String): String
  @JvmStatic external fun dropToken(): Boolean
  @JvmStatic external fun surfaceWindow(api: Long, host: Long): String
  @JvmStatic external fun counterSum(api: Long, host: Long): String
  @JvmStatic external fun counterSumUnaided(api: Long): String
  @JvmStatic external fun adderAudience(api: Long, host: Long): String
  fun adderAudience(host: RexHost) = adderAudience(RexHost.apiPointer, host.nativePointer)
  @JvmStatic external fun loaded(api: Long, host: Long, name: String): Boolean
  @JvmStatic external fun uptime(api: Long, host: Long): String
  @JvmStatic external fun reaches(api: Long, host: Long): String
  @JvmStatic external fun closures(api: Long, host: Long): String
  @JvmStatic external fun installed(api: Long, host: Long): String
  @JvmStatic external fun installedReplacedDropped(): Boolean
  @JvmStatic external fun changes(api: Long, host: Long): String
  @JvmStatic external fun asyncClosures(api: Long, host: Long): String
  @JvmStatic external fun detachedDropped(): Boolean
  @JvmStatic external fun installBenchClosures(api: Long, host: Long)
  @JvmStatic external fun rawEcho(x: Int): Int
  @JvmStatic external fun values(api: Long, host: Long): String
  fun values(host: RexHost) = values(RexHost.apiPointer, host.nativePointer)
  @JvmStatic external fun watchActivities(api: Long, host: Long): Long
  @JvmStatic external fun activityReport(watch: Long, activityId: Int): String
  @JvmStatic external fun unwatchActivities(watch: Long)
  @JvmStatic external fun installReentrant(api: Long, host: Long): Long
  @JvmStatic external fun reentrantLog(handle: Long): String
  @JvmStatic external fun dropReentrant(handle: Long)
  fun installReentrant(host: RexHost) = installReentrant(RexHost.apiPointer, host.nativePointer)
  @JvmStatic external fun serviceProcess(api: Long, host: Long): String
  fun serviceProcess(host: RexHost) = serviceProcess(RexHost.apiPointer, host.nativePointer)
  fun watchActivities(host: RexHost) = watchActivities(RexHost.apiPointer, host.nativePointer)

  fun sync(host: RexHost) = sync(RexHost.apiPointer, host.nativePointer)
  fun asyncCalls(host: RexHost) = asyncCalls(RexHost.apiPointer, host.nativePointer)
  fun threads(host: RexHost, threads: Int, iterations: Int) = threads(RexHost.apiPointer, host.nativePointer, threads, iterations)
  fun subscribe(host: RexHost) = subscribe(RexHost.apiPointer, host.nativePointer)
  fun emit(host: RexHost, count: Int) = emit(RexHost.apiPointer, host.nativePointer, count)
  fun bench(host: RexHost, iterations: Int) = bench(RexHost.apiPointer, host.nativePointer, iterations)
  fun loop(host: RexHost, kind: Int, iterations: Int) = loop(RexHost.apiPointer, host.nativePointer, kind, iterations)
  fun drift(host: RexHost, module: String) = drift(RexHost.apiPointer, host.nativePointer, module)
  fun clipboard(host: RexHost) = clipboard(RexHost.apiPointer, host.nativePointer)
  fun reentrant(host: RexHost) = reentrant(RexHost.apiPointer, host.nativePointer)
  fun loaded(host: RexHost, name: String) = loaded(RexHost.apiPointer, host.nativePointer, name)
  fun uptime(host: RexHost) = uptime(RexHost.apiPointer, host.nativePointer)
  fun reaches(host: RexHost) = reaches(RexHost.apiPointer, host.nativePointer)
  fun closures(host: RexHost) = closures(RexHost.apiPointer, host.nativePointer)
  fun installed(host: RexHost) = installed(RexHost.apiPointer, host.nativePointer)
  fun changes(host: RexHost) = changes(RexHost.apiPointer, host.nativePointer)
  fun asyncClosures(host: RexHost) = asyncClosures(RexHost.apiPointer, host.nativePointer)
  fun installBenchClosures(host: RexHost) = installBenchClosures(RexHost.apiPointer, host.nativePointer)
}
