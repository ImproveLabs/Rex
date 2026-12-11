// Decodes and resets the props of `Props.swift` through the generic code in `Core.swift`, compares
// each reset prop with its value in `Self()`, and dispatches the bound events. Then checks the views of
// `Views.swift` and the JavaScript class chain of the shared objects of `SharedObjects.swift`. Exits with a
// nonzero status when a check fails.

import Core
import Darwin

@JavaScriptActor
func check() throws -> [String] {
  var failures: [String] = []
  func expect<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
    if actual != expected {
      failures.append("\(label): \(actual) isn't \(expected)")
    }
  }

  let decoded = try decoding(PublicProps(), [(.title, 2), (.count, 3), (.ratio, 0.5)])
  expect(decoded.props.title, "2.0", "PublicProps.title decoded")
  expect(decoded.props.count, 3, "PublicProps.count decoded")
  expect(decoded.props.ratio, 0.5, "PublicProps.ratio decoded")
  expect(decoded.changed, PublicProps.allProps.rawValue, "PublicProps changed props")
  let reset = try decoding(decoded.props, PublicProps.PropName.allCases.map { ($0, nil) }).props
  expect(reset.title, "", "PublicProps.title reset")
  expect(reset.count, 1, "PublicProps.count reset")
  expect(reset.ratio, nil, "PublicProps.ratio reset")

  let fresh = InitialValueProps()
  var changed = fresh
  changed.title = "changed"
  changed.name = "changed"
  changed.source = "changed"
  changed.line = 0
  changed.weights = []
  changed.level = 0
  changed.maybe = 1
  let initialValues = try decoding(changed, InitialValueProps.PropName.allCases.map { ($0, nil) }).props
  expect(initialValues.title, fresh.title, "InitialValueProps.title reset")
  expect(initialValues.name, fresh.name, "InitialValueProps.name reset")
  expect(initialValues.source, fresh.source, "InitialValueProps.source reset")
  expect(initialValues.line, fresh.line, "InitialValueProps.line reset")
  expect(initialValues.weights, fresh.weights, "InitialValueProps.weights reset")
  expect(initialValues.level, fresh.level, "InitialValueProps.level reset")
  expect(initialValues.levelChanges, 2, "InitialValueProps.level observer")
  expect(initialValues.maybe, nil, "InitialValueProps.maybe reset")

  let freeForm = try decoding(FreeFormProps(), FreeFormProps.PropName.allCases.map { ($0, 2) })
  expect(freeForm.props.extraProps?["value"] as? Double, 2, "FreeFormProps.extraProps decoded")
  expect(freeForm.props.modifiers?.first?["value"] as? Double, 2, "FreeFormProps.modifiers decoded")
  expect(freeForm.props.items.first as? Double, 2, "FreeFormProps.items decoded")
  expect(freeForm.props.payload as? Double, 2, "FreeFormProps.payload decoded")
  expect(freeForm.props.options["value"] as? Double, 2, "FreeFormProps.options decoded")
  expect(freeForm.props.maybe as? Double, 2, "FreeFormProps.maybe decoded")
  expect(freeForm.changed, FreeFormProps.allProps.rawValue, "FreeFormProps changed props")
  let freeFormReset = try decoding(freeForm.props, FreeFormProps.PropName.allCases.map { ($0, nil) }).props
  expect(freeFormReset.extraProps == nil, true, "FreeFormProps.extraProps reset")
  expect(freeFormReset.modifiers == nil, true, "FreeFormProps.modifiers reset")
  expect(freeFormReset.items.isEmpty, true, "FreeFormProps.items reset")
  expect(freeFormReset.payload as? Int, 0, "FreeFormProps.payload reset")
  expect(freeFormReset.options as? [String: String], ["key": "default"], "FreeFormProps.options reset")
  expect(freeFormReset.maybe == nil, true, "FreeFormProps.maybe reset")

  var nested = Screen.NestedProps()
  nested.gap = 0
  expect(try decoding(nested, [(.gap, nil)]).props.gap, 8, "Screen.NestedProps.gap reset")

  var authorInit = AuthorInitProps()
  authorInit.title = "changed"
  expect(try decoding(authorInit, [(.title, nil)]).props.title, "set by init()", "AuthorInitProps.title reset")

  var computed = ComputedProps()
  computed.storage = 100
  expect(try decoding(computed, [(.doubled, nil)]).props.storage, 4, "ComputedProps.doubled reset")
  expect(try decoding(computed, [(.halved, nil)]).props.storage, 4, "ComputedProps.halved reset")

  let dispatcher = ViewEventDispatcher()
  let boundEvents = bindingEvents(of: EventsOnlyProps.self, to: dispatcher)
  boundEvents.onTap()
  boundEvents.onValueChange(3)
  // Without events, the props keep the default of `AnyViewProps`, which binds nothing.
  _ = bindingEvents(of: PublicProps.self, to: dispatcher)
  expect(dispatcher.events, ["onTap", "onValueChange: 3"], "EventsOnlyProps dispatched events")

  let kindsDispatcher = ViewEventDispatcher()
  let kinds = bindingEvents(of: EventKindsProps.self, to: kindsDispatcher)
  kinds.onSendable(1)
  try kinds.onThrows(2)
  kinds.onNonSendable(NonSendablePayload())
  kinds._events(4)
  kinds.`default`()
  expect(kindsDispatcher.events.count, 5, "EventKindsProps dispatched events")
  expect(Array(kindsDispatcher.events.suffix(2)), ["_events: 4", "default"], "EventKindsProps event names")

  expect(propNames(of: PublicProps.self), ["title", "count", "ratio"], "PublicProps names")
  expect(propNames(of: EventsOnlyProps.self), ["onTap", "onValueChange"], "EventsOnlyProps names")

  failures += try checkExtendingProps()
  return failures
}

