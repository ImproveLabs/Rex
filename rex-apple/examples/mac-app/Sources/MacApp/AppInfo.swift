import RexCore

/// A Rex module in the executable target itself (its Spec is generated from `rust/app-info`).
@RexModule
public final class AppInfo: AppInfoSpec {
  public func name() -> String {
    "rex-mac-app"
  }

  public func double(value: Int) -> Int {
    value * 2
  }
}
