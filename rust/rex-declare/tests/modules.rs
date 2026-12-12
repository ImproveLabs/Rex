use rex_declare::{read_file, Ty, TypeRef};

const SOURCE: &str = r#"
/// Where a counter starts.
pub struct Start { pub at: i32, pub label: Option<String> }

pub enum Step { One, Ten }

/// Counts.
#[rex::module(name = "Counter")]
pub trait Counter {
    /// Adds `by`.
    fn add(&self, by: i32) -> i32;
    fn reset(&self, start: &Start) -> rex::Result<()>;
    async fn slowly(&self, steps: &[Step]) -> Vec<u8>;
    fn watch(&self, handler: &rex::Closure<(i32, String), bool>);
    #[event]
    fn changed(&self, value: i32);
}
"#;

#[test]
fn a_trait_reads_as_its_members_with_their_types() {
    let declarations = read_file(SOURCE, "module").unwrap();
    assert_eq!(declarations.types.len(), 2);
    let [module] = &declarations.modules[..] else { panic!("one module") };
    assert_eq!(module.name, "Counter");
    assert_eq!(module.doc.as_deref(), Some("Counts."));
    assert_eq!(module.attrs[0].value("name"), Some("Counter"));
    let names: Vec<_> = module.members.iter().map(|m| m.name.as_str()).collect();
    assert_eq!(names, ["add", "reset", "slowly", "watch", "changed"]);

    let add = &module.members[0];
    assert_eq!(add.doc.as_deref(), Some("Adds `by`."));
    assert_eq!(add.parameters[0].ty, TypeRef::Scalar("i32"));
    assert_eq!(add.returns, TypeRef::Scalar("i32"));
    assert_eq!(module.members[1].returns, TypeRef::Unit);
    assert!(module.members[2].is_async);
    assert_eq!(module.members[2].returns, TypeRef::Bytes);
    assert!(module.members[4].attrs.iter().any(|a| a.name == "event"));

    let resolve = |ty: &TypeRef| declarations.resolve(ty, module.span).unwrap();
    assert_eq!(resolve(&module.members[1].parameters[0].ty), Ty::Record("Start".into()));
    assert_eq!(resolve(&module.members[2].parameters[0].ty), Ty::List(Box::new(Ty::Enum("Step".into()))));
    assert_eq!(
        resolve(&module.members[3].parameters[0].ty),
        Ty::Function { parameters: vec![Ty::I32, Ty::String], result: Box::new(Ty::Bool), is_async: false }
    );
}

#[test]
fn what_a_member_cannot_be_is_an_error_at_its_line() {
    let error = |body: &str| {
        let source = format!("#[rex::module]\npub trait M {{\n{body}\n}}\n");
        read_file(&source, "module").err().unwrap_or_else(|| panic!("no error for {body}")).to_string()
    };
    assert_eq!(
        error("    fn f(&mut self);"),
        "3:10: `f` takes `&self`: a module is shared, so a member never takes it by value or `&mut`"
    );
    assert_eq!(
        error("    fn f(&self) {}"),
        "3:17: `f` has a body: a member is declared here and implemented in Kotlin or Swift"
    );
    assert_eq!(error("    fn f<T>(&self, t: T);"), "3:9: `f` is generic: a member has one signature on every platform");
    assert_eq!(
        error("    fn f(&self, n: usize);"),
        "3:20: `usize` has no Kotlin or Swift form: use a fixed-width integer or a String"
    );
    assert!(error("    fn f(&self) -> rex::Closure<(), ()>;")
        .starts_with("3:20: `rex :: Closure < () , () >`: a closure is a parameter only"));
    assert_eq!(
        error("    type T;"),
        "3:5: a module trait declares methods only: an associated type or constant has no Kotlin or Swift form"
    );

    let source = "#[rex::module]\npub trait M {\n    fn f(&self, s: Missing);\n}\n";
    let declarations = read_file(source, "module").unwrap();
    let member = &declarations.modules[0].members[0];
    let error = declarations.resolve(&member.parameters[0].ty, member.parameters[0].span).unwrap_err();
    assert_eq!(
        error.in_file("lib.rs"),
        "lib.rs:3:17: `Missing` is not a record, enum or union the declarations name: declare it in the types file"
    );
}