// Decodes, resets and binds the props that extend other props, through the generic code in `Core.swift`. The own
// props take the low bits, and the props of `base` the bits above them.
@JavaScriptActor
func checkExtendingProps() throws -> [String] {
  var failures: [String] = []
  func expect<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
    if actual != expected {
      failures.append("\(label): \(actual) isn't \(expected)")
    }
  }

  let extending = try decoding(ExtendingProps(), [(.label, 2), (.base(.count), 3), (.base(.title), 4)])
  expect(extending.props.label, "2.0", "ExtendingProps.label decoded")
  expect(extending.props.base.count, 3, "ExtendingProps.base.count decoded")
  expect(extending.props.base.title, "4.0", "ExtendingProps.base.title decoded")
  expect(extending.changed, 0b0111, "ExtendingProps changed props")
  expect(ExtendingProps.allProps.rawValue, 0b1111, "ExtendingProps.allProps")
  expect(ExtendingProps.PropSet.base(.ratio).rawValue, 0b1000, "ExtendingProps.PropSet.base(.ratio)")
  let extendingReset = try decoding(extending.props, [(.label, nil), (.base(.count), nil), (.base(.title), nil)])
  expect(extendingReset.props.label, "label", "ExtendingProps.label reset")
  expect(extendingReset.props.base.count, 1, "ExtendingProps.base.count reset")
  expect(extendingReset.props.base.title, "", "ExtendingProps.base.title reset")
  expect(ExtendingProps.PropName(rawValue: "count"), .base(.count), "ExtendingProps.PropName(rawValue:) of a base prop")
  expect(ExtendingProps.PropName(rawValue: "label"), .label, "ExtendingProps.PropName(rawValue:) of an own prop")
  expect(ExtendingProps.PropName(rawValue: "onSelect"), nil, "ExtendingProps.PropName(rawValue:) of an event")
  expect(
    propNames(of: ExtendingProps.self),
    ["label", "title", "count", "ratio", "onSelect"],
    "ExtendingProps names"
  )

  let chained = try decoding(ChainedProps(), [(.base(.base(.count)), 7), (.level, 4)])
  expect(chained.props.base.base.count, 7, "ChainedProps.base.base.count decoded")
  expect(chained.props.level, 4, "ChainedProps.level decoded")
  expect(chained.changed, 0b01001, "ChainedProps changed props")
  expect(ChainedProps.allProps.rawValue, 0b11111, "ChainedProps.allProps")
  expect(try decoding(chained.props, [(.base(.base(.count)), nil)]).props.base.base.count, 1, "ChainedProps reset")
  expect(
    propNames(of: ChainedProps.self),
    ["level", "label", "title", "count", "ratio", "onSelect"],
    "ChainedProps names"
  )
  let chainedDispatcher = ViewEventDispatcher()
  bindingEvents(of: ChainedProps.self, to: chainedDispatcher).base.onSelect(2)
  expect(chainedDispatcher.events, ["onSelect: 2"], "ChainedProps dispatched events")

  expect(ExtendingEventsOnlyProps.allProps.rawValue, 0, "ExtendingEventsOnlyProps.allProps")
  expect(
    propNames(of: ExtendingEventsOnlyProps.self),
    ["onClose", "onTap", "onValueChange"],
    "ExtendingEventsOnlyProps names"
  )
  let eventsDispatcher = ViewEventDispatcher()
  let events = bindingEvents(of: ExtendingEventsOnlyProps.self, to: eventsDispatcher)
  events.onClose()
  events.base.onTap()
  events.base.onValueChange(3)
  expect(
    eventsDispatcher.events,
    ["onClose", "onTap", "onValueChange: 3"],
    "ExtendingEventsOnlyProps dispatched events"
  )

  var stepper = StepperProps()
  stepper.value = 0
  let stepperDecoded = try decoding(stepper, [(.value, nil), (.base(.modifiers), 2), (.base(.testID), 1)])
  expect(stepperDecoded.props.value, 5, "StepperProps.value reset to its value in init()")
  expect(stepperDecoded.props.base.modifiers?.first?["value"] as? Double, 2, "StepperProps.base.modifiers decoded")
  expect(stepperDecoded.props.base.testID, "1.0", "StepperProps.base.testID decoded")
  let stepperReset = try decoding(stepperDecoded.props, [(.base(.modifiers), nil), (.base(.testID), nil)]).props
  expect(stepperReset.base.modifiers == nil, true, "StepperProps.base.modifiers reset")
  expect(stepperReset.base.testID, nil, "StepperProps.base.testID reset")
  expect(
    propNames(of: StepperProps.self),
    ["value", "modifiers", "testID", "onValueChange", "onGlobalEvent"],
    "StepperProps names"
  )
  let stepperDispatcher = ViewEventDispatcher()
  let stepperEvents = bindingEvents(of: StepperProps.self, to: stepperDispatcher)
  stepperEvents.onValueChange(1)
  stepperEvents.base.onGlobalEvent(2)
  expect(stepperDispatcher.events, ["onValueChange: 1", "onGlobalEvent: 2"], "StepperProps dispatched events")

  var nested = ExtendingNestedProps()
  nested.base.gap = 0
  expect(try decoding(nested, [(.base(.gap), nil)]).props.base.gap, 8, "ExtendingNestedProps.base.gap reset")

  expect(
    propNames(of: ShadowingValueProps.self),
    ["title", "count", "ratio"],
    "ShadowingValueProps names deduplicated"
  )
  expect(
    ShadowingValueProps.allProps.contains(.base(.title)),
    false,
    "ShadowingValueProps.allProps excludes shadowed base prop"
  )
  expect(
    ShadowingValueProps.allProps.contains(.base(.count)),
    true,
    "ShadowingValueProps.allProps keeps unshadowed base prop"
  )
  expect(
    propNames(of: ShadowingEventProps.self),
    ["onTap", "onValueChange"],
    "ShadowingEventProps events deduplicated"
  )
  expect(
    propNames(of: SetShadowingValueProps.self),
    ["Set", "title", "count", "ratio"],
    "SetShadowingValueProps names"
  )
  expect(
    propNames(of: SetShadowingEventProps.self),
    ["Set", "onTap", "onValueChange"],
    "SetShadowingEventProps events"
  )
  return failures
}

