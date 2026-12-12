use std::collections::{BTreeMap, BTreeSet};
use std::fmt::Write;

use rex_decl::{codes, ConstantLanguage as Language, Declarations};
use syn::{ext::IdentExt, spanned::Spanned};

use crate::coded;

use super::evaluate::{key, Evaluator, Kind, Value};
use super::number::{Number, Numeric};

pub(crate) fn files(
    declarations: &Declarations,
    krate: &str,
    kotlin_package: &str,
    header: &str,
) -> Result<BTreeMap<String, String>, String> {
    let mut evaluator = Evaluator::new(declarations);
    let mut bodies: BTreeMap<Language, String> = BTreeMap::new();
    let mut names = BTreeSet::new();
    for constant in declarations.constants.iter().filter(|entry| !entry.languages.is_empty()) {
        let name = constant.item.ident.unraw().to_string();
        let value =
            evaluator.evaluate(constant).map_err(|error| error.within(key(constant)).in_file(&constant.file))?;
        for &language in &constant.languages {
            if !names.insert((language, name.clone())) {
                return Err(coded(
                    codes::OUTPUT_COLLISION,
                    &key(constant),
                    format!("two generated constants have the name {name} in {language:?}"),
                    "rename one constant",
                ));
            }
            let failure = |reason| {
                rex_decl::Diagnostic::new(
                    codes::CONSTANT_REPRESENTATION,
                    constant.item.expr.span(),
                    format!("{language:?} cannot export {name} exactly: {reason}"),
                )
                .within(key(constant))
                .help("choose a representable value or remove that language from the attribute")
                .in_file(&constant.file)
            };
            let literal = render(&value, language).map_err(failure)?;
            let body = bodies.entry(language).or_default();
            let indent = if language == Language::TypeScript { "" } else { "  " };
            if let Some(doc) = rex_decl::doc_text(&constant.item.attrs) {
                match language {
                    Language::Swift => {
                        for line in doc.lines() {
                            writeln!(body, "{indent}/// {line}").unwrap();
                        }
                    }
                    _ => {
                        writeln!(body, "{indent}/**").unwrap();
                        for line in doc.lines() {
                            writeln!(body, "{indent} * {}", line.replace("*/", "* /")).unwrap();
                        }
                        writeln!(body, "{indent} */").unwrap();
                    }
                }
            }
            match language {
                Language::TypeScript => {
                    if crate::typescript::parameter_name(&name) != name {
                        return Err(failure("the Rust name is reserved in TypeScript"));
                    }
                    let narrow = if matches!(value, Value::List(..) | Value::Record(_)) { " as const" } else { "" };
                    writeln!(body, "export const {name} = {literal}{narrow};").unwrap();
                }
                Language::Kotlin => {
                    let modifier = if matches!(value, Value::List(..) | Value::Record(_)) { "" } else { "const " };
                    let name = native_name(&name, rex_decl::names::KOTLIN_KEYWORDS);
                    let annotation = match &value {
                        Value::Number(ty, _) => format!(": {}", numeric_type(*ty, language)),
                        _ => String::new(),
                    };
                    writeln!(body, "{indent}{modifier}val {name}{annotation} = {literal}").unwrap();
                }
                Language::Swift => {
                    let name = native_name(&name, rex_decl::names::SWIFT_KEYWORDS);
                    writeln!(body, "{indent}public static let {name} = {literal}").unwrap();
                }
            }
        }
    }
    let object = format!("{}Constants", rex_decl::names::upper_camel(krate));
    let package = if kotlin_package.is_empty() { krate } else { kotlin_package };
    Ok(bodies
        .into_iter()
        .map(|(language, body)| match language {
            Language::TypeScript => ("typescript/constants.gen.ts".to_string(), format!("// {header}\n\n{body}")),
            Language::Kotlin => (
                format!("kotlin/{}/{object}.kt", package.replace('.', "/")),
                format!("// {header}\npackage {package}\n\nobject {object} {{\n{body}}}\n"),
            ),
            Language::Swift => {
                (format!("swift/{object}.swift"), format!("// {header}\n\npublic enum {object} {{\n{body}}}\n"))
            }
        })
        .collect())
}

fn native_name(name: &str, reserved: &[&str]) -> String {
    if reserved.contains(&name) {
        format!("`{name}`")
    } else {
        name.to_string()
    }
}

fn quoted(text: &str, language: Language) -> String {
    let mut result = String::from("\"");
    for c in text.chars() {
        match c {
            '"' => result.push_str("\\\""),
            '\\' => result.push_str("\\\\"),
            '\n' => result.push_str("\\n"),
            '\r' => result.push_str("\\r"),
            '\t' => result.push_str("\\t"),
            '$' if language == Language::Kotlin => result.push_str("\\$"),
            c if c.is_control() || matches!(c, '\u{2028}' | '\u{2029}') => {
                if language == Language::Swift {
                    write!(result, "\\u{{{:x}}}", c as u32).unwrap();
                } else {
                    write!(result, "\\u{:04x}", c as u32).unwrap();
                }
            }
            _ => result.push(c),
        }
    }
    result.push('"');
    result
}

