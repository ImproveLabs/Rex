# The instrumentation APK of a minified (R8) release build: androidx.test refers to annotations it
# does not ship, and the test class is found by name.
-dontwarn com.google.errorprone.annotations.**
-keep class dev.rexcspike.app.RexcExpoAppTest { *; }
