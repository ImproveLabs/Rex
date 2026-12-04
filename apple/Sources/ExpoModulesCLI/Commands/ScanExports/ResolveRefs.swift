/// Fills in each `.ref`'s `refKind` once the whole scan is done.
///
/// A `TypeNode` is parsed from one `TypeSyntax` in isolation, so at parse time a name like `Status` is
/// just a name: the parser has no idea whether the scan will turn up an `@Record`, an `Enumerable`
/// enum, or nothing at all. Resolution is therefore a second pass over the collected surface, run once
/// every file has been walked.
///
/// A name is looked up the way Swift looks it up: from the type the use site is written in, outward to
/// file scope. In `Options`, `Encoding` names `Options.Encoding` when the scan declares one, else a
/// file-scope `Encoding`.
///
/// Three things change on a resolved ref:
/// - `name` becomes the declaration's qualified name, so a consumer can match it to the declaration
///   without repeating the scoped lookup.
/// - `refKind` names which kind declares it, so a consumer doesn't repeat this lookup.
/// - the `typeof` category is corrected for an enum, which crosses as its raw value rather than as an
///   object. That correction is the reason this can't be left to the consumer: the scanner is the only
///   side that knows the enum's `rawType`.
///
/// A name the scan never declared keeps its spelling, `refKind: nil`, and its `object` category. Not
/// an error: it is a platform convertible (`CGPoint`, `URL`) or a type from another module, and the
/// consumer's own catalog decides.

/// The declared names of a scanned surface, each mapped to how it should be reported at a use site.
/// Built once per scan and used for every ref lookup.
struct RefIndex {
  /// The declaration a ref resolves to.
  struct Entry: Equatable {
    /// The declaration's qualified name.
    let name: String
    let kind: RefKind
    /// The JS category a ref to the declaration crosses as.
    let jsType: JSType
    /// The JS name of a `@SharedObject` or `@JSClass` class, `nil` for every other kind.
    var jsName: String? = nil
  }

  /// A declaration's qualified name -> its entry.
  private var entries: [String: Entry] = [:]

  init(surface: ExportedSurface) {
    for record in surface.records {
      entries[record.name] = Entry(name: record.name, kind: .record, jsType: .object)
    }
    for sharedObject in surface.sharedObjects {
      entries[sharedObject.name] = Entry(
        name: sharedObject.name,
        kind: .sharedObject,
        jsType: .object,
        jsName: sharedObject.jsName
      )
    }
    for jsClass in surface.classes {
      entries[jsClass.name] = Entry(name: jsClass.name, kind: .class, jsType: .object, jsName: jsClass.jsName)
    }
    for union in surface.unions {
      // A union crosses as whichever alternative matched, so its category is only meaningful per
      // member. `object` is the honest coarse answer; the consumer reads `members` for the real shape.
      entries[union.name] = Entry(name: union.name, kind: .union, jsType: .object)
    }
    for enumeration in surface.enums {
      entries[enumeration.name] = Entry(
        name: enumeration.name,
        kind: .enum,
        jsType: jsType(ofRawType: enumeration.rawType)
      )
    }
  }

  /// The declaration a ref to `name` written inside the type `scope` resolves to, or `nil` when the
  /// scan declares no such type. `scope` is the qualified name of the type the use site is written
  /// in.
  ///
  /// The name is first looked up in `scope` and then in each enclosing scope out to file scope, so the
  /// innermost declaration wins, as in Swift. A leading `Self.` names `scope` itself, so it is dropped
  /// before the lookup. When that finds nothing, the leading components of a qualified spelling are
  /// dropped one at a time (`Media.Status` -> `Status`): a use site may qualify a name with a module
  /// the scan doesn't see, which is how the conformance and raw-type checks already match names.
  func lookup(_ name: String, in scope: String) -> Entry? {
    return scopedLookup(name, in: scope, entries: entries)
  }
}

/// The entry that a use of `name` written inside the type `scope` names, from `entries` keyed by
/// qualified name. Swift's lookup rules, as `RefIndex.lookup(_:in:)` documents them. Without
/// `dropsQualifiers`, a qualified spelling isn't looked up without its leading components.
func scopedLookup<Entry>(
  _ name: String,
  in scope: String,
  entries: [String: Entry],
  dropsQualifiers: Bool = true
) -> Entry? {
  let name = name.hasPrefix("Self.") ? String(name.dropFirst("Self.".count)) : name
  var components = scope.split(separator: ".").map(String.init)
  while true {
    if let entry = entries[(components + [name]).joined(separator: ".")] {
      return entry
    }
    if components.isEmpty {
      break
    }
    components.removeLast()
  }
  guard dropsQualifiers else {
    return nil
  }
  var suffix = name.split(separator: ".").map(String.init).dropFirst()
  while !suffix.isEmpty {
    if let entry = entries[suffix.joined(separator: ".")] {
      return entry
    }
    suffix = suffix.dropFirst()
  }
  return nil
}