// Applies props to the views of `Views.swift` and creates them through the generic code in `Core.swift`, checks
// the app context that they keep, and their names.
@MainActor
func checkViews() -> [String] {
  var failures: [String] = []
  func expect<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
    if actual != expected {
      failures.append("\(label): \(actual) isn't \(expected)")
    }
  }

  let card = CardView()
  var cardProps = PublicProps()
  cardProps.title = "Card"
  applying(cardProps, to: card)
  expect(card.titles, ["Card"], "CardView.didUpdateProps")
  expect(jsName(of: CardView.self), "CardView", "CardView name")
  expect(jsName(of: NamedCardView.self), "FancyCard", "NamedCardView name")

  let preview = SliderView(props: PublicProps(), children: ExpoSwiftUI.Children())
  expect(preview.appContext == nil, true, "SliderView.appContext in a preview")
  expect(preview.hasAppContext(), false, "SliderView.hasAppContext() in a preview")

  var appContext: AppContext? = AppContext()
  let slider = makingView(SliderView.self, props: PublicProps(), appContext: appContext)
  expect(slider.appContext === appContext, true, "SliderView.appContext")
  expect(slider.hasAppContext(), true, "SliderView.hasAppContext()")
  // The view keeps a weak reference, so it doesn't keep the app context alive.
  appContext = nil
  expect(slider.appContext == nil, true, "SliderView.appContext after release")
  expect(ObjectIdentifier(SliderView.Props.self), ObjectIdentifier(PublicProps.self), "SliderView.Props")
  expect(jsName(of: SliderView.self), "SliderView", "SliderView name")

  let labeledContext = AppContext()
  expect(LabeledView(props: PublicProps(), children: ExpoSwiftUI.Children()).isPreview, true, "LabeledView preview")
  let labeled = makingView(LabeledView.self, props: PublicProps(), appContext: labeledContext)
  expect(labeled.isPreview, false, "LabeledView.isPreview")
  expect(labeled.appContext === labeledContext, true, "LabeledView.appContext")
  expect(jsName(of: LabeledView.self), "Labeled", "LabeledView name")

  let fieldState = TextFieldState()
  let stateful = makingStatefulView(
    StatefulFieldView.self,
    props: PublicProps(),
    state: fieldState,
    appContext: labeledContext
  )
  expect(stateful.state === fieldState, true, "StatefulFieldView.state")
  expect(stateful.appContext === labeledContext, true, "StatefulFieldView.appContext")
  expect(jsName(of: StatefulFieldView.self), "StatefulFieldView", "StatefulFieldView name")
  return failures
}

// Checks the functions that `@ExpoView` binds for the views of `Views.swift`.
func checkViewFunctions() async throws -> [String] {
  var failures: [String] = []
  func expect<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
    if actual != expected {
      failures.append("\(label): \(actual) isn't \(expected)")
    }
  }

  expect(PlayerView._hasJSMembers, true, "PlayerView._hasJSMembers")
  expect(CardView._hasJSMembers, false, "CardView._hasJSMembers")
  let boundFunctions = try await JavaScriptRuntime().execute {
    let runtime = JavaScriptRuntime()
    let object = runtime.createObject()
    try PlayerView._decorateView(prototype: object, in: runtime)
    return object.storage.boundFunctions
  }
  expect(
    boundFunctions,
    ["play", "seekTo", "load", "observe", "abort", "currentPosition", "describe", "waitForPosition"],
    "PlayerView boundFunctions"
  )
  let definedProperties = try await JavaScriptRuntime().execute {
    let runtime = JavaScriptRuntime()
    let object = runtime.createObject()
    try PlayerView._decorateView(prototype: object, in: runtime)
    return object.storage.definedProperties
  }
  expect(definedProperties, ["position", "label", "volume", "title", "kind"], "PlayerView definedProperties")

  expect(StatefulFieldView._hasJSMembers, true, "StatefulFieldView._hasJSMembers")
  expect(SliderView._hasJSMembers, false, "SliderView._hasJSMembers")
  let (statefulFunctions, statefulProperties) = try await JavaScriptRuntime().execute {
    let runtime = JavaScriptRuntime()
    let object = runtime.createObject()
    try StatefulFieldView._decorateView(prototype: object, in: runtime)
    return (object.storage.boundFunctions, object.storage.definedProperties)
  }
  expect(statefulFunctions, ["focus", "currentTitle", "stateKind", "waitForDraft"], "StatefulFieldView boundFunctions")
  expect(statefulProperties, ["draft", "note"], "StatefulFieldView definedProperties")
  return failures
}

