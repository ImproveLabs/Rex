//! How a member binds on Android, worked out from its declared types instead of read from the compiler plugin's
//! manifest: the JNI shape (which value rides which slot, DESIGN.md "Calls"), the canonical text in Kotlin's names,
//! and the fingerprint the plugin stamps from them (`RexSurface.kt`: `rexFingerprint`). A module declared in Rust
//! binds with these, so generating its Rust needs no Kotlin compile; the plugin still stamps its own, and a
//! disagreement fails at bind (`ERR_REX_DRIFT`), naming the member.
//!
//! The rules are the plugin's `TransportPolicy` with no `@BufferMode`: a non-null scalar rides its slot; a string
//! rides the buffer as an argument and its slot as a result; a byte array, a Rex buffer, a platform object and a
//! closure ride their own slots; every other value rides the buffer. Where the plugin would leave a value in a slot
//! Rust cannot fill (`L`: a nullable byte array, a byte or a short), the declaration's Kotlin pins the buffer
//! instead, and so does this ([`pins_buffer`]).

use crate::model::{Manifest, Ty};

/// A member's Android binding: what `rex$ExpoModulesV2()` lists for it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct KotlinBinding {
    pub shape: String,
    /// The canonical text, in Kotlin's names.
    pub signature: String,
    pub fingerprint: String,
}

/// A function's binding: its parameters and result as declared, async when it suspends.
pub fn function(parameters: &[Ty], returns: &Ty, is_async: bool, manifest: &Manifest) -> Result<KotlinBinding, String> {
    let mut shape = String::new();
    if is_async {
        shape.push('a');
    }
    shape.push('(');
    for parameter in parameters {
        shape.push(argument_code(parameter)?);
    }
    shape.push(')');
    shape.push(if is_async {
        if *returns == Ty::Unit {
            'V'
        } else {
            'b'
        }
    } else {
        result_code(returns)?
    });
    let arguments: Vec<String> = parameters.iter().map(|p| canonical(p, manifest)).collect();
    let signature =
        format!("{}({})->{}", if is_async { "async " } else { "" }, arguments.join(","), canonical(returns, manifest));
    let fingerprint = fingerprint(&format!("{shape}|{signature}"));
    Ok(KotlinBinding { shape, signature, fingerprint })
}

/// An event's binding: no shape, the payload's canonical text.
pub fn event(payload: &Ty, manifest: &Manifest) -> KotlinBinding {
    let signature = canonical(payload, manifest);
    let fingerprint = fingerprint(&format!("event|{signature}"));
    KotlinBinding { shape: String::new(), signature, fingerprint }
}

/// Whether the declaration's Kotlin must pin `ty` to the buffer (`@BufferMode`), because the plugin's own choice
/// would leave it in a slot Rust cannot fill.
pub fn pins_buffer(ty: &Ty) -> bool {
    matches!(ty, Ty::Optional(inner) if matches!(**inner, Ty::Bytes))
}

fn scalar_code(ty: &Ty) -> Option<char> {
    Some(match ty {
        Ty::Bool => 'Z',
        Ty::I32 | Ty::U8 | Ty::U16 => 'I',
        Ty::I64 | Ty::U32 => 'J',
        Ty::F32 => 'F',
        Ty::F64 => 'D',
        _ => return None,
    })
}

fn argument_code(ty: &Ty) -> Result<char, String> {
    if let Some(code) = scalar_code(ty) {
        return Ok(code);
    }
    Ok(match ty {
        Ty::I8 | Ty::I16 | Ty::U64 => return Err(no_slot(ty)),
        Ty::Unit => return Err("a parameter is never `()`".into()),
        Ty::Bytes => 'B',
        Ty::Buffer => 'X',
        Ty::SharedRef(_) => 'P',
        Ty::Optional(inner) if matches!(**inner, Ty::SharedRef(_)) => 'P',
        Ty::Optional(inner) if matches!(**inner, Ty::Buffer) => return Err(no_slot(ty)),
        Ty::Function { .. } => 'f',
        _ => 'b',
    })
}

fn result_code(ty: &Ty) -> Result<char, String> {
    if let Some(code) = scalar_code(ty) {
        return Ok(code);
    }
    Ok(match ty {
        Ty::I8 | Ty::I16 | Ty::U64 => return Err(no_slot(ty)),
        Ty::Unit => 'V',
        Ty::String => 'S',
        Ty::Optional(inner) if matches!(**inner, Ty::String) => 'S',
        Ty::Bytes => 'B',
        Ty::Buffer => 'X',
        Ty::SharedRef(_) => 'P',
        Ty::Optional(inner) if matches!(**inner, Ty::SharedRef(_)) => 'P',
        Ty::Optional(inner) if matches!(**inner, Ty::Buffer) => return Err(no_slot(ty)),
        Ty::Function { .. } => return Err("a closure is a parameter only".into()),
        _ => 'b',
    })
}

