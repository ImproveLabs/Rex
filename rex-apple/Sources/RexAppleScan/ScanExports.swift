import Foundation
import RexMacrosCore

// The Apple half of Rex's one manifest: Expo's scan-exports JSON (schemaVersion 13), with Rex's additions
// (DESIGN.md, "The manifest"): `platform` and `producer` at the top, a `rex` block on each module and on each member
// that crosses to Rust, and the `function` type kind for closure parameters. Android's compiler plugin writes the same
// shape, and `rex-codegen` reads both.
//
// Swift type names stay Swift's (`Int` is 64-bit, `Data`, `URL`); `platform: "apple"` tells a reader so.

/// A JSON value with its keys in a fixed order, so the file is stable and diffs well.
indirect enum JSON {
  case string(String)
  case number(Int)
  case bool(Bool)
  case array([JSON])
  case object([(String, JSON)])

  func render(_ indent: String = "") -> String {
    let inner = indent + "  "
    switch self {
    case .string(let value):
      return quoted(value)
    case .number(let value):
      return String(value)
    case .bool(let value):
      return value ? "true" : "false"
    case .array(let values):
      if values.isEmpty { return "[]" }
      return "[\n" + values.map { inner + $0.render(inner) }.joined(separator: ",\n") + "\n" + indent + "]"
    case .object(let fields):
      if fields.isEmpty { return "{}" }
      return "{\n" + fields.map { inner + quoted($0.0) + ": " + $0.1.render(inner) }.joined(separator: ",\n") + "\n" + indent + "}"
    }
  }

  private func quoted(_ text: String) -> String {
    let data = try! JSONEncoder().encode(text)
    return String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
  }
}

struct ScanExportsWriter {
  let records: Set<String>
  let enums: Set<String>
  let unions: Set<String>
  /// The records that union cases with two or more values carry, named after the case.
  let caseRecords: [(record: RexRecordModel, union: String)]

  init(_ manifest: RexManifest) {
    caseRecords = manifest.unions.flatMap { union in
      union.cases.compactMap { unionCase in
        unionCase.recordName.map { name in
          (
            RexRecordModel(
              name: name,
              fields: unionCase.values.map { RexRecordModel.Field(name: $0.label ?? "_", type: $0.type, hasDefault: false) }
            ),
            union.name
          )
        }
      }
    }
    records = Set(manifest.records.map(\.name) + caseRecords.map(\.record.name))
    enums = Set(manifest.enums.map(\.name))
    unions = Set(manifest.unions.map(\.name))
  }

  func document(_ manifest: RexManifest, files: [String: String]) throws -> JSON {
    .object([
      ("schemaVersion", .number(13)),
      ("producer", .string("rex-apple-scan")),
      ("platform", .string("apple")),
      (
        "exports",
        .object([
          ("modules", .array(try manifest.modules.map { try module($0, file: files[$0.className]) })),
          (
            "records",
            .array(
              try manifest.records.map { try record($0, file: files[$0.name]) }
                + caseRecords.map { try record($0.record, file: files[$0.union]) }
            )
          ),
          ("enums", .array(manifest.enums.map { enumeration($0, file: files[$0.name]) })),
          ("unions", .array(try manifest.unions.map { try union($0, file: files[$0.name]) })),
        ])
      ),
    ])
  }