// Checks a `nonisolated` stored property of `Views.swift`, which `@ExpoView` and `@ViewState` keep in a mutex:
// its initial value, and the value that the view or view state sets on the main actor.
@MainActor
func checkMutexStoredProperty() -> [String] {
  var failures: [String] = []
  func expect<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
    if actual != expected {
      failures.append("\(label): \(actual) isn't \(expected)")
    }
  }

  let player = PlayerView()
  expect(player.position, 0, "PlayerView.position")
  player.didSeek(to: 42)
  expect(player.position, 42, "PlayerView.position after didSeek(to:)")
  expect(player.label, "Player", "PlayerView.label")

  let fieldState = TextFieldState()
  expect(fieldState.draft, "", "TextFieldState.draft")
  fieldState.draft = "hello"
  expect(fieldState.draft, "hello", "TextFieldState.draft after mutation")
  return failures
}

// Checks the places of the shared objects of `SharedObjects.swift` in the JavaScript class chain.
func checkSharedObjects() -> [String] {
  var failures: [String] = []
  func expect(_ actual: (any AnyJavaScriptClass.Type)?, _ expected: (any AnyJavaScriptClass.Type)?, _ label: String) {
    if actual != expected {
      failures.append("\(label): \(String(describing: actual)) isn't \(String(describing: expected))")
    }
  }

  expect(ChainRoot._jsClassType, ChainRoot.self, "ChainRoot._jsClassType")
  expect(ChainRoot._jsSuperclassType, nil, "ChainRoot._jsSuperclassType")
  expect(ChainMiddle._jsClassType, ChainRoot.self, "ChainMiddle._jsClassType")
  expect(ChainLeaf._jsClassType, ChainLeaf.self, "ChainLeaf._jsClassType")
  expect(ChainLeaf._jsSuperclassType, ChainRoot.self, "ChainLeaf._jsSuperclassType")
  expect(GenericBox<Int>._jsClassType, GenericBox<Int>.self, "GenericBox<Int>._jsClassType")
  expect(GenericBox<String>._jsClassType, GenericBox<String>.self, "GenericBox<String>._jsClassType")
  expect(IntBox._jsSuperclassType, GenericBox<Int>.self, "IntBox._jsSuperclassType")
  expect(NumberRef._jsClassType, NumberRef.self, "NumberRef._jsClassType")
  expect(NumberRef._jsSuperclassType, nil, "NumberRef._jsSuperclassType")
  expect(Namespace.Nested._jsClassType, Namespace.Nested.self, "Namespace.Nested._jsClassType")
  expect(MainActorSharedObject._jsClassType, MainActorSharedObject.self, "MainActorSharedObject._jsClassType")
  expect(MainActorSharedObject._jsSuperclassType, ChainRoot.self, "MainActorSharedObject._jsSuperclassType")
  expect(MixedIsolationObject._jsClassType, MixedIsolationObject.self, "MixedIsolationObject._jsClassType")
  expect(MixedIsolationObject._jsSuperclassType, nil, "MixedIsolationObject._jsSuperclassType")
  expect(ConstructorPropsObject._jsClassType, ConstructorPropsObject.self, "ConstructorPropsObject._jsClassType")
  return failures
}

// Checks the places of the classes of `JSClasses.swift` in the JavaScript class chain, also through
// `AnyJavaScriptClass`, as core reads them.
func checkJSClasses() -> [String] {
  var failures: [String] = []
  func expect(_ actual: (any AnyJavaScriptClass.Type)?, _ expected: (any AnyJavaScriptClass.Type)?, _ label: String) {
    if actual != expected {
      failures.append("\(label): \(String(describing: actual)) isn't \(String(describing: expected))")
    }
  }

  expect(ClassRoot._jsClassType, ClassRoot.self, "ClassRoot._jsClassType")
  expect(ClassRoot._jsSuperclassType, nil, "ClassRoot._jsSuperclassType")
  expect(ClassMiddle._jsClassType, ClassRoot.self, "ClassMiddle._jsClassType")
  expect(ClassLeaf._jsClassType, ClassLeaf.self, "ClassLeaf._jsClassType")
  expect(ClassLeaf._jsSuperclassType, ClassRoot.self, "ClassLeaf._jsSuperclassType")
  expect(GenericRoot<Int>._jsClassType, GenericRoot<Int>.self, "GenericRoot<Int>._jsClassType")
  expect(IntRoot._jsSuperclassType, GenericRoot<Int>.self, "IntRoot._jsSuperclassType")
  expect(DeclaredRoot._jsSuperclassType, nil, "DeclaredRoot._jsSuperclassType")
  expect(ClassNamespace.Nested._jsClassType, ClassNamespace.Nested.self, "ClassNamespace.Nested._jsClassType")
  expect(Counter._jsSuperclassType, nil, "Counter._jsSuperclassType")
  expect(StepCounter._jsSuperclassType, Counter.self, "StepCounter._jsSuperclassType")
  expect(MainActorStepCounter._jsSuperclassType, ClassRoot.self, "MainActorStepCounter._jsSuperclassType")
  expect(FinalCounter._jsClassType, FinalCounter.self, "FinalCounter._jsClassType")

  let leaf: any AnyJavaScriptClass.Type = ClassLeaf.self
  expect(leaf._jsSuperclassType, ClassRoot.self, "ClassLeaf._jsSuperclassType through AnyJavaScriptClass")
  if leaf._jsName != "ClassLeaf" {
    failures.append("ClassLeaf._jsName through AnyJavaScriptClass: \(leaf._jsName)")
  }
  return failures
}

