//! Reads Rex's manifest: Expo's `scan-exports` JSON (schemaVersion 13) with Rex's additions (`platform`, `producer`,
//! a `rex` block on each module and member that crosses to Rust, the `function` and `buffer` type kinds). Android's
//! compiler plugin writes it (`expoModulesV2 { rexManifest = true }`), and so does `rex-apple-scan`. A member without
//! a `rex` block is JavaScript only (`@JS`) and gets no Rust.
//!
//! Type names are each platform's own (Swift `Int` is 64-bit, Kotlin `Int` 32-bit); `platform` says which, and
//! [`Ty`] is the platform-neutral type both map to.

use serde::Deserialize;
use std::fmt;

/// The most arguments a closure takes on any platform (`rex::MAX_CLOSURE_ARGUMENTS`, Rust's `Args` tuples), as many
/// as a Kotlin lambda parameter may declare. The Swift macro and the Kotlin compiler plugin refuse wider ones first.
pub const MAX_CLOSURE_ARGUMENTS: usize = 8;

/// The most arguments a Kotlin member takes: Expo's `Trampoline.MAX_ARGUMENTS`, which the compiler plugin enforces.
/// A Swift member has no such limit.
pub const MAX_KOTLIN_ARGUMENTS: usize = 8;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Platform {
    Apple,
    Android,
}

impl Platform {
    /// The macro that keeps an item to this platform's backend.
    pub fn gate(self) -> &'static str {
        match self {
            Platform::Apple => "rex::on_apple!",
            Platform::Android => "rex::on_android!",
        }
    }

    pub fn language(self) -> &'static str {
        match self {
            Platform::Apple => "Swift",
            Platform::Android => "Kotlin",
        }
    }
}

impl fmt::Display for Platform {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Platform::Apple => "apple",
            Platform::Android => "android",
        })
    }
}

/// A type, the same for both platforms.
#[derive(Clone, Debug, PartialEq)]
pub enum Ty {
    Bool,
    I8,
    I16,
    I32,
    I64,
    U8,
    U16,
    U32,
    U64,
    F32,
    F64,
    String,
    /// Swift `Data`, Kotlin `ByteArray`: an i32 count and the raw bytes.
    Bytes,
    Url,
    Date,
    Unit,
    Optional(Box<Ty>),
    /// An array, list or set (`set`: a Swift `Set`, for TypeScript).
    List(Box<Ty>),
    /// A map with String keys.
    Map(Box<Ty>),
    Record(String),
    Enum(String),
    Union(String),
    /// A Rex buffer: memory both sides share.
    Buffer,
    /// A platform object: Kotlin's `SharedRef<T>`, Swift's `SharedRef<PointerType>`, by the carried class's name.
    SharedRef(String),
    /// Android's `dev.improve.rex.ActivityId`.
    Activity,
    /// A closure parameter.
    Function {
        parameters: Vec<Ty>,
        result: Box<Ty>,
        is_async: bool,
    },
}

impl Ty {
    pub fn is_scalar(&self) -> bool {
        matches!(
            self,
            Ty::Bool | Ty::I8 | Ty::I16 | Ty::I32 | Ty::I64 | Ty::U8 | Ty::U16 | Ty::U32 | Ty::U64 | Ty::F32 | Ty::F64
        )
    }
}

pub struct Manifest {
    pub platform: Platform,
    pub modules: Vec<Module>,
    pub records: Vec<Record>,
    pub enums: Vec<Enum>,
    pub unions: Vec<Union>,
}

pub struct Module {
    /// The class name.
    pub name: String,
    pub js_name: String,
    pub file: Option<String>,
    pub functions: Vec<Function>,
    pub properties: Vec<Property>,
    pub events: Vec<Event>,
    pub java_script_only: Vec<String>,
    /// Apple: the vtable symbol and the module's signature string, checked at bind.
    pub apple: Option<AppleModule>,
}

pub struct AppleModule {
    pub symbol: String,
    pub signature: String,
}