  func module(_ module: RexModuleModel, file: String?) throws -> JSON {
    var functions: [JSON] = []
    var properties: [JSON] = []
    // What JavaScript sees: the Bun and Node host reads this manifest. A property's setter has no Node half yet.
    for member in module.members where !member.rustOnly && member.kind != .setter && !module.rustOnly {
      let where_ = "\(module.className).\(member.swiftName)"
      var rex: [(String, JSON)] = [
        ("abi", .string(member.abi.rawValue)), ("index", .number(member.index)), ("fingerprint", .string(String(member.fingerprint, radix: 16))),
      ]
      if let isolation = member.isolation { rex.append(("isolation", .string(isolation))) }
      switch member.kind {
      case .getter:
        properties.append(
          .object([
            ("name", .string(member.swiftName)),
            ("jsName", .string(member.name)),
            ("type", try type(member.returnType ?? "Void", where_)),
            ("rex", .object([("getter", .object(rex + [("throws", .bool(member.isThrowing))]))])),
          ])
        )
      case .setter:
        continue
      case .function:
        var fields: [(String, JSON)] = [
          ("name", .string(member.swiftName)),
          ("jsName", .string(member.name)),
          ("async", .bool(member.isAsync)),
          ("throws", .bool(member.isThrowing)),
          ("parameters", .array(try member.parameters.map { try parameter($0, where_) })),
        ]
        if let returnType = member.returnType { fields.append(("returns", try type(returnType, where_))) }
        fields.append(("rex", .object(rex)))
        functions.append(.object(fields))
      }
    }
    let events: [JSON] = try module.events.filter { !$0.rustOnly && !module.rustOnly }.map { event in
      var fields: [(String, JSON)] = [("name", .string(event.property)), ("jsName", .string(event.name))]
      if let payload = event.payloadType { fields.append(("payload", try type(payload, "\(module.className).\(event.property)"))) }
      fields.append(("rex", .object([])))
      return .object(fields)
    }
    var fields: [(String, JSON)] = [("name", .string(module.className)), ("jsName", .string(module.name))]
    if let file { fields.append(("file", .string(file))) }
    fields += [
      ("functions", .array(functions)),
      ("properties", .array(properties)),
      ("events", .array(events)),
      (
        "rex",
        .object([
          ("symbol", .string("rex_apple_\(module.className)_vtable")),
          ("signature", .string(module.signature)),
          ("spec", .string(module.spec)),
        ])
      ),
    ]
    return .object(fields)
  }

  func parameter(_ parameter: RexParameterModel, _ where_: String) throws -> JSON {
    var fields: [(String, JSON)] = [("name", .string(parameter.name))]
    fields.append(("label", .string(parameter.label ?? "_")))
    if let closure = parameter.closure {
      var function: [(String, JSON)] = [
        ("kind", .string("function")),
        ("async", .bool(closure.isAsync)),
        ("throws", .bool(closure.isThrowing)),
        ("parameters", .array(try closure.parameters.map { try type($0, where_) })),
      ]
      if let returnType = closure.returnType { function.append(("returns", try type(returnType, where_))) }
      fields.append(("type", .object(function)))
    } else {
      fields.append(("type", try type(parameter.type, where_)))
    }
    return .object(fields)
  }

  func record(_ record: RexRecordModel, file: String?) throws -> JSON {
    var fields: [(String, JSON)] = [("name", .string(record.name))]
    if let file { fields.append(("file", .string(file))) }
    fields.append(
      (
        "properties",
        .array(
          try record.fields.map { field in
            // Every field of a Swift record crosses, in order, with no presence byte: `required` is always true.
            .object([
              ("name", .string(field.name)),
              ("type", try type(field.type, "\(record.name).\(field.name)")),
              ("required", .bool(true)),
              ("hasDefault", .bool(field.hasDefault)),
            ])
          }
        )
      )
    )
    return .object(fields)
  }

  func enumeration(_ enumeration: RexEnumModel, file: String?) -> JSON {
    var fields: [(String, JSON)] = [("name", .string(enumeration.name))]
    if let file { fields.append(("file", .string(file))) }
    fields.append(("rawType", .object([("kind", .string("primitive")), ("name", .string(enumeration.rawType))])))
    let isString = enumeration.rawType == "String"
    fields.append(
      (
        "cases",
        .array(
          zip(enumeration.cases, enumeration.rawValues).map { name, raw in
            .object([("name", .string(name)), ("rawValue", isString ? .string(raw) : .number(Int(raw) ?? 0))])
          }
        )
      )
    )
    return .object(fields)
  }

  /// A union's cases in order, as Android's compiler plugin writes a `@Union`'s members: a tag has no type, a case
  /// with one value has that value's type, and a case with two or more has its record's.
  func union(_ union: RexUnionModel, file: String?) throws -> JSON {
    var fields: [(String, JSON)] = [("name", .string(union.name))]
    if let file { fields.append(("file", .string(file))) }
    fields.append(("sameBridge", .bool(false)))
    let members: [JSON] = try union.cases.map { unionCase in
      var member: [(String, JSON)] = [("name", .string(unionCase.name))]
      if let recordName = unionCase.recordName {
        member.append(("type", named(recordName)))
      } else if let value = unionCase.values.first {
        member.append(("type", try type(value.type, "\(union.name).\(unionCase.name)")))
      }
      return .object(member)
    }
    fields.append(("members", .array(members)))
    return .object(fields)
  }