/// The JS category a raw-value enum crosses as: its raw value's. A bare `Enumerable` conformance with
/// no raw type has nothing to go on, so it stays an object.
private func jsType(ofRawType rawType: TypeNode?) -> JSType {
  guard let rawType, let jsType = rawType.jsType else {
    return .object
  }
  return jsType
}

extension TypeNode {
  /// This node with every `.ref` in it resolved against `index` from the type `scope`, recursively.
  /// Returns an unchanged node when nothing in it resolves.
  func resolvingRefs(using index: RefIndex, in scope: String) -> TypeNode {
    switch self {
    case .primitive, .unknown:
      return self
    case .sharedRef:
      // The native type never reaches JS, so it isn't looked up among the scanned declarations.
      return self
    case .ref(let name, _, _):
      guard let entry = index.lookup(name, in: scope) else {
        return self
      }
      // Only an enum crosses as something other than an object, so only it carries an override.
      return .ref(
        name: entry.name,
        refKind: entry.kind,
        jsTypeOverride: entry.jsType == .object ? nil : entry.jsType
      )
    case .optional(let wrapped):
      return .optional(wrapped: wrapped.resolvingRefs(using: index, in: scope))
    case .array(let element):
      return .array(element: element.resolvingRefs(using: index, in: scope))
    case .dictionary(let key, let value):
      return .dictionary(
        key: key.resolvingRefs(using: index, in: scope),
        value: value.resolvingRefs(using: index, in: scope)
      )
    case .promise(let value):
      return .promise(value: value.resolvingRefs(using: index, in: scope))
    case .tuple(let elements, let name):
      return .tuple(elements: elements.map { $0.resolvingRefs(using: index, in: scope) }, name: name)
    case .object(let properties, let name):
      return .object(
        properties: properties.map {
          TypeNodeProperty(name: $0.name, type: $0.type.resolvingRefs(using: index, in: scope))
        },
        name: name
      )
    case .function(let parameters, let returns, let isAsync, let isThrowing):
      return .function(
        parameters: parameters.map { $0.resolvingRefs(using: index, in: scope) },
        returns: returns?.resolvingRefs(using: index, in: scope),
        isAsync: isAsync,
        isThrowing: isThrowing
      )
    }
  }
}

extension ExportedSurface {
  /// This surface with `@Event` members declared in `extension` blocks attached to their matching
  /// modules, shared objects, and classes. Runs before `resolvingRefs()` and
  /// `mergingInheritedMembers(through:)` so payload refs resolve in the target type's scope and
  /// subclasses inherit extension events from their superclasses.
  func joiningExtensionEvents(_ declarations: [ExtensionEventsDeclaration]) -> ExportedSurface {
    guard !declarations.isEmpty else {
      return self
    }
    let allNames = modules.map(\.name) + sharedObjects.map(\.name) + classes.map(\.name)
    let targetNames = Dictionary(allNames.map { ($0, $0) }, uniquingKeysWith: { first, _ in first })
    var eventsByTarget: [String: [ExportedEvent]] = [:]
    for declaration in declarations {
      guard let target = scopedLookup(declaration.targetLookupName, in: declaration.scope, entries: targetNames)
      else {
        continue
      }
      eventsByTarget[target, default: []].append(contentsOf: declaration.events)
    }
    guard !eventsByTarget.isEmpty else {
      return self
    }
    func matchingEvents(for name: String, platforms targetPlatforms: [ExportedPlatform]) -> [ExportedEvent] {
      guard let extra = eventsByTarget[name], !extra.isEmpty else {
        return []
      }
      let allowed = Set(targetPlatforms.map(\.name))
      return extra.compactMap { event in
        var filtered = event
        filtered.platforms = event.platforms.filter { allowed.contains($0.name) }
        return filtered.platforms.isEmpty ? nil : filtered
      }
    }
    return ExportedSurface(
      modules: modules.map { module in
        var joined = module
        joined.events += matchingEvents(for: module.name, platforms: module.platforms)
        return joined
      },
      sharedObjects: sharedObjects.map { sharedObject in
        var joined = sharedObject
        joined.events += matchingEvents(for: sharedObject.name, platforms: sharedObject.platforms)
        return joined
      },
      classes: classes.map { jsClass in
        var joined = jsClass
        joined.events += matchingEvents(for: jsClass.name, platforms: jsClass.platforms)
        return joined
      },
      records: records,
      enums: enums,
      unions: unions,
      views: views
    )
  }

