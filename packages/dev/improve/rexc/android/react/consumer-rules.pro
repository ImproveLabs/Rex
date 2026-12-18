# Rexc's consumer rules for the expo-modules-v2-react AAR, added to upstream's own (`react/consumer-rules.pro`) by the
# codemod on `react/build.gradle.kts`.

# Rexc: librexc-core reaches the Rexc runtime by name from JNI_OnLoad (FindClass, GetFieldID,
# GetMethodID on RexcModuleBinding, RexcMember, RexcCalls, RustFunction, ...). Without this an R8
# release build aborts in Application.onCreate (verified: NoSuchFieldError RexcModuleBinding.instance).
-keep class dev.improve.rexc.** { *; }

# Rexc: a @RexcModule is created like an @ExpoModule, and librexc-core resolves its members by the JVM
# name and descriptor the compiler plugin stamped (GetMethodID), so R8 must neither strip nor
# rename them. Records may be renamed: buffered arguments cross trampolines whose descriptors hold
# only primitives (verified with R8 full mode, Expo SDK 59 app).
-keepclassmembers @dev.improve.rexc.RexcModule class * {
  <init>();
  static ** INSTANCE;
  public <methods>;
}

# Rexc: platform objects (SharedRef<T>, shape code `P`). librexc-core finds SharedRef by name and calls getRef(), and
# the descriptor of a member that takes or returns one names the class.
-keep class io.github.expo.modules.v2.SharedRef { public ** getRef(); }
