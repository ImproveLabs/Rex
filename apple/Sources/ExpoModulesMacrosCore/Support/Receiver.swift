import SwiftSyntax

/// Where a directly-bound closure gets the Swift value it calls into. This is one of the two
/// orthogonal axes of a binding; the other is the `Phase` (which JS object the member is installed
/// on). The two are independent: choosing the prototype phase does not by itself decide whether the
/// receiver is `self`, `_self`, or the metatype.
///
/// - A module is a singleton, so its bindings call `self` and ignore the JS `this`.
/// - An *instance* member of a JavaScript class has a distinct native instance per JS object, so it
///   recovers the typed receiver from `this`.
/// - A `static`/`class` member has no instance at all; it calls the Swift member on the metatype
///   (`Cache.open(…)`) and ignores `this` (which, on the static side, is the constructor).
/// - A function of a view finds the view by the tag of the JS `this` and calls it on the main actor. A function of a
///   view that runs on the JavaScript thread finds the view there and calls it like an instance member.
internal enum Receiver {
  /// The module singleton; the closure captures `self` strong.
  case module
  /// An instance of a JavaScript class; the closure captures nothing and recovers the receiver from
  /// `this` per call with the given statement, which binds `_self`. The class macro builds the
  /// statement, since the way to recover the instance depends on the kind of class. `@ExpoView` also
  /// uses it for a function of a view that runs on the JavaScript thread, with a statement that finds the
  /// mounted view.
  case instance(unwrapStatement: String)
  /// A `static`/`class` member of the given concrete type; the closure captures nothing and calls the
  /// Swift member on the type itself, ignoring `this`.
  case staticMember(typeName: String)
  /// A view of the given concrete type; the closure captures nothing. It decodes `this` into `_view` (a
  /// `NativeViewReference`), and calls the function on the main actor, where `_view` passes the view to
  /// the call as `_self`.
  case view(typeName: String)
  /// A `@SharedObject` whose `@JS` function runs on `@MainActor`; the closure captures nothing. It decodes
  /// `this` into `_receiver` (a `SharedObjectReference`), and calls the function on the main actor via
  /// `_receiver.call`, where `_receiver` resolves the paired instance or mounted SwiftUI `ViewState` and
  /// passes it to the call as `_self`.
  case mainActorSharedObject(typeName: String)

  /// The expression the body calls members on: `self` for a module, `_self` (bound by `unwrapStatement`)
  /// for a class instance, the type name for a static member. The leading underscore on `_self`
  /// avoids colliding with a user member like `var owner`.
  var callee: String {
    switch self {
    case .module:
      return "self"
    case .instance, .view, .mainActorSharedObject:
      return "_self"
    case .staticMember(let typeName):
      return typeName
    }
  }

  /// The leading body line binding the receiver, or `nil` when nothing needs to be unwrapped (a module
  /// reads `self` directly; a static member calls the type directly). For a class instance, it is the
  /// statement of the case. A view function and a main-actor shared object function decode their
  /// reference in `JSFunction`.
  ///
  /// The statement reads the `this` object from the borrowed `JavaScriptBorrowedValue` (`asObject(in:)`):
  /// an async binding unwraps in its synchronous decode phase, before the borrowed value's lifetime ends,
  /// and only the recovered native instance crosses into the async body.
  var unwrapStatement: String? {
    switch self {
    case .module, .staticMember, .view, .mainActorSharedObject:
      return nil
    case .instance(let unwrapStatement):
      return unwrapStatement
    }
  }

  /// The capture-clause fragment (with a trailing space, or empty when nothing is captured). A module
  /// captures `self` strong; a class instance, a static member, a view, and a main-actor shared object
  /// capture nothing.
  var captureClause: String {
    switch self {
    case .module:
      return "[self] "
    case .instance, .staticMember, .view, .mainActorSharedObject:
      return ""
    }
  }
}

/// Which JS object a set of bindings is installed on: the second orthogonal axis alongside `Receiver`.
/// It selects the decorator entry point's argument label and the local name the body binds members onto,
/// mirroring JS class semantics (a class has a constructor function whose `.prototype` carries instance
/// members).
/// The raw value is the argument label of the decorator entry point, which is also the local name the
/// body binds members onto.
internal enum Phase: String {
  /// A concrete JS object: a singleton's own object (the module). Instance method; receiver `self`.
  case object
  /// The class constructor's `prototype`, carrying per-instance members. Static; receiver `_self`. A view
  /// binds its members on the same phase, into the object that the React component of the view adds to the
  /// prototype chain of each host instance; receiver `_self` found from `_view` (see `Receiver.view`).
  case prototype
  /// The class constructor function itself, carrying `static`/`class` members. Static; receiver the type.
  case constructor
}