  /// This surface with every `.ref` in every reported type resolved against its own declarations. The
  /// second pass `scanExports` runs once the walk is done.
  ///
  /// Each type's refs are looked up from that type, so a ref resolves to a type nested in it before
  /// one at file scope. Only the boundary types are rewritten; names, flags, and ordering are
  /// untouched. The declared types (a record's own name, a union's members) are not themselves refs,
  /// so they carry no `refKind`: it is the *use sites* that gain one.
  func resolvingRefs() -> ExportedSurface {
    let index = RefIndex(surface: self)
    return ExportedSurface(
      modules: modules.map { module in
        var resolved = module
        resolved.functions = module.functions.map { $0.resolvingRefs(using: index, in: module.name) }
        resolved.properties = module.properties.map { $0.resolvingRefs(using: index, in: module.name) }
        resolved.events = module.events.map { $0.resolvingRefs(using: index, in: module.name) }
        resolved.classes = module.classes.map { exportedClass in
          guard let entry = index.lookup(exportedClass.name, in: module.name),
            entry.kind == .sharedObject || entry.kind == .class
          else {
            return exportedClass
          }
          return ExportedClass(name: entry.name, jsName: entry.jsName)
        }
        return resolved
      },
      sharedObjects: sharedObjects.map { $0.resolvingRefs(using: index) },
      classes: classes.map { $0.resolvingRefs(using: index) },
      records: records.map { record in
        var resolved = record
        resolved.properties = record.properties.map { property in
          var resolvedProperty = property
          resolvedProperty.type = property.type.resolvingRefs(using: index, in: record.name)
          return resolvedProperty
        }
        return resolved
      },
      // An enum's raw type is a primitive or an unscanned spelling, never a ref to another scanned
      // type, so there is nothing in one to resolve.
      enums: enums,
      unions: unions.map { union in
        var resolved = union
        resolved.members = union.members.map { member in
          var resolvedMember = member
          resolvedMember.type = member.type.resolvingRefs(using: index, in: union.name)
          return resolvedMember
        }
        return resolved
      },
      // The props and events are written in a `@ViewProps` struct, so their refs are looked up from it.
      // `joiningViewProps(_:)` runs first and sets the `scope` of each one to the qualified name of its
      // struct, which is the view's `propsType` or a struct that it extends. The functions and properties are
      // written in the view, so their refs are looked up from it, as for a module.
      views: views.map { view in
        var resolved = view
        resolved.functions = view.functions.map { $0.resolvingRefs(using: index, in: view.name) }
        resolved.properties = view.properties.map { $0.resolvingRefs(using: index, in: view.name) }
        resolved.props = view.props?.map { prop in
          var resolvedProp = prop
          resolvedProp.type = prop.type.resolvingRefs(using: index, in: prop.scope ?? view.propsType)
          return resolvedProp
        }
        resolved.events = view.events?.map { event in
          var resolvedEvent = event
          resolvedEvent.payload = event.payload?.resolvingRefs(using: index, in: event.scope ?? view.propsType)
          return resolvedEvent
        }
        return resolved
      }
    )
  }

  /// This surface with the props and events of each view's `@ViewProps` struct copied into the view.
  /// The struct is looked up from the view like a ref, by its name without generic arguments, so it
  /// may be declared in another file or nested (`CardView.Props`). A found struct gives the view its
  /// qualified name as `propsType`. A view whose struct the scan doesn't declare keeps `props` and
  /// `events` at `nil`, and `propsType` as written.
  ///
  /// A struct declared more than once, in `#if` branches, contributes the props and events of each
  /// declaration whose platforms overlap the platforms of the view, as a superclass does in
  /// `mergingInheritedMembers()`. Each prop and event keeps its own `platforms`. A view that builds on
  /// none of those platforms is treated as one whose struct the scan doesn't declare.
  ///
  /// The props and events of a struct that `@ViewProps(extending:)` names come after the own ones, as
  /// the macro orders `PropName.allCases`, because JavaScript sets them on the view by their own names.
  func joiningViewProps(_ declarations: [ViewPropsDeclaration]) -> ExportedSurface {
    let entries = Dictionary(grouping: declarations, by: \.name)
    return ExportedSurface(
      modules: modules,
      sharedObjects: sharedObjects,
      classes: classes,
      records: records,
      enums: enums,
      unions: unions,
      views: views.map { view in
        let platforms = Set(view.platforms.map(\.name))
        guard let name = view.propsTypeLookupName,
          let variants = viewPropsVariants(named: name, in: view.name, platforms: platforms, entries: entries)
        else {
          return view
        }
        let members = viewPropsMembers(of: variants, platforms: platforms, entries: entries)
        var joined = view
        joined.propsType = variants[0].name
        joined.props = members.props
        joined.events = members.events
        return joined
      }
    )
  }

