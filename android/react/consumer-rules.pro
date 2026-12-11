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

# The generated type index (`discoveredExpoTypes()`) looks shared object, record, union and view props
# classes up by the name `Class.getName` gives them, so those names must survive shrinking.
-keepnames class * extends io.github.expo.modules.v2.SharedObject
-keepnames class * implements io.github.expo.modules.v2.records.Record
-keepnames class * implements io.github.expo.modules.v2.unions.Union
-keepnames @io.github.expo.modules.v2.ViewProps class *
