-keepclassmembers @io.github.expo.modules.v2.ExpoModule class * {
  <init>();
  static ** INSTANCE;
}

-keepclassmembers class * implements io.github.expo.modules.v2.records.Record {
  static ** recordCodec$ExpoModulesV2;
}

-keepclassmembers class * implements io.github.expo.modules.v2.unions.Union {
  static ** unionCodec$ExpoModulesV2;
  static ** Companion;
}
-keepclassmembers class **$Companion {
  static ** unionCodec$ExpoModulesV2;
}

-keepclassmembers enum * implements io.github.expo.modules.v2.Enumerable {
  public static **[] values();
}
-keepclassmembers,allowobfuscation enum * implements io.github.expo.modules.v2.Enumerable {
  !static <fields>;
}

# Rex: librex-core reaches the Rex runtime by name from JNI_OnLoad (FindClass, GetFieldID,
# GetMethodID on RexModuleBinding, RexMember, RexCalls, RustFunction, ...). Without this an R8
# release build aborts in Application.onCreate (verified: NoSuchFieldError RexModuleBinding.instance).
-keep class dev.improve.rex.** { *; }

# Rex: a @RexModule is created like an @ExpoModule, and librex-core resolves its members by the JVM
# name and descriptor the compiler plugin stamped (GetMethodID), so R8 must neither strip nor
# rename them. Records may be renamed: buffered arguments cross trampolines whose descriptors hold
# only primitives (verified with R8 full mode, Expo SDK 59 app).
-keepclassmembers @dev.improve.rex.RexModule class * {
  <init>();
  static ** INSTANCE;
  public <methods>;
}

# Rex: platform objects (SharedRef<T>, shape code `P`). librex-core finds SharedRef by name and calls getRef(), and
# the descriptor of a member that takes or returns one names the class.
-keep class io.github.expo.modules.v2.SharedRef { public ** getRef(); }