  /// This surface with the instance `@JS` functions and properties of each stateful SwiftUI view's
  /// `ViewState` `@SharedObject` class copied into the view. Runs after `resolvingRefs()` and
  /// `mergingInheritedMembers(through:)`, so each state class already carries its inherited prototype
  /// members with refs resolved in their declaring scope. Resolves through `plainClasses` too, so a
  /// state subclass without `@SharedObject` inherits the members of its nearest `@SharedObject`
  /// superclass, matching `StateType._jsClassType` at run time. Static members are left out because
  /// core's `_decorateView` installs only the prototype chain on the view's members object.
  func joiningViewStates(through plainClasses: [PlainClassDeclaration]) -> ExportedSurface {
    let resolver = SuperclassResolver(surface: self, plainClasses: plainClasses)
    let sharedObjectsByName = Dictionary(grouping: sharedObjects, by: \.name)
    return ExportedSurface(
      modules: modules,
      sharedObjects: sharedObjects,
      classes: classes,
      records: records,
      enums: enums,
      unions: unions,
      views: views.map { view in
        guard view.stateTypeLookupName != nil else {
          return view
        }
        let groups = resolver.stateClassResolutions(of: view)
        let limitsPlatforms = groups.count > 1
        var functions: [ExportedFunction] = []
        var properties: [ExportedProperty] = []
        for group in groups {
          guard case .jsClass(let name, _) = group.target else {
            continue
          }
          let groupPlatforms = Set(group.platforms)
          let matching = (sharedObjectsByName[name] ?? []).filter { stateClass in
            stateClass.platforms.contains { groupPlatforms.contains($0.name) }
          }
          for stateClass in matching {
            for function in stateClass.functions where !function.isStatic {
              var copy = function
              copy.inheritedFrom = nil
              if limitsPlatforms {
                copy.platforms = copy.platforms.filter { groupPlatforms.contains($0.name) }
                if copy.platforms.isEmpty {
                  continue
                }
              }
              functions.append(copy)
            }
            for property in stateClass.properties where !property.isStatic {
              var copy = property
              copy.inheritedFrom = nil
              if limitsPlatforms {
                copy.platforms = copy.platforms.filter { groupPlatforms.contains($0.name) }
                if copy.platforms.isEmpty {
                  continue
                }
              }
              properties.append(copy)
            }
          }
        }
        guard !functions.isEmpty || !properties.isEmpty else {
          return view
        }
        var joined = view
        joined.functions = functions
        joined.properties = properties
        return joined
      }
    )
  }
}

/// The declarations of the `@ViewProps` struct that `name` names from `scope`, which build on one of the
/// given platforms, or `nil` when there is none.
private func viewPropsVariants(
  named name: String,
  in scope: String,
  platforms: Set<String>,
  entries: [String: [ViewPropsDeclaration]]
) -> [ViewPropsDeclaration]? {
  let variants = scopedLookup(name, in: scope, entries: entries)?.filter { declaration in
    declaration.platforms.contains { platforms.contains($0.name) }
  }
  guard let variants, !variants.isEmpty else {
    return nil
  }
  return variants
}