fn no_slot(ty: &Ty) -> String {
    match ty {
        Ty::I8 | Ty::I16 => "an `i8` or `i16` member value has no Kotlin slot Rust can fill: take an `i32`".into(),
        Ty::U64 => "a `u64` has no Kotlin form: take an `i64`, or a String for values past i64::MAX".into(),
        _ => {
            "an optional Rex buffer has no Kotlin slot Rust can fill: take the buffer, and an empty one for none".into()
        }
    }
}

/// The canonical text of a type in Kotlin's names, as the plugin writes it: records `Name{field:T}` (`=` for a field
/// with a default), enums `Name{raw|raw}`, unions `Name(tag:T|tag:tag)`, and a type inside itself by name only.
pub fn canonical(ty: &Ty, manifest: &Manifest) -> String {
    let mut out = String::new();
    write(&mut out, ty, manifest, &mut Vec::new());
    out
}

fn write(out: &mut String, ty: &Ty, manifest: &Manifest, open: &mut Vec<String>) {
    match ty {
        Ty::Bool => out.push_str("Boolean"),
        Ty::I8 => out.push_str("Byte"),
        Ty::I16 => out.push_str("Short"),
        Ty::I32 | Ty::U8 | Ty::U16 => out.push_str("Int"),
        Ty::I64 | Ty::U32 | Ty::U64 => out.push_str("Long"),
        Ty::F32 => out.push_str("Float"),
        Ty::F64 => out.push_str("Double"),
        Ty::String => out.push_str("String"),
        Ty::Bytes => out.push_str("ByteArray"),
        Ty::Url => out.push_str("Url"),
        Ty::Date => out.push_str("Date"),
        Ty::Unit => out.push_str("Unit"),
        Ty::Buffer => out.push_str("RexBuffer"),
        Ty::SharedRef(class) => {
            out.push_str("SharedRef<");
            out.push_str(class);
            out.push('>');
        }
        Ty::Activity => out.push_str("ActivityId{value:Int}"),
        Ty::Optional(inner) => {
            write(out, inner, manifest, open);
            out.push('?');
        }
        Ty::List(inner) => {
            out.push_str("List<");
            write(out, inner, manifest, open);
            out.push('>');
        }
        Ty::Map(inner) => {
            out.push_str("Map<String,");
            write(out, inner, manifest, open);
            out.push('>');
        }
        Ty::Function { parameters, result, is_async } => {
            if *is_async {
                out.push_str("suspend ");
            }
            out.push_str("fn(");
            for (index, parameter) in parameters.iter().enumerate() {
                if index > 0 {
                    out.push(',');
                }
                write(out, parameter, manifest, open);
            }
            out.push_str(")->");
            write(out, result, manifest, open);
        }
        Ty::Record(name) => {
            out.push_str(name);
            if open.contains(name) {
                return;
            }
            let Some(record) = manifest.records.iter().find(|r| r.name == *name) else { return };
            open.push(name.clone());
            out.push('{');
            for (index, field) in record.fields.iter().enumerate() {
                if index > 0 {
                    out.push(',');
                }
                out.push_str(&field.name);
                out.push(if field.optional_on_wire { '=' } else { ':' });
                write(out, &field.ty, manifest, open);
            }
            out.push('}');
            open.pop();
        }
        Ty::Enum(name) => {
            out.push_str(name);
            if let Some(enumeration) = manifest.enums.iter().find(|e| e.name == *name) {
                let raws: Vec<&str> = enumeration.cases.iter().map(|(_, raw)| raw.as_str()).collect();
                out.push('{');
                out.push_str(&raws.join("|"));
                out.push('}');
            }
        }
        Ty::Union(name) => {
            out.push_str(name);
            if open.contains(name) {
                return;
            }
            let Some(union) = manifest.unions.iter().find(|u| u.name == *name) else { return };
            open.push(name.clone());
            out.push('(');
            for (index, (member, ty)) in union.members.iter().enumerate() {
                if index > 0 {
                    out.push('|');
                }
                out.push_str(member);
                out.push(':');
                match ty {
                    Some(ty) => write(out, ty, manifest, open),
                    None => out.push_str("tag"),
                }
            }
            out.push(')');
            open.pop();
        }
    }
}

/// The plugin's one fingerprint function: FNV-1a, 64 bits, as 16 hex digits.
pub fn fingerprint(text: &str) -> String {
    let mut hash: u64 = 0xcbf29ce484222325;
    for byte in text.bytes() {
        hash ^= byte as u64;
        hash = hash.wrapping_mul(0x100000001b3);
    }
    format!("{hash:016x}")
}