// Checks `@Record` construction, decoding (including optional defaults vs explicit `null`, required
// fields, free-form `Any`, generic records, and class records with tuples), encoding, and dictionary
// conversion.
@JavaScriptActor
func checkRecords() throws -> [String] {
  var failures: [String] = []
  func expect<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
    if actual != expected {
      failures.append("\(label): \(actual) isn't \(expected)")
    }
  }

  let runtime = JavaScriptRuntime()
  let appContext = AppContext(runtime: runtime)

  let defaults = OptionalDefaultsRecord()
  expect(defaults.limit, 5, "OptionalDefaultsRecord().limit")
  expect(defaults.note, nil, "OptionalDefaultsRecord().note")
  expect(defaults.tag, nil, "OptionalDefaultsRecord().tag")
  expect(defaults.retries, 1, "OptionalDefaultsRecord().retries")

  let omitted = try decodeValue(OptionalDefaultsRecord.self, from: .object(JSObjectStorage()), in: runtime)
  expect(omitted.limit, 5, "OptionalDefaultsRecord omitted limit uses declared default")
  expect(omitted.note, nil, "OptionalDefaultsRecord omitted note")
  expect(omitted.tag, nil, "OptionalDefaultsRecord omitted tag")
  expect(omitted.retries, 1, "OptionalDefaultsRecord omitted retries")

  let explicitNull = try decodeValue(
    OptionalDefaultsRecord.self,
    from: .object(JSObjectStorage(["limit": .null])),
    in: runtime
  )
  expect(explicitNull.limit, nil, "OptionalDefaultsRecord explicit null limit decodes to nil")

  let explicitValues = try decodeValue(
    OptionalDefaultsRecord.self,
    from: .object(
      JSObjectStorage(["limit": .number(9), "note": .string("hi"), "tag": .string("t"), "retries": .number(3)])
    ),
    in: runtime
  )
  expect(explicitValues.limit, 9, "OptionalDefaultsRecord explicit limit")
  expect(explicitValues.note, "hi", "OptionalDefaultsRecord explicit note")
  expect(explicitValues.tag, "t", "OptionalDefaultsRecord explicit tag")
  expect(explicitValues.retries, 3, "OptionalDefaultsRecord explicit retries")

  let request = RequestRecord(path: "/items", default: true, `inout`: 4, options: explicitValues)
  let requestRoundTrip = try roundTrip(request, in: runtime)
  expect(requestRoundTrip.path, "/items", "RequestRecord.path roundTrip")
  expect(requestRoundTrip.`default`, true, "RequestRecord.default roundTrip")
  expect(requestRoundTrip.`inout`, 4, "RequestRecord.inout roundTrip")
  expect(requestRoundTrip.options.limit, 9, "RequestRecord.options.limit roundTrip")
  expect(request.toDictionary()["path"] as? String, "/items", "RequestRecord.toDictionary path")
  expect(request.toDictionary()["default"] as? Bool, true, "RequestRecord.toDictionary default")
  expect(request.toDictionary()["inout"] as? Int, 4, "RequestRecord.toDictionary inout")

  do {
    _ = try decodeValue(RequestRecord.self, from: .object(JSObjectStorage()), in: runtime)
    failures.append("RequestRecord missing required property should throw")
  } catch let error as RecordPropertyRequiredException {
    expect(error.key, "path", "RecordPropertyRequiredException.key")
  }

  do {
    _ = try RequestRecord.from(dictionary: ["path": "/x"], appContext: appContext)
    failures.append("RequestRecord.from(dictionary:) should throw")
  } catch is RecordDictionaryConversionException {
    // Expected.
  }

  let freeForm = FreeFormRecord(
    payload: "hello",
    items: [1.0, "two"],
    metadata: ["ok": true],
    nested: [["n": 4.0]]
  )
  let freeFormRoundTrip = try roundTrip(freeForm, in: runtime)
  expect(freeFormRoundTrip.payload as? String, "hello", "FreeFormRecord.payload roundTrip")
  expect(freeFormRoundTrip.items.count, 2, "FreeFormRecord.items roundTrip")
  expect(freeFormRoundTrip.metadata?["ok"] as? Bool, true, "FreeFormRecord.metadata roundTrip")
  expect(freeFormRoundTrip.nested?.first?["n"] as? Double, 4.0, "FreeFormRecord.nested roundTrip")

  let box = try roundTrip(BoxRecord(value: 42, label: "answer"), in: runtime)
  expect(box.value, 42, "BoxRecord.value roundTrip")
  expect(box.label, "answer", "BoxRecord.label roundTrip")

  let classRecord = try roundTrip(ClassRecord(title: "window", range: (start: 2, end: 8)), in: runtime)
  expect(classRecord.title, "window", "ClassRecord.title roundTrip")
  expect(classRecord.range.start, 2, "ClassRecord.range.start roundTrip")
  expect(classRecord.range.end, 8, "ClassRecord.range.end roundTrip")

  let shadowedDefaults = try decodeValue(
    ShadowingDefaultsRecord.self,
    from: .object(JSObjectStorage(["a": .number(5)])),
    in: runtime
  )
  expect(shadowedDefaults.a, 5, "ShadowingDefaultsRecord explicit a")
  expect(shadowedDefaults.b, "obj", "ShadowingDefaultsRecord default b isn't shadowed by object")
  expect(shadowedDefaults.c, "rt", "ShadowingDefaultsRecord default c isn't shadowed by runtime")
  expect(shadowedDefaults.d, 99, "ShadowingDefaultsRecord default d isn't shadowed by field0")

  let separateRecord = try roundTrip(
    SeparateExtensionRecord(name: "ok", OptionalDefaultsRecord: OptionalDefaultsRecord()),
    in: runtime
  )
  expect(separateRecord.name, "ok", "SeparateExtensionRecord.name roundTrip")

  let baseOpt = OptionalDefaultsRecord(limit: 3, tag: "t", retries: 1)
  let shadowedComplex = try roundTrip(
    ShadowedComplexRecord(
      OptionalDefaultsRecord: baseOpt,
      segment: (baseOpt, baseOpt),
      nested: ((baseOpt, baseOpt), baseOpt),
      String: "s",
      freeFormNested: [["k": 1.0]],
      extra: .text("hi"),
      default: 7
    ),
    in: runtime
  )
  expect(shadowedComplex.String, "s", "ShadowedComplexRecord.String roundTrip")
  expect(shadowedComplex.nested.1.limit, 3, "ShadowedComplexRecord.nested roundTrip")
  expect(shadowedComplex.`default`, 7, "ShadowedComplexRecord.default roundTrip")

  let shadowedComplexOmittedDefault = try decodeValue(
    ShadowedComplexRecord.self,
    from: .object(
      JSObjectStorage([
        "OptionalDefaultsRecord": .object(JSObjectStorage([:])),
        "segment": .array([.object(JSObjectStorage([:])), .object(JSObjectStorage([:]))]),
        "nested": .array([
          .array([.object(JSObjectStorage([:])), .object(JSObjectStorage([:]))]), .object(JSObjectStorage([:])),
        ]),
        "String": .string("s"),
        "freeFormNested": .array([.object(JSObjectStorage(["k": .number(1)]))]),
        "extra": .string("hi"),
      ])
    ),
    in: runtime
  )
  expect(shadowedComplexOmittedDefault.`default`, 7, "ShadowedComplexRecord.default omitted uses defaultJSValue")

  let ownershipRecord = try roundTrip(OwnershipInitRecord(name: "borrowed"), in: runtime)
  expect(ownershipRecord.name, "borrowed", "OwnershipInitRecord.name roundTrip")
  return failures
}