/// The props and events of the declarations of one `@ViewProps` struct, then those of the struct that it
/// extends, and so on. Each one gets the name of its struct as its `scope`, which `resolvingRefs()` looks
/// its refs up from. A base that the scan doesn't declare adds nothing. `visited` holds the structs that
/// extend this one, to stop at a cycle, which the compiler rejects.
private func viewPropsMembers(
  of variants: [ViewPropsDeclaration],
  platforms: Set<String>,
  entries: [String: [ViewPropsDeclaration]],
  visited: Set<String> = []
) -> (props: [ExportedViewProp], events: [ExportedViewEvent]) {
  let name = variants[0].name
  guard !visited.contains(name) else {
    return ([], [])
  }
  var props = variants.flatMap(\.props).map { prop in
    var scoped = prop
    scoped.scope = name
    return scoped
  }
  var events = variants.flatMap(\.events).map { event in
    var scoped = event
    scoped.scope = name
    return scoped
  }
  var shadowedPropPlatforms: [String: Set<String>] = [:]
  for prop in props {
    shadowedPropPlatforms[prop.name, default: []].formUnion(prop.platforms.map(\.name))
  }
  var shadowedEventPlatforms: [String: Set<String>] = [:]
  for event in events {
    shadowedEventPlatforms[event.name, default: []].formUnion(event.platforms.map(\.name))
  }
  // The declarations in `#if` branches can each extend props. Each base is joined once, scoped to
  // the platforms of the variants that extend it. Own props and events shadow inherited ones of the
  // same name on matching platforms, mirroring `PropName`.
  var baseNames: [String] = []
  var basePlatformsByName: [String: Set<String>] = [:]
  for variant in variants {
    guard let baseName = variant.baseLookupName else {
      continue
    }
    if basePlatformsByName[baseName] == nil {
      baseNames.append(baseName)
    }
    basePlatformsByName[baseName, default: []].formUnion(variant.platforms.map(\.name))
  }
  let limitsPlatforms = Set(variants.map(\.baseLookupName)).count > 1
  for baseName in baseNames {
    let extendingPlatforms = platforms.intersection(basePlatformsByName[baseName] ?? [])
    guard !extendingPlatforms.isEmpty,
      let baseVariants = viewPropsVariants(named: baseName, in: name, platforms: extendingPlatforms, entries: entries)
    else {
      continue
    }
    let base = viewPropsMembers(
      of: baseVariants,
      platforms: extendingPlatforms,
      entries: entries,
      visited: visited.union([name])
    )
    for var prop in base.props {
      if limitsPlatforms {
        prop.platforms.removeAll { !extendingPlatforms.contains($0.name) }
      }
      if let shadowed = shadowedPropPlatforms[prop.name] {
        prop.platforms.removeAll { shadowed.contains($0.name) || !extendingPlatforms.contains($0.name) }
      }
      guard !prop.platforms.isEmpty else {
        continue
      }
      shadowedPropPlatforms[prop.name, default: []].formUnion(prop.platforms.map(\.name))
      props.append(prop)
    }
    for var event in base.events {
      if limitsPlatforms {
        event.platforms.removeAll { !extendingPlatforms.contains($0.name) }
      }
      if let shadowed = shadowedEventPlatforms[event.name] {
        event.platforms.removeAll { shadowed.contains($0.name) || !extendingPlatforms.contains($0.name) }
      }
      guard !event.platforms.isEmpty else {
        continue
      }
      shadowedEventPlatforms[event.name, default: []].formUnion(event.platforms.map(\.name))
      events.append(event)
    }
  }
  return (props, events)
}

extension ExportedParameter {
  fileprivate func resolvingRefs(using index: RefIndex, in scope: String) -> ExportedParameter {
    var resolved = self
    resolved.type = type.resolvingRefs(using: index, in: scope)
    return resolved
  }
}

extension ExportedFunction {
  fileprivate func resolvingRefs(using index: RefIndex, in scope: String) -> ExportedFunction {
    var resolved = self
    resolved.parameters = parameters.map { $0.resolvingRefs(using: index, in: scope) }
    resolved.returns = returns?.resolvingRefs(using: index, in: scope)
    return resolved
  }
}

extension ExportedProperty {
  fileprivate func resolvingRefs(using index: RefIndex, in scope: String) -> ExportedProperty {
    var resolved = self
    resolved.type = type?.resolvingRefs(using: index, in: scope)
    return resolved
  }
}

extension ExportedEvent {
  fileprivate func resolvingRefs(using index: RefIndex, in scope: String) -> ExportedEvent {
    var resolved = self
    resolved.payload = payload?.resolvingRefs(using: index, in: scope)
    return resolved
  }
}

extension ExportedJSClass {
  /// This class with the refs of its constructor and members resolved from the class itself.
  fileprivate func resolvingRefs(using index: RefIndex) -> ExportedJSClass {
    var resolved = self
    if let initializer {
      resolved.initializer?.parameters = initializer.parameters.map { $0.resolvingRefs(using: index, in: name) }
    }
    resolved.functions = functions.map { $0.resolvingRefs(using: index, in: name) }
    resolved.properties = properties.map { $0.resolvingRefs(using: index, in: name) }
    resolved.events = events.map { $0.resolvingRefs(using: index, in: name) }
    return resolved
  }
}
