//! The codes of every declaration error (REX.md, "Diagnostics"): `REX01xx` declaration structure, `REX02xx` types,
//! `REX03xx` names, `REX04xx` generated output and configuration. Codes are stable; [`describe`] is what
//! `rex-codegen explain` prints.

pub const SYNTAX: &str = "REX0100";
pub const MODULE_SHAPE: &str = "REX0101";
pub const MEMBER_SHAPE: &str = "REX0102";
pub const ATTRIBUTE: &str = "REX0103";
pub const EVENT_SHAPE: &str = "REX0104";
pub const CONDITIONAL: &str = "REX0105";
pub const MACRO_EXPANSION: &str = "REX0106";
pub const ARITY: &str = "REX0107";
pub const PROPERTY_SHAPE: &str = "REX0108";
pub const TYPE_SHAPE: &str = "REX0109";
pub const RUST_MODULE: &str = "REX0110";
pub const RUST_FUNCTION: &str = "REX0111";
pub const RUST_RESULT: &str = "REX0211";
pub const UNION_TAG: &str = "REX0212";
pub const TAGGED_CASE: &str = "REX0213";
pub const ERROR_CODES: &str = "REX0214";
pub const UNION_JS_SHAPES: &str = "REX0215";

pub const NO_FORM: &str = "REX0201";
pub const UNKNOWN_TYPE: &str = "REX0202";
pub const BORROWING: &str = "REX0203";
pub const NO_KOTLIN_WIDTH: &str = "REX0204";
pub const NO_KOTLIN_TYPE: &str = "REX0205";
pub const CLOSURE_POSITION: &str = "REX0206";
pub const MAP_KEY: &str = "REX0207";
pub const NO_KOTLIN_SLOT: &str = "REX0209";
pub const JAVASCRIPT_UNION: &str = "REX0210";
pub const SHARED_REF_POSITION: &str = "REX0220";

pub const DUPLICATE_TYPE: &str = "REX0301";
pub const DUPLICATE_MEMBER: &str = "REX0302";
pub const RESERVED_NAME: &str = "REX0303";

pub const SHARED_PACKAGE: &str = "REX0401";
pub const STALE: &str = "REX0402";
pub const PACKAGE: &str = "REX0403";
pub const OUTPUT_COLLISION: &str = "REX0404";
pub const CONSTANT_ATTRIBUTE: &str = "REX0112";
pub const MODULE_FILE: &str = "REX0113";
pub const CONSTANT_EXPRESSION: &str = "REX0216";
pub const CONSTANT_OVERFLOW: &str = "REX0217";
pub const CONSTANT_REPRESENTATION: &str = "REX0218";
pub const LIFETIME_POSITION: &str = "REX0219";
pub const AUDIENCE_CONFLICT: &str = "REX0114";
pub const SERVICE_SHAPE: &str = "REX0115";
pub const PROVIDER_SHAPE: &str = "REX0116";
pub const START_SHAPE: &str = "REX0117";
pub const INSTALLED_SHAPE: &str = "REX0118";

