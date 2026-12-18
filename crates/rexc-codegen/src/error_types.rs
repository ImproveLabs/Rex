use std::fmt::Write;

use crate::rust_types::{kotlin_identifier, lower_camel_ident, swift_identifier};
use crate::RustTypes;
use rexc_decl::names::lower_camel;
use rexc_decl::{ErrorCode, ErrorCodesDecl, MessagePart};

pub(crate) fn kotlin(types: &RustTypes, error: &ErrorCodesDecl) -> Result<String, String> {
    let mut body = String::new();
    let stem = error.name.strip_suffix("Error").unwrap_or(&error.name);
    for (index, variant) in error.variants.iter().enumerate() {
        if index != 0 {
            body.push('\n');
        }
        let class = format!("{stem}{}Exception", variant.name);
        let payload = format!("{class}Fields");
        let fields = variant
            .fields
            .iter()
            .map(|(name, ty)| Ok((kotlin_identifier(&lower_camel(name)), types.kotlin_type(ty)?)))
            .collect::<Result<Vec<_>, String>>()?;
        let payload_fields = fields.iter().filter(|(name, _)| name != "message").collect::<Vec<_>>();
        if !payload_fields.is_empty() {
            writeln!(body, "@Record\nprivate class {payload}(").unwrap();
            for (name, ty) in &payload_fields {
                writeln!(body, "  val {name}: {ty},").unwrap();
            }
            body.push_str(")\n\n");
        }
        writeln!(body, "class {class}(").unwrap();
        for (name, ty) in &fields {
            let keyword = if name == "message" { "override val" } else { "val" };
            writeln!(body, "  {keyword} {name}: {ty},").unwrap();
        }
        let message = message(variant, kotlin_identifier, kotlin_literal, |field| format!("{field}.toString()"));
        write!(body, ") : JavaScriptThrowable({message})").unwrap();
        if !payload_fields.is_empty() {
            body.push_str(", RexcErrorFields");
        }
        writeln!(body, " {{\n  override val code: String get() = {}", kotlin_literal(&variant.code)).unwrap();
        if !payload_fields.is_empty() {
            let values = payload_fields.iter().map(|(name, _)| name.as_str()).collect::<Vec<_>>().join(", ");
            writeln!(body, "  override fun rexcErrorFields(): ByteArray = RexcErrorFields.encode({payload}({values}))")
                .unwrap();
        }
        body.push_str("}\n");
    }
    Ok(body)
}

pub(crate) fn swift(header: &str, error: &ErrorCodesDecl) -> String {
    let mut out = format!(
        "// {header}\nimport Foundation\nimport RexcCore\n\nnonisolated public enum {}: RexcErrorFields {{\n",
        error.name
    );
    for variant in &error.variants {
        let case = case_name(variant);
        let fields = variant
            .fields
            .iter()
            .map(|(name, ty)| format!("{}: {}", swift_identifier(&lower_camel(name)), RustTypes::swift_type(ty)))
            .collect::<Vec<_>>();
        if fields.is_empty() {
            writeln!(out, "  case {case}").unwrap();
        } else {
            writeln!(out, "  case {case}({})", fields.join(", ")).unwrap();
        }
    }
    out.push_str("\n  public var code: String {\n    switch self {\n");
    for variant in &error.variants {
        writeln!(out, "    case .{}: return {}", case_name(variant), swift_literal(&variant.code)).unwrap();
    }
    out.push_str("    }\n  }\n\n  public var description: String {\n    switch self {\n");
    for variant in &error.variants {
        let binds = |name: &str| {
            if variant.fields.iter().any(|(field, _)| field == "message") {
                return name == "message";
            }
            variant.template.iter().any(|part| matches!(part, MessagePart::Field(field) if field == name))
        };
        let pattern = swift_pattern(variant, binds);
        let message = if variant.fields.iter().any(|(name, _)| name == "message") {
            swift_binding("message")
        } else {
            message(variant, swift_binding, swift_literal, |name| format!("String(describing: {name})"))
        };
        writeln!(out, "    case {pattern}: return {message}").unwrap();
    }
    out.push_str(
        "    }\n  }\n\n  public func rexcEncodeErrorFields(into writer: inout RexcWriter) {\n    switch self {\n",
    );
    for variant in &error.variants {
        let pattern = swift_pattern(variant, |name| name != "message");
        writeln!(out, "    case {pattern}:").unwrap();
        if variant.fields.iter().all(|(name, _)| name == "message") {
            out.push_str("      break\n");
        }
        for (name, _) in variant.fields.iter().filter(|(name, _)| name != "message") {
            writeln!(out, "      {}.rexcEncode(into: &writer)", swift_binding(&lower_camel(name))).unwrap();
        }
    }
    out.push_str("    }\n  }\n}\n");
    out
}

fn case_name(variant: &ErrorCode) -> String {
    swift_identifier(&lower_camel_ident(&variant.name))
}

fn swift_pattern(variant: &ErrorCode, use_field: impl Fn(&str) -> bool) -> String {
    let case = case_name(variant);
    if !variant.fields.iter().any(|(name, _)| use_field(name)) {
        return format!(".{case}");
    }
    let values = variant
        .fields
        .iter()
        .map(|(name, _)| if use_field(name) { swift_binding(&lower_camel(name)) } else { "_".into() })
        .collect::<Vec<_>>();
    format!("let .{case}({})", values.join(", "))
}

fn swift_binding(name: &str) -> String {
    format!("__rexc_{name}")
}

fn message(
    variant: &ErrorCode,
    identifier: impl Fn(&str) -> String,
    literal: impl Fn(&str) -> String,
    field_text: impl Fn(&str) -> String,
) -> String {
    if variant.fields.iter().any(|(name, _)| name == "message") {
        return "message".into();
    }
    if variant.template.is_empty() {
        return literal(&variant.message);
    }
    variant
        .template
        .iter()
        .map(|part| match part {
            MessagePart::Text(value) => literal(value),
            MessagePart::Field(field) => field_text(&identifier(&lower_camel(field))),
        })
        .collect::<Vec<_>>()
        .join(" + ")
}

fn swift_literal(value: &str) -> String {
    let mut out = String::from("\"");
    for ch in value.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            ch if ch.is_control() => write!(out, "\\u{{{:x}}}", ch as u32).unwrap(),
            ch => out.push(ch),
        }
    }
    out.push('"');
    out
}

fn kotlin_literal(value: &str) -> String {
    serde_json::to_string(value).unwrap().replace('$', "\\$")
}