// Checks `@Union` decoding, encoding, `as(_:)`, and mismatch errors.
@JavaScriptActor
func checkUnions() throws -> [String] {
  var failures: [String] = []
  func expect<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
    if actual != expected {
      failures.append("\(label): \(actual) isn't \(expected)")
    }
  }

  let runtime = JavaScriptRuntime()

  let textUnion = try decodeValue(PayloadUnion.self, from: .string("hello"), in: runtime)
  expect(try textUnion.as(String.self), "hello", "PayloadUnion text as(String.self)")

  let countUnion = try decodeValue(PayloadUnion.self, from: .number(7), in: runtime)
  expect(try countUnion.as(Int.self), 7, "PayloadUnion count as(Int.self)")

  let optionsUnion = try decodeValue(
    PayloadUnion.self,
    from: .object(JSObjectStorage(["limit": .number(12)])),
    in: runtime
  )
  expect(try optionsUnion.as(OptionalDefaultsRecord.self).limit, 12, "PayloadUnion options decode")

  let numbersUnion = try decodeValue(
    PayloadUnion.self,
    from: .array([.number(1), .number(2), .number(3)]),
    in: runtime
  )
  expect(try numbersUnion.as([Int].self), [1, 2, 3], "PayloadUnion numbers decode")

  do {
    _ = try textUnion.as(Int.self)
    failures.append("PayloadUnion.as(Int.self) on text case should throw")
  } catch let error as Exceptions.UnionCaseMismatch {
    expect(error.unionName, "PayloadUnion", "UnionCaseMismatch.unionName")
    expect(error.received, "String", "UnionCaseMismatch.received")
    expect(error.expected, ["Int"], "UnionCaseMismatch.expected")
  }

  do {
    _ = try decodeValue(PayloadUnion.self, from: .bool(true), in: runtime)
    failures.append("PayloadUnion decode of bool should throw")
  } catch let error as Exceptions.UnionCaseMismatch {
    expect(error.received, "bool", "PayloadUnion mismatch received kind")
  }

  let pairRoundTrip = try roundTrip(FlexibleUnion.pair((x: 3, y: 4)), in: runtime)
  if case .pair(let pair) = pairRoundTrip {
    expect(pair.x, 3, "FlexibleUnion.pair.x roundTrip")
    expect(pair.y, 4, "FlexibleUnion.pair.y roundTrip")
  } else {
    failures.append("FlexibleUnion.pair roundTrip decoded unexpected case")
  }

  let nullUnion = try decodeValue(FlexibleUnion.self, from: .null, in: runtime)
  expect(try nullUnion.as(String?.self), nil, "FlexibleUnion null decodes to maybeText(nil)")

  let keywordInt = try decodeValue(KeywordLabelUnion.self, from: .number(9), in: runtime)
  expect(try keywordInt.as(Int.self), 9, "KeywordLabelUnion default label decode")
  let keywordText = try decodeValue(KeywordLabelUnion.self, from: .string("hi"), in: runtime)
  expect(try keywordText.as(String.self), "hi", "KeywordLabelUnion inout label decode")

  expect(JSONValue.decodableKinds.contains(.object), true, "JSONValue.decodableKinds terminates and contains .object")
  let jsonDecoded = try decodeValue(
    JSONValue.self,
    from: .array([.string("a"), .number(2), .object(JSObjectStorage(["ok": .bool(true)]))]),
    in: runtime
  )
  let jsonItems = try jsonDecoded.as([JSONValue].self)
  expect(jsonItems.count, 3, "JSONValue recursive array count")
  expect(try jsonItems[0].as(String.self), "a", "JSONValue recursive array[0]")
  expect(try jsonItems[1].as(Double.self), 2, "JSONValue recursive array[1]")
  let jsonNestedObject = try jsonItems[2].as([String: JSONValue].self)
  expect(try jsonNestedObject["ok"]?.as(Bool.self), true, "JSONValue recursive nested object")

  let optItem = OptionalDefaultsRecord(limit: 5, tag: "u", retries: 2)
  let shadowedNestedUnion = try roundTrip(
    ShadowedTupleUnion.nested(((optItem, optItem), optItem)),
    in: runtime
  )
  if case .nested(let tuple) = shadowedNestedUnion {
    expect(tuple.1.limit, 5, "ShadowedTupleUnion.nested roundTrip")
  } else {
    failures.append("ShadowedTupleUnion.nested decoded unexpected case")
  }
  return failures
}