/// Every code with its description.
pub const ALL: &[(&str, &str)] = &[
    (LIFETIME_POSITION, "Use Arc<Object> in supported containers and pass each listener as a direct Box<dyn Listener> or Arc<dyn Listener> parameter."),
    (CONSTANT_ATTRIBUTE, "A public constant lists one or more of typescript, kotlin and swift."),
    (MODULE_FILE, "A Rex module is written in the crate's src/rex.rs."),
    (CONSTANT_EXPRESSION, "A constant uses an unsupported value, reference or expression."),
    (CONSTANT_OVERFLOW, "A numeric constant overflows its Rust type or uses invalid arithmetic."),
    (CONSTANT_REPRESENTATION, "An output language cannot represent the constant exactly."),
    (SYNTAX, "The source is not Rust that parses."),
    (MODULE_SHAPE, "A module trait is not generic, has no supertraits, and declares methods only."),
    (
        MEMBER_SHAPE,
        "A member takes `&self`, names its parameters, has no body, and is not generic, unsafe or variadic.",
    ),
    (ATTRIBUTE, "An attribute or attribute argument Rex does not know, or a value it does not take."),
    (
        SERVICE_SHAPE,
        "A service (`#[rex::service]`) is a public, non-generic `Send + Sync` trait whose methods take `&self` and \
         `dyn Trait` can call: not generic, not async, and naming neither `Self` nor `impl Trait` outside the receiver.",
    ),
    (
        PROVIDER_SHAPE,
        "A provider (`#[rex::provide]`) is `impl Service for Type` on a public, non-generic type named alone, which \
         implements `Default`, with the service trait named by its path or imported by name.",
    ),
    (
        START_SHAPE,
        "A start hook (`#[rex::start]`) is a public function, re-exported at the crate root, that takes nothing, \
         returns nothing, and is not generic, async, unsafe, extern or const.",
    ),
    (AUDIENCE_CONFLICT, "A declaration is marked both `rs` and `js`, or a member conflicts with its module's audience."),
    (EVENT_SHAPE, "An event (`#[rex(event)]`) has no receiver, at most one payload parameter, and no result."),
    (INSTALLED_SHAPE, "An installed closure (`#[rex(installed)]`) has no receiver, no result, and one or more owned `rex::Closure` or `rex::AsyncClosure` parameters."),
    (CONDITIONAL, "A conditional Rex declaration or attribute, including a cfg-gated type a member uses: declare it unconditionally. Target a platform with `#[rex(android)]` or `#[rex(apple)]` on a member."),
    (
        MACRO_EXPANSION,
        "A declaration another macro produced: the generator reads source files, so write the declaration out.",
    ),
    (ARITY, "A member takes at most 8 parameters and a closure at most 8 arguments: past that, declare a record."),
    (PROPERTY_SHAPE, "A property (`#[rex(get)]`) takes no parameters, returns its value, and is not async."),
    (TYPE_SHAPE, "A record has named fields, an enum unit variants, and neither is generic."),
    (RUST_MODULE, "A Rust-implemented module or object is an inherent impl of a concrete named type."),
    (RUST_FUNCTION, "Use safe Rust exports with named parameters and concrete types. Object and synchronous listener methods take &self."),
    (RUST_RESULT, "A fallible Rust export declares `Result<T, E>`, with a named `E` that implements `rex::ErrorCodes`."),
    (UNION_TAG, "Set a union's JavaScript discriminator with one non-empty `#[rex(tag = \"kind\")]` on the enum."),
    (TAGGED_CASE, "A tagged union case has named fields or carries one record, and cannot reuse the tag as a field name."),
    (ERROR_CODES, "A declared error enum uses unit or named-field variants with distinct, non-empty `#[rex(code = \"…\")]` values."),
    (UNION_JS_SHAPES, "One union reaches JavaScript through both a Rust implementation and a platform implementation. Give each shape a separate union or keep the platform member Rust-only."),
    (NO_FORM, "The type has no Kotlin, Swift and JavaScript form."),
    (UNKNOWN_TYPE, "A named type that no Rex derive declares in the crate or a Rex crate it depends on."),
    (BORROWING, "Parameters borrow (`&str`, `&[T]`, `&Record`); results and nested types are owned; never `&mut`."),
    (NO_KOTLIN_WIDTH, "`i8`, `i16` and `u64` have no Kotlin slot Rust can fill: use `i32` or `i64`."),
    (NO_KOTLIN_TYPE, "`rex::Url` and `rex::Date` have no Kotlin form: pass a string or milliseconds."),
    (CLOSURE_POSITION, "Pass a closure as a separate borrowed member parameter. Keep any accompanying data in a record."),
    (MAP_KEY, "A map's keys are strings."),
    (NO_KOTLIN_SLOT, "Android buffer slots require a non-null buffer. Write `&rex::RexBuffer` for a parameter or `rex::RexBuffer` for a result, and use an empty buffer for absence if the API reserves that value."),
    (JAVASCRIPT_UNION, "A member JavaScript calls reaches a union JavaScript cannot tell the cases of apart."),
    (
        SHARED_REF_POSITION,
        "A `rex::SharedRef` is a member's parameter or result, or an optional one: never inside another type, and \
         only a synchronous closure takes or returns one.",
    ),
    (DUPLICATE_TYPE, "Two Rex types share a name in the same output namespace, or an unqualified reference has more than one declaring crate."),
    (DUPLICATE_MEMBER, "Two members or events of a module would share a name in Rust, Kotlin, Swift or JavaScript."),
    (RESERVED_NAME, "A name the generated API uses itself, or a keyword: rename it with `#[rex(name = \"...\")]`."),
    (
        SHARED_PACKAGE,
        "Kotlin modules of several packages reach one type or closure: name the package it goes to with \
         `kotlin-package` in `[package.metadata.rex]`.",
    ),
    (STALE, "`generated/` is not what the declarations produce: run `rex-codegen generate` and commit the result."),
    (
        PACKAGE,
        "The crate cannot be read: `cargo metadata` fails, it has no library target, or `[package.metadata.rex]` \
         holds a key or value Rex does not know.",
    ),
    (OUTPUT_COLLISION, "Generated files or exported names collide: choose distinct destinations or export names."),
];

/// The description of `code`.
pub fn describe(code: &str) -> Option<&'static str> {
    ALL.iter().find(|(c, _)| *c == code).map(|(_, d)| *d)
}
