// Compile-time stand-ins for the platform annotations (public in android.jar since API 34). ART matches
// them by descriptor and reads them from the build-visible annotations d8 writes; they are not dexed.
package dalvik.annotation.optimization

@Retention(AnnotationRetention.BINARY)
@Target(AnnotationTarget.FUNCTION)
annotation class FastNative

@Retention(AnnotationRetention.BINARY)
@Target(AnnotationTarget.FUNCTION)
annotation class CriticalNative
