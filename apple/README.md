<p>
  <a href="https://docs.expo.dev/modules/">
    <img
      src="https://raw.githubusercontent.com/expo/expo-modules-macros/main/.github/resources/expo-modules-macros.svg"
      alt="expo-modules-macros"
      height="64" />
  </a>
</p>

`expo-modules-macros` is the Swift compiler plugin behind the Expo Modules API. It implements the macros that [`expo-modules-core`](https://github.com/expo/expo/tree/main/packages/expo-modules-core) declares, so a module author writes plain Swift declarations and the plugin synthesizes the code that binds them to JavaScript.

The same executable doubles as a source scanner CLI.

# Installation

This package is not meant to be installed directly. It is a dependency of `expo-modules-core`, so every Expo project already has it. The published package contains a prebuilt universal (arm64 + x86_64) macOS binary at `apple/ExpoModulesMacros`, so CocoaPods builds never build the plugin themselves. A Swift package can build it from source instead (see [Swift packages](#swift-packages)).

The Windows and Linux binaries ship in their own packages, one per platform and architecture:

- `@expo/modules-macros-win32-x64` and `@expo/modules-macros-win32-arm64`, each with an `ExpoModulesMacros.exe`. They need only Windows system libraries and the Microsoft Visual C++ runtime.
- `@expo/modules-macros-linux-x64` and `@expo/modules-macros-linux-arm64`, each with an `ExpoModulesMacros`. They need glibc 2.34 or newer and the GNU C++ runtime (`libstdc++` and `libgcc_s`), for example on Ubuntu 22.04, Debian 12, Red Hat Enterprise Linux 9 or Amazon Linux 2023. They don't run on musl distributions such as Alpine Linux.

This package lists them as optional dependencies, and their `os`, `cpu` and (on Linux) `libc` fields make npm, pnpm and Yarn install only the one that matches the machine, so other machines don't download them. The Swift runtime is linked in statically, so the executables run without a Swift toolchain.

# Macros

- **`@ExpoModule(_ name: String? = nil, classes: [Any.Type] = [], views: [Any.Type] = [])`** on a class. Turns the class into a module: binds its `@JS` members into the module's JavaScript object, registers the listed `@SharedObject`/`@JSClass` classes and `@ExpoView` views by type, and resolves the module name from the argument, falling back to the class name. It also synthesizes everything inheriting from `Module` used to provide, so a module class can carry any superclass, or none. It adds an `@unchecked Sendable` conformance when the class isn't `Sendable` yet (see [Sendable conformance](#sendable-conformance)).
- **`@JS(_ jsName: String? = nil, _ options: JSOptions...)`** and **`@JS(symbol:_:)`** on a member of a module, shared object or JavaScript class. Marks a function, property or initializer for export. A function or a computed property can be written in JavaScript with `#script` (see below). The class macro reads only the class body, so `@JS` on a member of an extension, or of a type without `@ExpoModule`, `@SharedObject` or `@JSClass`, is an error. So is `@JS` on an initializer or a `static` member of a module, since JavaScript doesn't construct a module and gets only its instance. `@JS` on any other declaration, such as a subscript, is an error too. A `@JS` function or initializer can't be generic, since the binding converts each value by its static type. `@ExpoModule`, `@SharedObject` and `@JSClass` bind each marked member straight into the JavaScript object, with the argument decoding, the call and the result encoding inlined, so there is no dynamic per-call path. The JS name defaults to the Swift name; pass a string to override it. Two `@JS` members with the same JS name on one JavaScript object are a compile-time error, since JavaScript could reach only one of them. The static and instance members of a shared object or a JavaScript class bind onto different objects, so they can share a name. A name that JavaScript already gives a meaning on the object is an error too: `__proto__` on any object, `constructor` on the prototype of a shared object or a JavaScript class, and `prototype` on its constructor. To bind a function or property under a symbol instead of a name, pass `symbol:`: a case of `JavaScriptSymbol.WellKnown`, such as `@JS(symbol: .iterator)` for `Symbol.iterator`, or a string literal, such as `@JS(symbol: "app.id")` for `Symbol.for("app.id")`. A function bound under a symbol is named after it in brackets, such as `[Symbol.iterator]`, as JavaScript names such a method. A function under `Symbol.hasInstance` or `Symbol.toStringTag` is defined as a data property first, since an assignment can't shadow what the prototype chain holds under these keys: a read-only `Symbol.hasInstance` on `Function.prototype`, and a `Symbol.toStringTag` accessor without a setter on the base `SharedObject` prototype. A symbol never collides with a name, and `symbol:` on an initializer is an error. In the `scan-exports` output, such a member has a `symbol` field instead of a `jsName`. The macro also checks that every type crossing the boundary is convertible in the direction it travels. For a top-level declaration, a bad type is reported on the author's own declaration. In an `@ExpoModule`, `@SharedObject` or `@JSClass` class, the class macro makes the check, since only it sees the type aliases in the class body, so the error is reported on the class and names the member and its argument labels, such as `local function 'move(_:by:returning:)' requires that 'Point' conform to 'JavaScriptEncodable'`. A `lazy var` is read-only from JavaScript. On the first read, its getter stores the value as a data property on the JavaScript object, so later reads don't call into native code. On a frozen object the value isn't stored, and each read calls the getter. The `.cached` option gives a getter-only computed property the same behavior without Swift storage: on the first read, the getter runs and its value is stored as a data property on the JavaScript object, so the property is read-only from JavaScript and each runtime runs the getter once. For a shared object or a JavaScript class, each instance stores its own value, and for a `static` member, the constructor stores it. Use `.cached` instead of a `lazy var` for a member that more than one runtime can read, such as the main runtime and a worklet runtime: two runtimes on different threads can read a `lazy var` for the first time at once, which is a data race on its storage. A getter that must run once per process can read a `static let`, which Swift initializes once. `.cached` on a function, an initializer, a stored property, a settable property or a `lazy var` is an error. A computed property getter can't be `async`, since JavaScript property access is synchronous. The `.concurrent` option moves an `async` body off the JavaScript thread while still decoding and encoding on it. The `.withAsync("name")` option binds a synchronous function a second time under that name, as a function that returns a promise and runs the body on the concurrent thread pool. That function isn't isolated to the JavaScript thread, so its body must be safe to run on any thread. Because of that, a `.concurrent` function and a function with `.withAsync` can't take or return a JavaScript value such as `JavaScriptValue` or `JavaScriptObject` (directly or inside an optional, collection or tuple), and an `async` function can't return one either, since it can resume off the JavaScript thread; the macro reports these types. The macro reports a function isolated to a global actor through its own attribute or its type's. When the isolation comes from elsewhere, such as a protocol, the error points into the generated code, so mark the function `nonisolated`. A function or initializer can take a closure argument, such as `(Point) throws -> Size` or `(String) async throws -> Data`. JavaScript passes a function for it, and native code can store the closure and call it from any thread. A closure that throws or returns a value blocks the caller until JavaScript returns, and an `async` closure suspends instead and awaits a promise that the function returns. A closure that returns a value must be `throws`, so that an error from JavaScript can reach the caller. A non-throwing `Void` closure returns before JavaScript reads its arguments, so don't change a class instance after passing it to one. A synchronous function or an initializer can take the JavaScript runtime as its last parameter, `in runtime: borrowing JavaScriptRuntime`, for example to create a JavaScript value. The binding passes the runtime of the call, and JavaScript doesn't see the parameter. The runtime can be used only on the JavaScript thread, and an `async` function can resume on another thread after an `await`, so the macro reports the parameter on an `async` function or a function with `.withAsync`, and when it isn't the last parameter, isn't labeled `in`, isn't `borrowing` or is optional. The macro finds the parameter by its type as written, so write it as `JavaScriptRuntime`: a typealias or a subclass is decoded as a JavaScript argument instead.
- **`#script(_ body: String)`** as the only statement of the body of a `@JS` function, or of the getter, or the getter and the setter, of a computed `@JS` property. Writes the member in JavaScript: the string is the body of a JavaScript function, such as `#script("return this.titles.join(separator);")`. The function gets the parameters of the Swift function, by their internal names, which `scan-exports` also gives the TypeScript types. A setter gets `newValue`, or the name in `set(name)`. An `async` function is an `async function`, which returns a promise. The function has the `name` that JavaScript gives a method under the same key, such as `format`, `[Symbol.iterator]` or `get title`, without a binding of that name in the body, so a body can still call a global with the same name. A generator can't be written in JavaScript yet. The class macro evaluates the function once in each runtime, when core builds the JavaScript object or class, and binds it, so a call from JavaScript runs the script and doesn't go into native code. A getter, or a getter and a setter, are defined as the accessors of the property. The function is always a `function`, so `this` is the object that JavaScript calls the member on: the module object, the instance, or the constructor for a `static` member. The macro returns `Never` and expands to `fatalError(...)`, so the body type-checks for any type, and the class macro marks the member `@available(*, unavailable)`, so a use in Swift is a compile error. The Swift declaration gives the name, the `symbol:` argument and the types that `scan-exports` reports. The body must be one string literal without interpolation, since the class macro copies it into the hook, which runs without an instance. Multi-line and raw strings work. The label of the evaluated function names the member, such as `Playlist.prototype.format` or `get Playlist.prototype.title`, and its lines are the lines of the body, so a syntax error or a stack trace points to it. A syntax error makes the hook throw, so the JavaScript object or class fails to build. The macros report `#script` next to other statements, in a closure, an initializer, a property observer or the initial value of a stored property, in a member without `@JS`, outside a binding class or in an `@ExpoView` class, which binds only members written in Swift, in a property with one accessor written in Swift, and in a declaration with more than one binding. They also report a parameter without a name or with a name that JavaScript reserves, such as `delete`. `.concurrent`, `.withAsync`, `.cached` and a runtime parameter don't apply to a member written in JavaScript and are errors there.
- **`@Event(_ name: String? = nil, _ options: EventOptions...)`** on a function-typed `var`. Expands the property into a closure that emits the event, so calling the property sends it to JavaScript with the closure's parameter as the payload. The JS name defaults to the property name with a leading `on` stripped. `@ExpoModule` and `@SharedObject` warn when two events in the class body have the same JS name. By default the event is scheduled on the JavaScript thread. The `.inline` option runs the listeners before the call returns when it is made on the JavaScript thread, and schedules the event otherwise; it never blocks. The `.blocking` option runs the listeners before the call returns on any thread, so a call from another thread blocks until the JavaScript thread runs them. An event property is callable from any thread with each option. The closure captures only the event dispatcher that `expo-modules-core` gives a module or a shared object (`_eventDispatcher` of `BaseModule` and `SharedObject`) and sends the event through it, so a stored closure doesn't keep the object alive. A call after the object is gone is dropped: silently for a module, and with a warning for a shared object. A class without that dispatcher can't have an `@Event`, and that includes an `@ExpoModule` class that doesn't inherit `Module`. The payload must be `JavaScriptEncodable`, a tuple, or a free-form type such as `[String: Any]`, which converts as for `@JS`. A type that holds `Any` in another shape, such as `[Int: Any]`, is an error. The macro sees the type as written, so a typealias of a free-form type fails the `JavaScriptEncodable` check: write the type itself. In the Swift 6 language mode, a payload that isn't `Sendable` needs `sending` in the function type, as in `(sending [String: Any]) -> Void`. The macro warns about a free-form payload without `sending`, with a Fix-It that adds it.
- **`@SharedObject(_ name: String? = nil)`** on a subclass of `SharedObject`, direct or not, such as a `SharedRef<T>` subclass. Binds the class's `@JS` members through the hooks of `AnyJavaScriptClass` that core calls when it builds the JavaScript class (`_decorateClass(prototype:in:)`, `_decorateClass(constructor:in:)`, and `_constructInstance(this:arguments:in:)` for a `@JS init`), which `SharedObject` implements, and emits the JS class name, which defaults to the class name. It also emits the place of the class in the JavaScript class chain: `_jsClassType` returns the class, and `_jsSuperclassType` returns the nearest superclass with the macro, or `nil` when no superclass has it. Core builds the JavaScript class of that superclass first and creates the JavaScript class of the class on it, so the JavaScript chain follows the Swift chain. A class without the macro binds no members of its own: it inherits `_jsClassType` and the hooks of the nearest superclass with the macro. A class without an inheritance clause is an error, with a Fix-It that adds `: SharedObject`. A module exposes the class through `@ExpoModule(classes:)`, which only accepts classes that conform to `AnyJavaScriptClass`, such as `SharedObject` subclasses. Each class binds only its own `@JS` members. A subclass of another `@SharedObject` class gets the members of that class through the prototype chain, and its own members shadow inherited members with the same JS name. The hooks of an `open` class are `open`, so a subclass in another module can override them. A subclass that isn't `final` can't be constructed from JavaScript through the `@JS init` of its superclass, so give each subclass that JavaScript constructs its own `@JS init`. A `@SharedObject` class (or an individual `@JS` function on one) can be `@MainActor`: each `@MainActor` `@JS` function binds as an async JavaScript function that returns a promise, decoding arguments on the JavaScript thread, awaiting the call on the main actor, and encoding the result on the JavaScript thread, so its argument and return types must be `Sendable` and closure arguments must be `@Sendable`. `@JS` properties on a `@MainActor` `@SharedObject` get `@JavaScriptActor` so they stay synchronous on the JavaScript thread, while an explicit `@MainActor` `@JS` property, a `@MainActor` `@JS init`, `.withAsync` on a `@MainActor` function, or a runtime parameter or JSI value on a `@MainActor` function is an error. Using `@SharedObject` on a `ViewState<Props>` subclass is an error with a Fix-It that switches to `@ViewState`. It adds an `AnySharedObject` conformance when the class doesn't conform yet. A subclass of `SharedObject` conforms already. Like `@ExpoModule`, it adds an `@unchecked Sendable` conformance when the class isn't `Sendable` yet.
- **`@JSClass(_ name: String? = nil)`** on any class. Gives the class a JavaScript class without making it a shared object: binds its `@JS` members and its `@JS init` through the hooks of `AnyJavaScriptClass`, and emits the JS class name and the place of the class in the JavaScript class chain, as `@SharedObject` does. The class needs no superclass. A class whose superclass doesn't conform to `AnyJavaScriptClass` is the root of its chain: it implements the hooks instead of overriding them, with `nonisolated` class properties so that core can read them off the main actor, its `_jsSuperclassType` is `nil`, and it gets a `_constructInstance` that returns `nil` when it has no `@JS init`, so that a subclass can override it. The compiler tells the macro which class is a root: it passes `AnyJavaScriptClass` in the conformances of the member role only when no superclass conforms yet, also through a class without the macro or in another module. A subclass of another `@JSClass` class overrides the hooks, and its JavaScript class extends the one of that class. A root gets `nonisolated` conformances to `AnyJavaScriptClass` and `JavaScriptDecodable`, and an `@unchecked Sendable` conformance when it isn't `Sendable` yet. Core attaches a native state that holds the native instance to the JavaScript object, and reads it back for an instance binding (`_native(from:)`) and to decode an argument. Unlike a shared object, the instance has no registry ID and no events (`@Event` needs the event dispatcher of a module or a shared object), and core doesn't map it back to its JavaScript object. So the class isn't `JavaScriptEncodable`, and a `@JS` member that returns it fails the conformance check of the class macro. A module exposes the class through `@ExpoModule(classes:)`. JavaScript gets an instance only from the constructor, so the macro warns about a `final` class that has instance `@JS` members but no `@JS init`. A `@JSClass` class can't be a shared object: the macro reports a class that inherits from one, with a Fix-It that uses `@SharedObject`. It finds a class whose clause names `SharedObject`, `SharedRef` or `AnySharedObject` by the name, and any other one because the compiler doesn't pass `AnySharedObject` in the conformances of the member role then, so the core declaration lists `AnySharedObject` there. A class can't have both macros: `@SharedObject` reports the class, with a Fix-It that removes `@JSClass`. A `@SharedObject` class can't extend a `@JSClass` class yet, since `@SharedObject` needs a `SharedObject` superclass.
- **`@Record()`** on a struct, or on a final class with no inheritance clause (declare a class's protocol conformances in an extension). Treats every non-static, non-private, non-computed stored property as a field, with no per-field wrapper, and synthesizes the memberwise initializer, the conversions in both directions, and the `Record` conformance. A record converts only from and to JavaScript values: its `from(dictionary:appContext:)` throws `RecordDictionaryConversionException`, so a record can't be created from a native `[String: Any]`. A `@Union` can be a record property. Requiredness is inferred: a default value makes a field optional, an optional type makes it nullable and optional. The memberwise initializer sets every field, so a field that is a `let` with a default value is an error. It doesn't set a `private` or `fileprivate` stored property, so such a property needs a default value, unless it's an optional `var` or the type declares its own memberwise initializer.
- **`@Union()`** on an enum whose cases each carry one associated value. Models a TypeScript union. Synthesizes the conversions in both directions, a typed accessor per payload type, and the `JavaScriptDecodable` and `JavaScriptEncodable` conformances. Decoding is ordered: the first case whose payload decodes wins, so the more specific case goes first. The macro warns about a case that an earlier case always decodes first: any case after a `JavaScriptValue` case, and a case with a payload that decodes only numbers, such as `Float` or `Int32`, after a `Double`, `Float` or `CGFloat` case.
- **`@ViewProps()`** and **`@ViewProps(extending:)`** on a struct. Turns every non-static, non-private, non-lazy stored property into a view prop: value props decoded from Fabric and function-typed event props bound to the view's event emitter, with no per-field wrapper. Synthesizes `PropName`, `PropSet`, `Diff`, `_eventNames`, `_resetViewProp(_:in:)`, a public `init()` when Swift's own can't satisfy `AnyViewProps`, and the `AnyViewProps` conformance (`allProps`, `propSet(for:)`, `_decode(_:from:in:)`, and `_bindEvents(to:)`). Pass `extending:` with another `@ViewProps` type to inherit its props and events.
- **`@ExpoView<Props: AnyViewProps>(_ name: String? = nil)`** and **`@ExpoView<Props: AnyViewProps, State: ViewState<Props>>(_ name: String? = nil)`** on an `ExpoNativeView` subclass or a SwiftUI `View` struct. Binds the view to its `@ViewProps` struct via a synthesized `Props` typealias, emits `_jsName` when overridden, and conforms the type to `AnyNativeUIKitView` (class) or `AnyNativeSwiftUIView` (struct). For a SwiftUI `View` struct, it also synthesizes `props`, `children`, `appContext`, and `init(props:children:appContext:)`. With a second generic argument on a SwiftUI `View` struct, it binds a `ViewState<Props>` subclass (annotated with `@ViewState` when it exposes `@JS` members), synthesizing `StateType`, `@ObservedObject public var state: StateType`, and `init(props:state:children:appContext:)`. A second generic argument on a UIKit `ExpoNativeView` subclass is an error. Register views on a module with `@ExpoModule(views:)`. A UIKit view class (or a SwiftUI `@ViewState` class) can have `@JS` instance functions, which JavaScript calls on the ref of the view, such as `ref.current.play()`, and `@JS` instance properties, which JavaScript reads and writes synchronously, such as `ref.current.position`. The macro binds them in `_decorateView(prototype:in:)` and sets `_hasJSMembers`, and core passes the object to the React component of the view, which adds it to the prototype chain of each host instance. A function runs on the main actor, and returns a promise, also when it's synchronous: its binding decodes the JavaScript `this` as a `NativeViewReference` (core reads the tag of the view from `__nativeTag`), decodes the arguments on the JavaScript thread, finds the view and calls the function on the main actor, and encodes the result on the JavaScript thread. So the types of the arguments and the result must be `Sendable`, which the generated `_assertTypesConformance()` checks with an error that names the function, and a closure argument must be `@Sendable`. The binding calls a `nonisolated` or `@JavaScriptActor` function from the JavaScript thread instead, as for a function of a module: it finds the mounted view with `withMountedView(_:)` of `NativeViewReference` and calls the function. A synchronous one runs on the JavaScript thread and returns its result. An `async` one returns a promise, and Swift decides where it continues, as for an `async` function of a module: a `nonisolated async` function runs on the concurrent thread pool, unless `NonisolatedNonsendingByDefault` is on. Its arguments and its result don't need to be `Sendable`, and a synchronous one can take the runtime parameter and JSI values. The binding keeps the view until the call returns, also when the view unmounts meanwhile. A property runs on the JavaScript thread: its getter and setter decode `this` as a `NativeViewReference`, find the mounted view with its `withMountedView(_:)`, and read or write the property there. So the macro adds `@JavaScriptActor` to a computed `@JS` property or a `let` that doesn't choose its isolation, as `@ExpoModule` does, and such a property can also be `nonisolated`. A stored `var` must be `nonisolated` or `@JavaScriptActor`. The macro reports one that is neither, with a Fix-It that adds `@JavaScriptActor`, and a Fix-It that adds `nonisolated` when the mutex below can keep the property. The view and JavaScript share a `nonisolated` stored `var`, such as `@JS nonisolated var position = 0.0`: the macro adds `@_MutexStored` to it, which keeps the value in a mutex (`_Mutex` in core, a typealias of its `Mutex`). So the type of the value must be `Sendable` (an error in the Swift 6 language mode, a warning in Swift 5), and each read and each write takes the lock once, so `position += 1` isn't atomic. A write from JavaScript doesn't notify the view; to react to it, use a computed property with a setter. Such a property needs its own declaration, a type annotation or a literal initial value, no `willSet` or `didSet`, and can't be `weak` or `unowned`. The mutex takes the name of the property with a `_` prefix, so the macro reports a property whose mutex would take the name of another member, such as `_position` for `position`. A `nonisolated(unsafe)` stored `var` gets a warning with a Fix-It that removes `(unsafe)`, because the view and JavaScript would use it without a lock. Only JavaScript uses a stored `var` isolated to `@JavaScriptActor`, so it needs no lock. The compiler doesn't let a property use the state of the view on the main actor, only state that is safe on the JavaScript thread, such as that mutex. A property isolated to another global actor, such as `@MainActor` (with a Fix-It that removes the attribute), a `lazy` or `.cached` property, an initializer, a `static` member, `.concurrent`, `.withAsync`, a global actor other than `@MainActor` and `@JavaScriptActor` on a function, and the runtime parameter and a JSI value such as `JavaScriptValue` in a function on the main actor are errors on a view. The error suggests `nonisolated` or `@JavaScriptActor` for a synchronous function, and `@JS` on a member of a SwiftUI view struct is an error that points to `@ViewState`. In the `scan-exports` output, a view has the `functions` of its class (or of its `@ViewState` class for a stateful SwiftUI view), with `async` set on each function on the main actor and on each `async` function, and its synchronous `properties`.
- **`@ViewState()`** on a concrete `ViewState<Props>` subclass. Binds the state class's `@JS` instance functions and synchronous properties onto the view's JavaScript members object by overriding `ViewState._hasJSMembers` and `ViewState._decorateView(prototype:in:)`, using the same `NativeViewReference` and `@_MutexStored` rules as `@ExpoView` on a UIKit view. Unlike `@SharedObject`, a `@ViewState` class isn't exported as a JavaScript class by `scan-packages` or `scan-exports`.
- **`@OptimizedFunction()`** on a function. Generates a peer function returning an `OptimizedFunctionDescriptor` with ObjC type encodings for use with `Function("name", descriptor)` or `AsyncFunction("name", descriptor)` in a `definition()` block.

The members and conformances that `@Record`, `@Union` and `@ViewProps` generate are `nonisolated`, so they also work in a module that builds with a default isolation, such as `-default-isolation MainActor`. The stored properties of a record still take that isolation. A class record, or a struct record with a property whose type isn't `Sendable`, then needs `nonisolated` on its declaration, for example `@Record nonisolated final class Options`. A `@ViewProps` struct needs it when it has an event prop (a function type isn't `Sendable`), a value prop whose type isn't `Sendable`, a computed prop, or a base whose type isn't `Sendable` (`@ViewProps(extending:)` stores it in a `base` property), for example `@ViewProps nonisolated struct CardProps`, and its own `init()` must be `nonisolated` too. A conformance that the type declares itself also needs `nonisolated`, for example `struct Options: nonisolated Record`.

A tuple can cross the boundary as a `@JS` argument, result or property, a `@Record` property, a `@Union` payload, an `@Event` payload, or a parameter or result of a closure argument that isn't `async`. An unlabeled tuple such as `(Int, String)` maps to an array with one value per element, and a labeled tuple such as `(x: Double, y: Double)` to an object with one property per label. A tuple must have two or more elements, all labeled or none, and each element must be convertible. Tuples nest in other tuples, optionals, arrays and `String`-keyed dictionaries. `@ExpoModule`, `@SharedObject` and `@JSClass` also resolve a type alias of a tuple, such as `typealias Span = (start: Int, end: Int)`, when the class body declares it. A macro sees only the declaration it is attached to, so an alias declared anywhere else doesn't resolve.

How that looks in a module:

```swift
import ExpoModulesCore

@ExpoModule(classes: [Cache.self])
public final class MyModule {
  @JS
  func greet(name: String) -> String {
    "Hi, \(name)"
  }

  @JS("doWork")
  func performWork() async throws { ... }

  @Event
  var onProgress: (ProgressEvent) -> Void
}

@SharedObject
final class Cache: SharedObject {
  @JS
  init(name: String) { ... }

  @JS
  func get(_ key: String) -> String? { ... }
}
```

The author-facing documentation for each macro lives next to its declaration in `expo-modules-core`, in `ios/Core/ExpoModulesMacros.swift`. This repository holds the implementations.

## Sendable conformance

Native code calls a module or shared object from more than one thread: a `.withAsync` variant runs on the concurrent thread pool, and events and closure arguments can be called from any thread. So the generated code needs the class to be `Sendable`. A subclass of `Module` or `SharedObject` can't be checked `Sendable`, because those base classes aren't, so `@ExpoModule` and `@SharedObject` add `extension MyModule: @unchecked Sendable {}`. `@JSClass` adds it to a root class too. The compiler doesn't check the class's mutable state then: keep state that more than one thread uses behind a lock or an actor. The macros add nothing when the class already declares `Sendable` or `@unchecked Sendable`, or inherits it. Swift warns on a subclass of a module, a shared object or a `@JSClass` class until the subclass restates `@unchecked Sendable`.

## Access level

Autolinking generates the modules provider in the app target, so it can reference only the `public` and `open` classes of other modules. `@ExpoModule`, `@SharedObject` and `@JSClass` warn when the class isn't `public` or `open`, with a fix-it that makes it `public`. The fix-it replaces an `internal`, `package`, `fileprivate` or `private` modifier, or adds `public` before the other modifiers. A class declared in a function can't have an access modifier, so it gets no warning.

# Scanner

The Swift compiler launches a plugin executable with no arguments and speaks the plugin protocol over stdin, so the binary treats any argument as a scanner invocation instead:

```
ExpoModulesMacros <subcommand> [options] <path> [<path> ...]

subcommands:
  scan-packages  fast scan for top-level @ExpoModule, @SharedObject, @JSClass and @ExpoView types (autolinking)
  scan-exports   deep scan of the full JS-exported surface (type generation)
  expand         print the code that the macros generate, and the macro diagnostics
  fix            apply the Fix-Its of the macro diagnostics to the files

options (scan-packages only):
  --define <flag>   treat a conditional compilation flag as set; repeatable

options (expand and fix):
  --symbol <name>      only a type ('MyModule', 'MyModule.Options') or a member ('MyModule.greet'); repeatable
  --json               a JSON report instead of text

options (expand only):
  --diagnostics-only   only the diagnostics, followed by a summary

options (fix only):
  --dry-run            print the Fix-Its without changing the files
  --only-errors        apply only the Fix-Its of errors, not those of warnings
```

The package also exposes an `expo-modules-macros` binary (`npx expo-modules-macros <subcommand> ...`) that resolves the right platform executable and forwards CLI arguments without accidentally starting the plugin server when called with no arguments.

`scan-modules` is a deprecated alias of `scan-packages`, and `scanModules()` of `scanPackages()` in the TypeScript wrapper.

For the scans, each path is a `.swift` file or a directory, scanned recursively for `.swift` files. Both scans print a JSON report to stdout, each carrying its own `schemaVersion` so a consumer can check it understands the shape before trusting it. The two versions are independent: the commands serve different consumers and change for different reasons.

## Expand

`expand` shows the code that the macros generate, as "Expand Macro" does in Xcode, but in a terminal and without a build. It takes `.swift` files and directories, runs the macros of this executable on them in process with swift-syntax, and prints the expanded source to stdout. The syntax errors and the macro diagnostics go to stderr in the compiler's `<file>:<line>:<column>: error: <message>` format, and the exit code is `1` when there is an error. With `--diagnostics-only`, it prints only the diagnostics, so it can check a module in CI or for an agent.

```sh
ExpoModulesMacros expand ios/HapticsModule.swift
ExpoModulesMacros expand --symbol HapticsModule.impactAsync ios/HapticsModule.swift
ExpoModulesMacros expand --diagnostics-only ios/
```

A file is always expanded and keeps its path as it was passed. A directory is walked like the scans walk it, skipping dependency, build, test and example directories, and only its files that use one of the macros are expanded, with their absolute paths.

`--symbol` limits the output to one declaration:

- A type (`HapticsModule`, `HapticsModule.ImpactStyle`) prints the expanded type and the extensions that its macros add.
- A member (`HapticsModule.impactAsync`, `HapticsModule.init`) prints its type, expanded with only the declarations of that name (all overloads). So `_decorateModule` holds only the code for that member.

With `--symbol`, only the diagnostics inside those declarations are printed.

With `--json`, `expand` prints an `ExpandResult` with its own `schemaVersion`, and the exit code is `0` also with error diagnostics, because the report holds them. Structured Expo macro diagnostics include a stable `id` field (omitted for syntax errors and untyped messages). A missing path, a file that isn't Swift, or a symbol that no file declares is a usage error (`2`) in both modes.

The macros only read the syntax tree, so the expansion is what the compiler gets, with three differences:

- The names that a macro makes unique (`makeUniqueName`) can differ.
- The compiler passes an extension macro only the conformances that the type doesn't have yet. `expand` passes all of them, and the macros skip the ones in the inheritance clause, so the result differs only for a conformance inherited from somewhere else.
- `@JSClass` tells a root from a subclass, and a shared object from a class that can have the macro, by the conformances that the compiler passes. `expand` passes them for every class, so it reads the classes of the expanded files instead. It treats a `@JSClass` class as a subclass when its superclass is a class in the expanded files that has `@JSClass` or `@SharedObject` or inherits from one, and reports it as a shared object when its superclass is `SharedObject`, `SharedRef`, or a class in the expanded files that has `@SharedObject` or inherits from a shared object. It finds the superclass by its name in the scope of the class, as Swift does, so two classes with the same name in different types are different classes. It shows a class whose superclass is in another file that it doesn't expand, or in another package, as a root.

Errors that need type checking, for example the conformance assertions in `_assertTypesConformance`, still need a build.

## Fix

`fix` applies the Fix-Its that the macros attach to their diagnostics, such as "Mark the function 'async'" for a `.concurrent` function, and writes the files in place. It takes the same paths and `--symbol` options as `expand`, and expands the files in the same way.

```sh
ExpoModulesMacros fix --dry-run ios/
ExpoModulesMacros fix ios/
```

Each applied Fix-It is printed to stdout as `<file>:<line>:<column>: fix-it: <message>`, followed by a summary. With `--dry-run`, the files aren't written.

`fix` applies the Fix-Its of errors and of warnings, such as "Make the class 'public'" for a module class that isn't `public`. With `--only-errors`, it applies only those of errors.

- A macro can stop at its first error, so after applying the Fix-Its of a file, `fix` expands it again and applies the new ones, until none applies (at most 10 passes, with a warning when Fix-Its are left after them). The location of a Fix-It is in the file as it was when the Fix-It was applied.
- A diagnostic with more than one Fix-It is skipped, because they are alternatives. So is a Fix-It whose edits overlap the edits of another one, or whose text isn't in the file where the edit expects it; an insertion is checked against the few bytes after it. Each skipped Fix-It is printed to stderr as a warning.
- It applies only the Fix-Its of the macros, not those of syntax errors.
- It changes only the text that a Fix-It changes and doesn't format the file. An inserted keyword can make a line longer than your formatter allows, so run your formatter after `fix` if you use one.

`fix` writes a file only when it still has the contents that `fix` read, so it doesn't overwrite a change saved meanwhile. It writes the file in place, so on macOS and Linux, symbolic and hard links, permissions, the owner, extended attributes and ACLs stay, and a read-only file isn't written. When a write fails, `fix` writes the original contents back and reports whether the file is unchanged; when that fails too, it saves them to a file in the temporary directory and names it. A file that can't be written is reported, and the other files are still fixed. A UTF-8 byte order mark is kept.

With `--json`, `fix` prints a `FixResult` with its own `schemaVersion`, reporting the applied Fix-Its, skipped Fix-Its, remaining diagnostics (after the last pass), and any per-file `writeError`. The exit code is `0` in `--json` mode also when a Fix-It is skipped, errors remain, or a file can't be written, because the report carries those details. In text mode, the exit code is `0` also when a Fix-It is skipped or errors remain, and `1` when a file can't be written. In both modes, `2` is returned for an input that `expand` doesn't take.

# TypeScript wrapper

Node consumers can call the scanner through this package instead of locating the binary and shelling out themselves:

```ts
import { expandMacros, fixMacros, scanPackages, scanExports } from 'expo-modules-macros';

const { modules, warnings } = await scanPackages(['ios/'], { defines: ['DEBUG'], timeout: 30_000 });
const { exports } = await scanExports(['ios/']);
const { files } = await expandMacros(['ios/HapticsModule.swift'], { symbols: ['HapticsModule.impactAsync'] });
const { files: fixed } = await fixMacros(['ios/'], { dryRun: true });
```

The binary is a compiled executable, so each call still spawns a process. What the wrapper owns is the part consumers would otherwise duplicate: resolving the shipped binary, building the arguments, parsing the JSON, checking `schemaVersion`, and turning a non-zero exit or an exceeded `timeout` into a `ScannerError`. The result types are hand-written mirrors of the Swift `Codable` types, which is what the version check guards against drifting.

# How the plugin reaches the compiler

`expo-modules-core` declares the macro signatures with `#externalMacro(module: "ExpoModulesMacros", type: …)`. During `pod install`, `expo-modules-autolinking` resolves this package from the core package and appends

```
-Xfrontend -load-plugin-executable -Xfrontend <plugin>/apple/ExpoModulesMacros#ExpoModulesMacros
```

to `OTHER_SWIFT_FLAGS` for `ExpoModulesCore`, every pod that depends on it, and their test specs. Expo's SPM prebuilds pass the same flag when they generate `Package.swift`, so both build systems load the same binary.

## Swift packages

The package manifest is `Package.swift` at the root of this package, so a Swift package can depend on it by its path in `node_modules` or by the URL of this repository. Its identity is then `expo-modules-macros`. The `ExpoModulesMacrosPlugin` library product gives the `ExpoModulesMacros` macro target to the targets that depend on it:

```swift
dependencies: [
  .package(path: "../node_modules/expo-modules-macros")
],
targets: [
  .target(
    name: "ExpoModulesCore",
    dependencies: [.product(name: "ExpoModulesMacrosPlugin", package: "expo-modules-macros")]
  )
]
```

SwiftPM then builds the plugin from source for the host (the macros, without the scanner CLI) and loads it into every target that depends on that target, with no `-load-plugin-executable` flag and no unsafe flags. When the resolved swift-syntax version is a release, SwiftPM and Xcode can use their prebuilt swift-syntax for it, so only the sources of this package compile.

On Windows and Linux, the compiler loads `ExpoModulesMacros.exe` from `@expo/modules-macros-win32-<arch>` or `ExpoModulesMacros` from `@expo/modules-macros-linux-<arch>` with the same flag. `getScannerBinaryPath()` in the TypeScript wrapper returns the binary for the current platform and architecture. On Windows and Linux it falls back to the local `pnpm run build` output in `platforms/<platform>-<arch>` when the platform package isn't installed, for example in this repository.

The module and type names in `#externalMacro` must stay in sync with `ProvidedMacro.all` in `apple/Sources/ExpoModulesMacrosCore/ProvidedMacros.swift`.

# Development

Requires a toolchain with Swift 6.2 or newer: on macOS 13 or newer that means Xcode 26 or newer, and on Windows and Linux the Swift toolchain from swift.org (CI uses 6.4).

```sh
swift build
swift test
```

The scripts and the TypeScript wrapper use [pnpm](https://pnpm.io), at the version in `packageManager` in `package.json`. Run `pnpm install` to install the TypeScript dependencies, `pnpm run typecheck` to check the wrapper, `pnpm test` to build and run the Node tests, and `pnpm run check` to run the full local validation suite (portability lint, formatting lint, Swift build and tests, macro compile check on macOS, TypeScript checks and tests, and `check-scan.js` against the debug binary).

The Swift sources are formatted with [swift-format](https://github.com/swiftlang/swift-format), using the same configuration (`.swift-format`) as the `expo/expo` repository. `pnpm run swift:format` formats the `.swift` files that Git tracks or doesn't ignore in place, and `pnpm run swift:lint` checks them without changes, as CI does.

The scripts run the `swift-format` on `PATH`, or on macOS the one in the selected Xcode when there is none on `PATH`, and warn when its version differs from CI's pinned `SWIFT_FORMAT_VERSION` (`604.0.0`). To get the version that CI uses, build it from source:

```sh
git clone --depth 1 --branch 604.0.0 https://github.com/swiftlang/swift-format.git /tmp/swift-format
(cd /tmp/swift-format && swift build -c release --product swift-format)
mkdir -p ~/.local/bin
cp "$(cd /tmp/swift-format && swift build -c release --show-bin-path)/swift-format" ~/.local/bin/
```

Then add `~/.local/bin` to `PATH`.

`pnpm run build` runs `scripts/build.js`, which builds the release binary, the `ExpoModulesMacrosTool` executable, with SwiftPM's native build system.

- On macOS, it builds for arm64 and x86_64, merges the slices into `apple/ExpoModulesMacros` with `lipo`, strips it, and verifies both slices are present. SwiftPM only builds macro tools for the host architecture, so the x86_64 slice is produced by running the toolchain under Rosetta; the script installs Rosetta if it is missing. Pass `--require-universal` (as CI and Publish do) to fail immediately when either architecture cannot be built; without it, local builds warn and fall back to the available architecture.
- On Windows, it builds for the host architecture only, with the Swift runtime linked in statically and without debug info, and writes `platforms/win32-<arch>/ExpoModulesMacros.exe` (`x64` or `arm64`, as Node's `process.arch` names them), the file that the package for that architecture publishes. It strips the executable with `llvm-strip` from the Swift toolchain and checks the architecture in its header.
- On Linux, it also builds for the host architecture only, with the Swift runtime linked in statically, and writes `platforms/linux-<arch>/ExpoModulesMacros`. It strips the executable with `strip` and checks the architecture in its ELF header. The executable needs the glibc version of the machine it's built on or a newer one, so CI and the Publish workflow build it in the `swift:6.4.0-rhel-ubi9` image (Red Hat UBI 9, glibc 2.34).

The macOS binary is committed to the repository. The Windows and Linux binaries aren't: the Publish workflow builds them and puts them into the packages in `platforms/`.

# Releasing

The **Publish** workflow is manual (`workflow_dispatch`) and takes a release type. It bumps the version, builds the universal binary, and publishes to npm through OIDC trusted publishing. The commit, tag and GitHub release are created only after the publish succeeds, so a failed build leaves the branch untouched.

Windows and Linux jobs (x64 and arm64 for each) build their binaries first. Verify jobs then install each binary from its packed package, check plugin-server (`< /dev/null` or `< NUL`) and `--help` execution, and scan through the TypeScript wrapper with `scripts/check-scan.js`, on Windows runners without Swift and, for Linux, in the Ubuntu 22.04, Debian 12 and Amazon Linux 2023 images. The publish job builds the macOS binary with `--require-universal` and checks both universal slices, plugin-server and `--help` execution, and `scripts/check-scan.js`, so a failed check stops the release before anything is published. After the version bump, `scripts/set-platform-versions.js` gives the packages in `platforms/` the same version and lists them in this package's `optionalDependencies` with that exact version. The workflow publishes the four platform packages before `expo-modules-macros`, so this package is never on npm without them. Each package needs trusted publishing configured on npmjs.com for the Publish workflow.

Prerelease versions (`prepatch`, `preminor`, `premajor`, `prerelease`) are published with the `next` dist-tag, and the others with `latest`. With **Dry run** checked, the workflow builds everything and runs `npm publish --dry-run` for the five packages, but doesn't publish, commit, tag or create a release. Use it to check a change to the workflow.

# Contributing

Contributions are very welcome! Please refer to the guidelines described in the [contributing guide](https://github.com/expo/expo#contributing).
