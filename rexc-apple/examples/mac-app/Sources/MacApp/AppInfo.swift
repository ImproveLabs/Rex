import RexcCore

/// A Rexc module in the executable target itself (its Spec is generated from `rust/app-info`).
@RexcModule
public final class AppInfo: AppInfoSpec {
  public func name() -> String {
    "rexc-mac-app"
  }

  public func double(value: Int) -> Int {
    value * 2
  }
}
