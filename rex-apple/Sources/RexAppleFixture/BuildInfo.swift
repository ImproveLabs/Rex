import RexCore

/// How this library was built: `tests/language_mode.rs` checks that a run of the Rust tests used the language mode it
/// asked for (`REX_SWIFT_LANGUAGE_MODE`, `scripts/check-swift5.mjs`).
@RexModule
public final class BuildInfo: BuildInfoSpec {
  /// 5 when the fixture was compiled in Swift 5 language mode, else 6.
  public var swiftLanguageMode: Int32 {
    #if swift(>=6)
    6
    #else
    5
    #endif
  }
}