// Exercises `AnyModule` conformance from a nonisolated context, as `ModuleRegistry` in core does.
nonisolated func checkModuleRegistration() -> [String] {
  var failures: [String] = []
  let runtime = JavaScriptRuntime()
  let appContext = AppContext(runtime: runtime)
  let kitchenSink = registerModule(KitchenSinkModule.self, appContext: appContext)
  if kitchenSink.appContext !== appContext {
    failures.append("registerModule(KitchenSinkModule.self) didn't set appContext")
  }
  let subclass = registerModule(SubclassModule.self, appContext: appContext)
  if subclass.appContext !== appContext {
    failures.append("registerModule(SubclassModule.self) didn't set appContext")
  }
  let mainActor = registerModule(MainActorModule.self, appContext: appContext)
  if mainActor.appContext !== appContext {
    failures.append("registerModule(MainActorModule.self) didn't set appContext")
  }
  return failures
}

// Checks `@ExpoModule` metadata, `_decorateModule`, and `@Event` dispatch on modules and shared objects.
@JavaScriptActor
func checkModules() throws -> [String] {
  var failures: [String] = []
  func expect<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
    if actual != expected {
      failures.append("\(label): \(actual) isn't \(expected)")
    }
  }

  let runtime = JavaScriptRuntime()
  let appContext = AppContext(runtime: runtime)

  expect(KitchenSinkModule._jsName, "KitchenSink", "KitchenSinkModule._jsName")
  expect(KitchenSinkModule._classTypes.count, 3, "KitchenSinkModule._classTypes.count")
  expect(KitchenSinkModule._viewTypes.count, 2, "KitchenSinkModule._viewTypes.count")
  expect(SubclassModule._jsName, "SubclassModule", "SubclassModule._jsName")

  let module = KitchenSinkModule(appContext: appContext)
  let object = runtime.createObject()
  try module._decorateModule(object: object, in: runtime)
  expect(
    object.storage.boundFunctions,
    [
      "reset", "syncAdd", "compute", "computeAsync", "loadConcurrent", "withRuntime", "withClosures",
      "asyncWithClosure", "runWithClosure", "runWithClosureAsync", "nonThrowingTyped",
      "rethrowingHelper", "abortSync", "abortAsync", "abortOnlyAsync", "default", "shift",
    ],
    "KitchenSinkModule boundFunctions"
  )
  expect(object.storage.definedProperties, ["count"], "KitchenSinkModule definedProperties")
  expect(object.storage.lazyProperties, ["lazyLabel", "cachedVersion"], "KitchenSinkModule lazyProperties")
  expect(
    object.storage.boundSymbols,
    ["Symbol.iterator", "Symbol.asyncIterator", "Symbol.for(app.token)", "Symbol.toStringTag"],
    "KitchenSinkModule boundSymbols"
  )

  let subclassModule = SubclassModule(appContext: appContext)
  subclassModule.onPing()
  subclassModule.onProgress(42)
  subclassModule.onOptions(OptionalDefaultsRecord())
  subclassModule.onCustom(.text("ok"))
  subclassModule.onRange((start: 1, end: 2))
  subclassModule.onNonCopyable(NonCopyablePayload())
  subclassModule.onInfo(["count": 3])
  subclassModule.onItems(nil)
  expect(
    appContext.emittedEvents,
    [
      "dispatch:ping",
      "dispatch:progress:42",
      "dispatch:options:OptionalDefaultsRecord(limit: Optional(5), note: nil, tag: nil, retries: 1, observerCount: 0)",
      "dispatchInline:customEvent",
      "dispatchBlocking:range",
      "dispatchInline:nonCopyable",
      "dispatch:info:[\"count\": 3]",
      "dispatchBlocking:items",
    ],
    "SubclassModule emittedEvents"
  )

  // The closure of an event captures the event dispatcher, not the module, so storing it doesn't keep the module alive.
  appContext.emittedEvents.removeAll()
  weak var releasedModule: SubclassModule?
  let storedPing: () -> Void
  do {
    let module = SubclassModule(appContext: appContext)
    releasedModule = module
    storedPing = module.onPing
  }
  storedPing()
  expect(releasedModule == nil, true, "SubclassModule released while its event closure is stored")
  expect(appContext.emittedEvents, [], "Events of a released SubclassModule")

  appContext.emittedEvents.removeAll()
  let emitter = EmitterObject()
  emitter.appContext = appContext
  emitter.onChange(7)
  emitter.onDone()
  expect(appContext.emittedEvents, ["dispatch:change:7", "dispatchInline:done"], "EmitterObject emittedEvents")
  return failures
}

