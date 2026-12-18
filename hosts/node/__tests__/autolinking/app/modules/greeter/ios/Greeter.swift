import RexcCore

@RexcModule
public final class Greeter: GreeterSpec {
  public func greet(name: String) -> String { "Hello, \(name), from Swift" }
}
