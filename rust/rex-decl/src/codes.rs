//! The codes of every declaration error (REX.md, "Diagnostics"): `REX01xx` declaration structure, `REX02xx` types,
//! `REX03xx` names, `REX04xx` generated output and configuration. Codes are stable; [`describe`] is what
//! `rex-codegen explain` prints.

pub const SYNTAX: &str = "REX0100";
pub const MODULE_SHAPE: &str = "REX0101";
pub const MEMBER_SHAPE: &str = "REX0102";
pub const ATTRIBUTE: &str = "REX0103";
pub const EVENT_SHAPE: &str = "REX0104";
pub const CONDITIONAL: &str = "REX0105";
pub const ARITY: &str = "REX0107";
pub const PROPERTY_SHAPE: &str = "REX0108";
pub const TYPE_SHAPE: &str = "REX0109";

pub const NO_FORM: &str = "REX0201";
pub const UNKNOWN_TYPE: &str = "REX0202";
pub const BORROWING: &str = "REX0203";
pub const NO_KOTLIN_WIDTH: &str = "REX0204";
pub const NO_KOTLIN_TYPE: &str = "REX0205";
pub const CLOSURE_POSITION: &str = "REX0206";
pub const MAP_KEY: &str = "REX0207";
pub const NO_KOTLIN_SLOT: &str = "REX0209";
pub const JAVASCRIPT_UNION: &str = "REX0210";

pub const DUPLICATE_TYPE: &str = "REX0301";
pub const DUPLICATE_MEMBER: &str = "REX0302";
pub const RESERVED_NAME: &str = "REX0303";

/// Every code with its description.
pub const ALL: &[(&str, &str)] = &[
    (SYNTAX, "The source is not Rust that parses."),
    (MODULE_SHAPE, "A module trait is not generic, has no supertraits, and declares methods only."),
    (
        MEMBER_SHAPE,
        "A member takes `&self`, names its parameters, has no body, and is not generic, unsafe or variadic.",
    ),
    (ATTRIBUTE, "An attribute or attribute argument Rex does not know, or a value it does not take."),
    (EVENT_SHAPE, "An event (`#[rex(event)]`) has no receiver, at most one payload parameter, and no result."),
    (CONDITIONAL, "A declaration under `#[cfg]`: target a platform with `#[rex(android)]` or `#[rex(apple)]`."),
    (ARITY, "A member takes at most 8 parameters and a closure at most 8 arguments: past that, declare a record."),
    (PROPERTY_SHAPE, "A property (`#[rex(get)]`) takes no parameters, returns its value, and is not async."),
    (TYPE_SHAPE, "A record has named fields, an enum unit variants, and neither is generic."),
    (NO_FORM, "The type has no Kotlin, Swift and JavaScript form."),
    (UNKNOWN_TYPE, "A named type that no Rex derive declares in the crate or a Rex crate it depends on."),
    (BORROWING, "Parameters borrow (`&str`, `&[T]`, `&Record`); results and nested types are owned; never `&mut`."),
    (NO_KOTLIN_WIDTH, "`i8`, `i16` and `u64` have no Kotlin slot Rust can fill: use `i32` or `i64`."),
    (NO_KOTLIN_TYPE, "`rex::Url` and `rex::Date` have no Kotlin form: pass a string or milliseconds."),
    (CLOSURE_POSITION, "A closure is a member's parameter only: never optional, nested, a result or a field."),
    (MAP_KEY, "A map's keys are strings."),
    (NO_KOTLIN_SLOT, "An optional `rex::RexBuffer` has no Kotlin slot Rust can fill: pass an empty buffer for none."),
    (JAVASCRIPT_UNION, "A member JavaScript calls reaches a union JavaScript cannot tell the cases of apart."),
    (DUPLICATE_TYPE, "Two declared types in one crate share a name: Kotlin, Swift and TypeScript have no paths."),
    (DUPLICATE_MEMBER, "Two members or events of a module would share a name in Rust, Kotlin, Swift or JavaScript."),
    (RESERVED_NAME, "A name the generated API uses itself, or a keyword: rename it with `#[rex(name = \"...\")]`."),
];

/// The description of `code`.
pub fn describe(code: &str) -> Option<&'static str> {
    ALL.iter().find(|(c, _)| *c == code).map(|(_, d)| *d)
}
