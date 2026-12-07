// `@ExpoView` views that `check-compile.js` compiles in each configuration, with the props of `Props.swift`, and
// that `main.swift` checks at run time.

import Combine
import Core
import SwiftUI
import Synchronization

// A UIKit view. Its `didUpdateProps(_:)` names the diff through the props type, and it must still match the
// `AnyNativeUIKitView` requirement, so core calls it in place of the default that does nothing.
@ExpoView<PublicProps>
public final class CardView: ExpoNativeView {
  public private(set) var titles: [String] = []

  public func didUpdateProps(_ diff: PublicProps.Diff) {
    titles.append(props.title)
  }
}

@ExpoView<PublicProps>("FancyCard")
final class NamedCardView: ExpoNativeView {}

// A SwiftUI view. A parent view can call `hasAppContext()` outside of `body`, where only the stored
// `appContext` has the app context.
@ExpoView<PublicProps>
public struct SliderView: View {
  @State private var isEditing = false

  public var body: some View {
    VStack {
      Toggle(props.title, isOn: $isEditing)
      children
    }
  }

  public func hasAppContext() -> Bool {
    return appContext != nil
  }
}

// A SwiftUI view with an initializer that a SwiftUI preview calls. It's a separate overload of the initializer
// that the macro adds, so both compile, and a call without the app context uses it.
@ExpoView<PublicProps>("Labeled")
struct LabeledView: View {
  private(set) var isPreview = false

  init(props: PublicProps, children: ExpoSwiftUI.Children) {
    self.init(props: props, children: children, appContext: nil)
    isPreview = true
  }

  var body: some View {
    Text(props.title)
  }
}

// Separate-extension `AnyNativeUIKitView` conformance with `Core.PropsDiff<Props>` witness spelling.
@ExpoView<PublicProps>
public final class SeparateExtensionCardView: ExpoNativeView {
  public func didUpdateProps(_ diff: PropsDiff<Props>) {}
}

extension SeparateExtensionCardView: AnyNativeUIKitView {}

// A SwiftUI view using `View & Sendable` composition and declaring a non-colliding `static let props`.
@ExpoView<PublicProps>
public struct ComposedSliderView: View & Sendable {
  public static let props = "meta"

  public var body: some View {
    Text(props.title)
  }
}

// A UIKit view with `@JS` functions. Each one binds as an async function that calls it on the main actor, so the
// types of its arguments and result are `Sendable`.
@ExpoView<PublicProps>
public final class PlayerView: ExpoNativeView {
  public private(set) var seeks: [Double] = []
  private let volumeStore = Mutex(1.0)

  // A stored property, which JavaScript reads and writes synchronously on the JavaScript thread, and the view on the
  // main actor. `@ExpoView` keeps its value in a mutex.
  @JS public nonisolated var position = 0.0

  // An implicitly unwrapped optional, which the mutex keeps as an optional.
  @JS public nonisolated var label: String! = "Player"

  // A computed property. `@ExpoView` isolates it to `@JavaScriptActor`.
  @JS("volume") public var volumeLevel: Double {
    get { volumeStore.withLock { $0 } }
    set { volumeStore.withLock { $0 = newValue } }
  }

  // A stored property isolated to `@JavaScriptActor`: only JavaScript uses it, so it needs no lock.
  @JS @JavaScriptActor public var title = "Player"

  // A `nonisolated` property, which native code can also read on any thread.
  @JS public nonisolated let kind = "player"

  public func didSeek(to time: Double) {
    position = time
  }

  @JS public func play() {}

  @JS("seekTo")
  public func seek(to time: Double, animated: Bool = false) async throws -> Bool {
    seeks.append(time)
    return animated
  }

  @JS public func load(_ options: OptionalDefaultsRecord?) -> OptionalDefaultsRecord {
    return options ?? OptionalDefaultsRecord()
  }

  @JS public func observe(_ onChange: @escaping @Sendable (Int) -> Void) {
    onChange(seeks.count)
  }

  @JS public func abort() -> Never {
    fatalError("unreachable")
  }

  // A `nonisolated` function, which JavaScript calls synchronously on the JavaScript thread. It can use the state of
  // the view that is safe there, such as the mutex of `position`.
  @JS public nonisolated func currentPosition() -> Double {
    return position
  }

  // A function isolated to `@JavaScriptActor`, which JavaScript calls synchronously on the JavaScript thread too. It
  // can use the state that only JavaScript uses, take a JavaScript value and the runtime, and take a closure that isn't
  // `@Sendable`.
  @JS @JavaScriptActor
  public func describe(_ value: JavaScriptValue, _ onDone: (String) -> Void, in runtime: borrowing JavaScriptRuntime)
    -> String
  {
    onDone(title)
    return title
  }

  // A `nonisolated async` function, which returns a promise. The binding calls it from the JavaScript thread, without a
  // hop to the main actor.
  @JS public nonisolated func waitForPosition() async -> Double {
    return position
  }
}

// A stateful SwiftUI view using `@ExpoView<Props, State>` with a `@ViewState` subclass of `ViewState<Props>`.
@ViewState
public final class TextFieldState: ViewState<PublicProps> {
  @Published public var isFocused = false

  @JS public nonisolated var draft = ""

  @JS @JavaScriptActor public var note = ""

  @JS public func focus() {
    isFocused = true
  }

  @JS public func currentTitle() -> String {
    return props.title
  }

  @JS public nonisolated func stateKind() -> String {
    return "text-field"
  }

  @JS public nonisolated func waitForDraft() async -> String {
    return draft
  }
}

@ExpoView<PublicProps, TextFieldState>
public struct StatefulFieldView: View {
  @State private var localDraft = ""

  public var body: some View {
    VStack {
      Text(state.isFocused ? "Focused: \(props.title)\(localDraft)" : props.title)
      children
    }
  }
}