pub struct Function {
    pub name: String,
    pub js_name: String,
    pub is_async: bool,
    pub parameters: Vec<Parameter>,
    pub returns: Ty,
    pub binding: Binding,
}

pub struct Parameter {
    pub name: String,
    pub ty: Ty,
}

pub struct Property {
    pub name: String,
    pub js_name: String,
    pub ty: Ty,
    pub getter: Binding,
    pub setter: Option<Binding>,
}

pub struct Event {
    pub name: String,
    pub js_name: String,
    pub payload: Ty,
    pub binding: Binding,
}

/// How a member is bound: Android's `shape#fingerprint`, or Apple's vtable slot and calling convention.
#[derive(Clone, Default)]
pub struct Binding {
    pub shape: Option<String>,
    pub fingerprint: Option<String>,
    pub abi: Option<String>,
    pub index: Option<usize>,
    pub isolation: Option<String>,
}

impl Binding {
    pub fn android(&self) -> String {
        format!("{}#{}", self.shape.as_deref().unwrap_or(""), self.fingerprint.as_deref().unwrap_or(""))
    }
}

pub struct Record {
    pub name: String,
    pub file: Option<String>,
    pub fields: Vec<Field>,
}

pub struct Field {
    pub name: String,
    pub ty: Ty,
    /// The Rust type is `Option<T>`: a Kotlin field with a default crosses with a presence byte.
    pub optional_on_wire: bool,
}

pub struct Enum {
    pub name: String,
    pub raw: Ty,
    /// The case name and its raw value (a JSON string or number).
    pub cases: Vec<(String, String)>,
}

pub struct Union {
    pub name: String,
    pub members: Vec<(String, Option<Ty>)>,
}

/// The records Rex's runtime defines itself: not generated, mapped to the runtime's type.
const RUNTIME_RECORDS: &[&str] = &["dev.improve.rex.ActivityId"];

// MARK: - Reading

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Document {
    schema_version: u32,
    platform: Option<String>,
    exports: Exports,
}

