import RexCore

/// A Rex module in the executable target itself.
@RexModule
final class AppInfo {
  @Rex func name() -> String {
    "rex-mac-app"
  }

  @Rex func double(_ value: Int) -> Int {
    value * 2
  }
}