fn render(value: &Value, language: Language) -> Result<String, &'static str> {
    match value {
        Value::Bool(value) => Ok(value.to_string()),
        Value::Text(value) => Ok(quoted(value, language)),
        Value::Number(ty, value) => number(*ty, *value, language),
        Value::List(element, items) => {
            let values = items.iter().map(|item| render(item, language)).collect::<Result<Vec<_>, _>>()?.join(", ");
            Ok(match language {
                Language::TypeScript => format!("[{values}]"),
                Language::Kotlin if items.is_empty() => format!("emptyList<{}>()", element_type(element, language)),
                Language::Kotlin => format!("listOf<{}>({values})", element_type(element, language)),
                Language::Swift if items.is_empty() => format!("[] as [{}]", element_type(element, language)),
                Language::Swift => format!("[{values}]"),
            })
        }
        Value::Record(fields) => {
            let mut values = Vec::new();
            for (name, value) in fields {
                let name = quoted(name, language);
                let value = render(value, language)?;
                values.push(if language == Language::Kotlin {
                    format!("{name} to {value}")
                } else {
                    format!("{name}: {value}")
                });
            }
            let values = values.join(", ");
            Ok(match language {
                Language::TypeScript => format!("{{ {values} }}"),
                Language::Kotlin => format!("mapOf<String, Any>({values})"),
                Language::Swift if fields.is_empty() => "[:] as [String: Any]".to_string(),
                Language::Swift => format!("[{values}] as [String: Any]"),
            })
        }
    }
}

fn element_type(kind: &Kind, language: Language) -> String {
    match (kind, language) {
        (Kind::Numeric(ty), _) => numeric_type(*ty, language),
        (Kind::Bool, Language::Kotlin) => "Boolean".into(),
        (Kind::Bool, _) => "Bool".into(),
        (Kind::Text, _) => "String".into(),
        (Kind::Record(_), Language::Kotlin) => "Map<String, Any>".into(),
        (Kind::Record(_), _) => "[String: Any]".into(),
        (Kind::List(element), Language::Kotlin) => format!("List<{}>", element_type(element, language)),
        (Kind::List(element), _) => format!("[{}]", element_type(element, language)),
    }
}

fn numeric_type(ty: Numeric, language: Language) -> String {
    match (language, ty) {
        (Language::Kotlin, Numeric::Signed(8)) => "Byte".into(),
        (Language::Kotlin, Numeric::Signed(16)) => "Short".into(),
        (Language::Kotlin, Numeric::Signed(32)) => "Int".into(),
        (Language::Kotlin, Numeric::Signed(_)) => "Long".into(),
        (Language::Kotlin, Numeric::Unsigned(8)) => "UByte".into(),
        (Language::Kotlin, Numeric::Unsigned(16)) => "UShort".into(),
        (Language::Kotlin, Numeric::Unsigned(32)) => "UInt".into(),
        (Language::Kotlin, Numeric::Unsigned(_)) => "ULong".into(),
        (_, Numeric::Float(32)) => "Float".into(),
        (_, Numeric::Float(_)) => "Double".into(),
        (_, Numeric::Signed(bits)) => format!("Int{bits}"),
        (_, Numeric::Unsigned(bits)) => format!("UInt{bits}"),
    }
}

fn number(ty: Numeric, value: Number, language: Language) -> Result<String, &'static str> {
    if let Number::Float(value) = value {
        let value = if language != Language::TypeScript && ty == Numeric::Float(32) {
            format!("{:?}", value as f32)
        } else {
            format!("{value:?}")
        };
        return Ok(match language {
            Language::Kotlin if ty == Numeric::Float(32) => format!("{value}f"),
            Language::Swift => format!("{}({value})", numeric_type(ty, language)),
            _ => value,
        });
    }
    let (literal, wide) = match value {
        Number::Signed(n) => (n.to_string(), n.unsigned_abs() > 1_u128 << 53),
        Number::Unsigned(n) => (n.to_string(), n > 1_u128 << 53),
        _ => unreachable!(),
    };
    if language == Language::TypeScript {
        return Ok(if wide { format!("{literal}n") } else { literal });
    }
    if language == Language::Swift {
        return Ok(format!("{}({literal})", numeric_type(ty, language)));
    }
    match value {
        Number::Signed(n) => {
            if i64::try_from(n).is_err() {
                return Err("the integer exceeds Kotlin's signed 64-bit range");
            }
            Ok(match ty {
                Numeric::Signed(8 | 16 | 32) if n == i32::MIN as i128 => "Int.MIN_VALUE".into(),
                Numeric::Signed(8 | 16 | 32) => literal,
                _ if n == i64::MIN as i128 => "Long.MIN_VALUE".into(),
                _ => format!("{literal}L"),
            })
        }
        Number::Unsigned(n) => {
            if u64::try_from(n).is_err() {
                return Err("the integer exceeds Kotlin's unsigned 64-bit range");
            }
            Ok(match ty {
                Numeric::Unsigned(8 | 16 | 32) => format!("{literal}u"),
                _ => format!("{literal}uL"),
            })
        }
        _ => unreachable!(),
    }
}