#[derive(Deserialize, Default)]
#[serde(default)]
struct Exports {
    modules: Vec<RawModule>,
    records: Vec<RawRecord>,
    enums: Vec<RawEnum>,
    unions: Vec<RawUnion>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawModule {
    name: String,
    js_name: Option<String>,
    file: Option<String>,
    #[serde(default)]
    functions: Vec<RawFunction>,
    #[serde(default)]
    properties: Vec<RawProperty>,
    #[serde(default)]
    events: Vec<RawEvent>,
    rex: Option<RawModuleRex>,
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase", default)]
struct RawModuleRex {
    symbol: Option<String>,
    signature: Option<String>,
    java_script_only: Vec<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawFunction {
    name: String,
    js_name: Option<String>,
    #[serde(default, rename = "async")]
    is_async: bool,
    #[serde(default)]
    parameters: Vec<RawParameter>,
    returns: Option<RawType>,
    rex: Option<RawRex>,
}

#[derive(Deserialize)]
struct RawParameter {
    name: String,
    #[serde(rename = "type")]
    ty: RawType,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawProperty {
    name: String,
    js_name: Option<String>,
    #[serde(rename = "type")]
    ty: RawType,
    rex: Option<RawPropertyRex>,
}

#[derive(Deserialize)]
struct RawPropertyRex {
    getter: Option<RawRex>,
    setter: Option<RawRex>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawEvent {
    name: String,
    js_name: Option<String>,
    payload: Option<RawType>,
    rex: Option<RawRex>,
}

#[derive(Deserialize, Default)]
#[serde(default)]
struct RawRex {
    shape: Option<String>,
    fingerprint: Option<String>,
    abi: Option<String>,
    index: Option<usize>,
    isolation: Option<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawRecord {
    name: String,
    file: Option<String>,
    #[serde(default)]
    properties: Vec<RawField>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawField {
    name: String,
    #[serde(rename = "type")]
    ty: RawType,
    #[serde(default = "yes")]
    required: bool,
}

fn yes() -> bool {
    true
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawEnum {
    name: String,
    raw_type: Option<RawType>,
    #[serde(default)]
    cases: Vec<RawCase>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawCase {
    name: String,
    raw_value: Option<serde_json::Value>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawUnion {
    name: String,
    #[serde(default)]
    same_bridge: bool,
    #[serde(default)]
    members: Vec<RawUnionMember>,
}

#[derive(Deserialize)]
struct RawUnionMember {
    name: String,
    #[serde(rename = "type")]
    ty: Option<RawType>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawType {
    kind: String,
    name: Option<String>,
    ref_kind: Option<String>,
    wrapped: Option<Box<RawType>>,
    element: Option<Box<RawType>>,
    value: Option<Box<RawType>>,
    #[serde(default)]
    native: bool,
    #[serde(default)]
    parameters: Vec<RawType>,
    returns: Option<Box<RawType>>,
    /// Kotlin `suspend`.
    #[serde(default)]
    suspend: bool,
    /// Swift `async`.
    #[serde(default, rename = "async")]
    is_async: bool,
}

struct Reader {
    platform: Platform,
    runtime_records: Vec<String>,
}

impl Reader {
    fn ty(&self, raw: &RawType) -> Result<Ty, String> {
        let inner = |field: &Option<Box<RawType>>, what: &str| -> Result<Ty, String> {
            self.ty(field.as_deref().ok_or_else(|| format!("a '{}' type without its {what}", raw.kind))?)
        };
        Ok(match raw.kind.as_str() {
            "primitive" => self.primitive(raw.name.as_deref().unwrap_or(""))?,
            "optional" => Ty::Optional(Box::new(inner(&raw.wrapped, "wrapped type")?)),
            "array" => {
                let element = inner(&raw.element, "element")?;
                if element == Ty::I8 && raw.native {
                    // Kotlin ByteArray (its element is the signed Byte).
                    Ty::Bytes
                } else if element == Ty::U8 && raw.native {
                    Ty::Bytes
                } else {
                    Ty::List(Box::new(element))
                }
            }
            "dictionary" => Ty::Map(Box::new(inner(&raw.value, "value")?)),
            "buffer" => Ty::Buffer,
            "sharedRef" => Ty::SharedRef(raw.name.clone().ok_or("a 'sharedRef' type without a name")?),
            "ref" => {
                let name = raw.name.clone().ok_or("a 'ref' type without a name")?;
                if self.runtime_records.contains(&name) || name == "ActivityId" && self.platform == Platform::Android {
                    return Ok(Ty::Activity);
                }
                let name = name.rsplit('.').next().unwrap_or(&name).to_string();
                match raw.ref_kind.as_deref() {
                    Some("enum") => Ty::Enum(name),
                    Some("union") => Ty::Union(name),
                    _ => Ty::Record(name),
                }
            }
            "function" => {
                if raw.parameters.len() > MAX_CLOSURE_ARGUMENTS {
                    return Err(format!(
                        "a closure takes at most {MAX_CLOSURE_ARGUMENTS} arguments and this one takes {}: pass a \
                         record that holds them",
                        raw.parameters.len()
                    ));
                }
                let parameters = raw.parameters.iter().map(|p| self.ty(p)).collect::<Result<Vec<_>, _>>()?;
                let (result, promise) = match raw.returns.as_deref() {
                    None => (Ty::Unit, false),
                    Some(returns) if returns.kind == "promise" => (inner(&returns.wrapped, "wrapped type")?, true),
                    Some(returns) => (self.ty(returns)?, false),
                };
                Ty::Function { parameters, result: Box::new(result), is_async: raw.suspend || raw.is_async || promise }
            }
            other => return Err(format!("the type kind '{other}' doesn't cross to Rust")),
        })
    }

    fn primitive(&self, name: &str) -> Result<Ty, String> {
        Ok(match (self.platform, name) {
            (_, "String") => Ty::String,
            (_, "Double") => Ty::F64,
            (_, "Float") => Ty::F32,
            (Platform::Apple, "Bool") => Ty::Bool,
            (Platform::Apple, "Int" | "Int64") => Ty::I64,
            (Platform::Apple, "Int32") => Ty::I32,
            (Platform::Apple, "Int16") => Ty::I16,
            (Platform::Apple, "Int8") => Ty::I8,
            (Platform::Apple, "UInt" | "UInt64") => Ty::U64,
            (Platform::Apple, "UInt32") => Ty::U32,
            (Platform::Apple, "UInt16") => Ty::U16,
            (Platform::Apple, "UInt8") => Ty::U8,
            (Platform::Apple, "Data") => Ty::Bytes,
            (Platform::Apple, "URL") => Ty::Url,
            (Platform::Apple, "Date") => Ty::Date,
            (Platform::Apple, "Void" | "()") => Ty::Unit,
            (Platform::Android, "Boolean") => Ty::Bool,
            (Platform::Android, "Int") => Ty::I32,
            (Platform::Android, "Long") => Ty::I64,
            (Platform::Android, "Short") => Ty::I16,
            (Platform::Android, "Byte") => Ty::I8,
            (Platform::Android, "Unit") => Ty::Unit,
            (platform, other) => {
                return Err(format!("'{other}' is not a type that crosses to Rust (no record or enum of that name in the {platform} manifest)"))
            }
        })
    }

    fn binding(raw: Option<&RawRex>) -> Binding {
        let raw = match raw {
            Some(raw) => raw,
            None => return Binding::default(),
        };
        Binding {
            shape: raw.shape.clone(),
            fingerprint: raw.fingerprint.clone(),
            abi: raw.abi.clone(),
            index: raw.index,
            isolation: raw.isolation.clone(),
        }
    }
}

/// Reads a manifest.
pub fn read(json: &str) -> Result<Manifest, String> {
    let document: Document =
        serde_json::from_str(json).map_err(|e| format!("not a Rex manifest (scan-exports 13): {e}"))?;
    if document.schema_version != 13 {
        return Err(format!("scan-exports schemaVersion {}; rex-codegen reads 13", document.schema_version));
    }
    let platform = match document.platform.as_deref() {
        Some("apple") => Platform::Apple,
        Some("android") => Platform::Android,
        Some(other) => return Err(format!("unknown platform '{other}'")),
        None => return Err("the manifest names no platform (\"platform\": \"apple\" or \"android\")".into()),
    };
    let exports = document.exports;
    let runtime_records: Vec<String> = exports
        .records
        .iter()
        .filter(|r| r.file.as_deref().is_some_and(|f| RUNTIME_RECORDS.contains(&f)))
        .map(|r| r.name.clone())
        .collect();
    let reader = Reader { platform, runtime_records };

    let mut records = Vec::new();
    for record in &exports.records {
        if reader.runtime_records.contains(&record.name) {
            continue;
        }
        let mut fields = Vec::new();
        for field in &record.properties {
            let ty = reader.ty(&field.ty).map_err(|e| format!("{}.{}: {e}", record.name, field.name))?;
            fields.push(Field {
                name: field.name.clone(),
                ty,
                optional_on_wire: !field.required && platform == Platform::Android,
            });
        }
        records.push(Record { name: record.name.clone(), file: record.file.clone(), fields });
    }

    let mut enums = Vec::new();
    for enumeration in &exports.enums {
        let raw = match &enumeration.raw_type {
            Some(raw) => reader.ty(raw).map_err(|e| format!("{}: {e}", enumeration.name))?,
            None => Ty::String,
        };
        let cases = enumeration
            .cases
            .iter()
            .map(|case| {
                let value = match &case.raw_value {
                    Some(serde_json::Value::String(text)) => text.clone(),
                    Some(other) => other.to_string(),
                    None => case.name.clone(),
                };
                (case.name.clone(), value)
            })
            .collect();
        enums.push(Enum { name: enumeration.name.clone(), raw, cases });
    }

    let mut unions = Vec::new();
    for union in &exports.unions {
        if union.same_bridge {
            return Err(format!("{}: same-bridge unions don't cross to Rust yet", union.name));
        }
        let members = union
            .members
            .iter()
            .map(|m| Ok((m.name.clone(), m.ty.as_ref().map(|t| reader.ty(t)).transpose()?)))
            .collect::<Result<Vec<_>, String>>()
            .map_err(|e| format!("{}: {e}", union.name))?;
        unions.push(Union { name: union.name.clone(), members });
    }

    let mut modules = Vec::new();
    for module in &exports.modules {
        let module_rex = module.rex.as_ref();
        let mut java_script_only = module_rex.map(|r| r.java_script_only.clone()).unwrap_or_default();
        let mut functions = Vec::new();
        for function in &module.functions {
            let js_name = function.js_name.clone().unwrap_or_else(|| function.name.clone());
            let Some(rex) = &function.rex else {
                java_script_only.push(js_name);
                continue;
            };
            let at = |e: String| format!("{}.{}: {e}", module.name, function.name);
            if reader.platform == Platform::Android && function.parameters.len() > MAX_KOTLIN_ARGUMENTS {
                return Err(at(format!(
                    "a Kotlin member takes at most {MAX_KOTLIN_ARGUMENTS} arguments and this one takes {}: pass a \
                     record that holds them",
                    function.parameters.len()
                )));
            }
            let parameters = function
                .parameters
                .iter()
                .map(|p| Ok(Parameter { name: p.name.clone(), ty: reader.ty(&p.ty)? }))
                .collect::<Result<Vec<_>, String>>()
                .map_err(at)?;
            let returns = function.returns.as_ref().map(|t| reader.ty(t)).transpose().map_err(at)?.unwrap_or(Ty::Unit);
            functions.push(Function {
                name: function.name.clone(),
                js_name,
                is_async: function.is_async,
                parameters,
                returns,
                binding: Reader::binding(Some(rex)),
            });
        }
        let mut properties = Vec::new();
        for property in &module.properties {
            let js_name = property.js_name.clone().unwrap_or_else(|| property.name.clone());
            let Some(rex) = &property.rex else {
                java_script_only.push(js_name);
                continue;
            };
            let Some(getter) = &rex.getter else {
                java_script_only.push(js_name);
                continue;
            };
            let ty = reader.ty(&property.ty).map_err(|e| format!("{}.{}: {e}", module.name, property.name))?;
            properties.push(Property {
                name: property.name.clone(),
                js_name,
                ty,
                getter: Reader::binding(Some(getter)),
                setter: rex.setter.as_ref().map(|s| Reader::binding(Some(s))),
            });
        }
        let mut events = Vec::new();
        for event in &module.events {
            let payload = event
                .payload
                .as_ref()
                .map(|t| reader.ty(t))
                .transpose()
                .map_err(|e| format!("{}.{}: {e}", module.name, event.name))?;
            events.push(Event {
                name: event.name.clone(),
                js_name: event.js_name.clone().unwrap_or_else(|| event.name.clone()),
                payload: payload.unwrap_or(Ty::Unit),
                binding: Reader::binding(event.rex.as_ref()),
            });
        }
        let apple = match platform {
            Platform::Apple => Some(AppleModule {
                symbol: module_rex
                    .and_then(|r| r.symbol.clone())
                    .unwrap_or_else(|| format!("rex_apple_{}_vtable", module.name)),
                signature: module_rex
                    .and_then(|r| r.signature.clone())
                    .ok_or_else(|| format!("{}: no rex.signature", module.name))?,
            }),
            Platform::Android => None,
        };
        modules.push(Module {
            name: module.name.clone(),
            js_name: module.js_name.clone().unwrap_or_else(|| module.name.clone()),
            file: module.file.clone(),
            functions,
            properties,
            events,
            java_script_only,
            apple,
        });
    }

    Ok(Manifest { platform, modules, records, enums, unions })
}