  /// A Swift type as written (`[String: Int]?`, `Optional<Point>`, `Set<Kind>`), as a scan-exports type node.
  func type(_ text: String, _ where_: String) throws -> JSON {
    var parser = TypeParser(text: text)
    let node = try parser.parse(self)
    guard parser.atEnd else { throw ScanError("\(where_): can't read the type '\(text)'") }
    return node
  }

  func named(_ name: String) -> JSON {
    if records.contains(name) {
      return .object([("kind", .string("ref")), ("name", .string(name)), ("refKind", .string("record"))])
    }
    if enums.contains(name) {
      return .object([("kind", .string("ref")), ("name", .string(name)), ("refKind", .string("enum"))])
    }
    if unions.contains(name) {
      return .object([("kind", .string("ref")), ("name", .string(name)), ("refKind", .string("union"))])
    }
    if name == "RexBuffer" { return .object([("kind", .string("buffer"))]) }
    return .object([("kind", .string("primitive")), ("name", .string(name == "()" ? "Void" : name))])
  }
}

struct ScanError: Error, CustomStringConvertible {
  let description: String
  init(_ description: String) { self.description = description }
}

/// Reads the Swift type spellings that `@Rex` members use. Closures arrive through `RexClosureModel` instead.
struct TypeParser {
  let characters: [Character]
  var position = 0

  init(text: String) {
    characters = Array(text.filter { !$0.isWhitespace })
  }

  var atEnd: Bool { position == characters.count }

  mutating func parse(_ writer: ScanExportsWriter) throws -> JSON {
    var node = try primary(writer)
    while position < characters.count, characters[position] == "?" || characters[position] == "!" {
      position += 1
      node = .object([("kind", .string("optional")), ("wrapped", node)])
    }
    return node
  }

  private mutating func primary(_ writer: ScanExportsWriter) throws -> JSON {
    guard position < characters.count else { throw ScanError("a type ended early") }
    if characters[position] == "[" {
      position += 1
      let first = try parse(writer)
      if position < characters.count, characters[position] == ":" {
        position += 1
        let value = try parse(writer)
        try expect("]")
        return .object([("kind", .string("dictionary")), ("key", first), ("value", value)])
      }
      try expect("]")
      return .object([("kind", .string("array")), ("element", first)])
    }
    if characters[position] == "(" {
      position += 1
      try expect(")")
      return writer.named("Void")
    }
    var name = ""
    while position < characters.count, characters[position].isLetter || characters[position].isNumber || characters[position] == "_" || characters[position] == "." {
      name.append(characters[position])
      position += 1
    }
    guard !name.isEmpty else { throw ScanError("no type name at '\(String(characters[position...]))'") }
    name = String(name.split(separator: ".").last ?? Substring(name))
    guard position < characters.count, characters[position] == "<" else { return writer.named(name) }
    position += 1
    // A platform object: Expo's `SharedRef<T>`, by the class it carries, as Android's compiler plugin writes it.
    if name == "SharedRef" {
      let start = position
      _ = try parse(writer)
      let element = String(characters[start..<position])
      try expect(">")
      return .object([("kind", .string("sharedRef")), ("name", .string(element))])
    }
    let first = try parse(writer)
    var second: JSON?
    if position < characters.count, characters[position] == "," {
      position += 1
      second = try parse(writer)
    }
    try expect(">")
    switch (name, second) {
    case ("Optional", nil): return .object([("kind", .string("optional")), ("wrapped", first)])
    case ("Array", nil): return .object([("kind", .string("array")), ("element", first)])
    // A Set crosses as an array; `set` tells TypeScript (the Node half returns a JavaScript Set).
    case ("Set", nil): return .object([("kind", .string("array")), ("element", first), ("set", .bool(true))])
    case ("Dictionary", let value?): return .object([("kind", .string("dictionary")), ("key", first), ("value", value)])
    default: throw ScanError("the generic type '\(name)' doesn't cross to Rust")
    }
  }

  private mutating func expect(_ character: Character) throws {
    guard position < characters.count, characters[position] == character else {
      throw ScanError("expected '\(character)' in a type")
    }
    position += 1
  }
}