// Checks the members written in JavaScript of `ScriptObject`, `ScriptClass` and `ScriptModule`: each one binds the value
// that its script evaluates to, which the stand-in `eval` returns as the source, under a label that names the member,
// and no host function.
@JavaScriptActor
func checkScriptMembers() throws -> [String] {
  var failures: [String] = []
  func expect<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
    if actual != expected {
      failures.append("\(label): \(actual) isn't \(expected)")
    }
  }
  func source(_ object: borrowing JavaScriptObject, _ key: String) -> String? {
    guard case .string(let source) = object.storage.properties[key] else {
      return nil
    }
    return source
  }

  let runtime = JavaScriptRuntime()
  let prototype = runtime.createObject()
  let constructor = runtime.createObject()
  try ScriptObject._decorateClass(prototype: prototype, in: runtime)
  try ScriptObject._decorateClass(constructor: constructor, in: runtime)
  expect(
    runtime.evaluatedLabels,
    [
      "ScriptObject.prototype.format", "ScriptObject.prototype[Symbol.iterator]", "ScriptObject.prototype.first",
      "get ScriptObject.prototype[Symbol.toStringTag]", "get ScriptObject.prototype.volume",
      "set ScriptObject.prototype.volume", "ScriptObject.make",
    ],
    "ScriptObject evaluated scripts"
  )
  expect(
    source(prototype, "format"),
    "({ \"format\": function (separator) { const titles = this.titles;\nreturn titles.join(separator); // A comment at the end of the script.\n} })[\"format\"]",
    "ScriptObject.format script"
  )
  expect(
    source(prototype, "Symbol.iterator"),
    "({ \"[Symbol.iterator]\": function () { return this.titles[Symbol.iterator]();\n} })[\"[Symbol.iterator]\"]",
    "ScriptObject[Symbol.iterator] script"
  )
  expect(
    source(constructor, "make"),
    "({ \"make\": function () { return new this();\n} })[\"make\"]",
    "ScriptObject.make script"
  )
  expect(
    source(prototype, "first"),
    "({ \"first\": async function () { return this.titles[0];\n} })[\"first\"]",
    "ScriptObject.first script"
  )
  expect(prototype.storage.boundFunctions, [], "ScriptObject prototype host functions")
  expect(prototype.storage.definedProperties, ["titles", "volume"], "ScriptObject definedProperties")
  expect(prototype.storage.boundSymbols, ["Symbol.toStringTag"], "ScriptObject boundSymbols")

  let classRuntime = JavaScriptRuntime()
  try ScriptClass._decorateClass(prototype: classRuntime.createObject(), in: classRuntime)
  try ScriptClass._decorateClass(constructor: classRuntime.createObject(), in: classRuntime)
  expect(
    classRuntime.evaluatedLabels,
    ["ScriptClass.prototype.describe", "get ScriptClass.version"],
    "ScriptClass evaluated scripts"
  )

  let moduleRuntime = JavaScriptRuntime()
  let moduleObject = moduleRuntime.createObject()
  try ScriptModule(appContext: AppContext(runtime: moduleRuntime))._decorateModule(
    object: moduleObject,
    in: moduleRuntime
  )
  expect(
    moduleRuntime.evaluatedLabels,
    ["ScriptModule.clamp", "get ScriptModule[app.describe]"],
    "ScriptModule evaluated scripts"
  )
  expect(
    source(moduleObject, "clamp"),
    "({ \"clamp\": function (value, low, high) { return Math.min(Math.max(value, low), high);\n} })[\"clamp\"]",
    "ScriptModule.clamp script"
  )
  expect(moduleObject.storage.boundFunctions, [], "ScriptModule host functions")
  expect(moduleObject.storage.boundSymbols, ["Symbol.for(app.describe)"], "ScriptModule boundSymbols")
  return failures
}

let failures =
  try await check() + checkViews() + checkViewFunctions() + checkMutexStoredProperty() + checkSharedObjects()
  + checkJSClasses() + checkRecords() + checkUnions()
  + checkModuleRegistration() + checkModules() + checkScriptMembers()
for failure in failures {
  print("error: \(failure)")
}
if !failures.isEmpty {
  exit(1)
}
print("All checks passed")
