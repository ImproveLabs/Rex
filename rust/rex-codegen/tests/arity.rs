//! Arity limits fail generation, saying to pass a record, instead of generating code that fails later: a closure
//! takes at most eight arguments on any platform (Rust's `Args` tuples, a Kotlin lambda's limit), and a Kotlin member
//! at most eight (Expo's `Trampoline.MAX_ARGUMENTS`). The Swift macro and the Kotlin compiler plugin refuse the same
//! declarations first; this is the check for a manifest that reaches rex-codegen anyway.

const REX_TEST: &str = include_str!("../../../android/rex-test/manifest/rex-test.scan-exports.json");

/// The manifest with `edit` applied to the first `from` after member `twice`: `(f: (Int) -> Int, x: Int) -> Int`.
fn edit_twice(from: &str, to: &str) -> String {
    // Compact, so the edits below match whatever layout the checked-in file has.
    let manifest = serde_json::to_string(&serde_json::from_str::<serde_json::Value>(REX_TEST).unwrap()).unwrap();
    let at = manifest.find(r#""name":"twice""#).expect("the manifest declares twice");
    let (head, tail) = manifest.split_at(at);
    assert!(tail.contains(from), "twice has no {from}");
    format!("{head}{}", tail.replacen(from, to, 1))
}

fn ints(count: usize, named: bool) -> String {
    (0..count)
        .map(|i| {
            let ty = r#"{"kind":"primitive","name":"Int"}"#;
            if named {
                format!(r#"{{"name":"x{i}","type":{ty}}}"#)
            } else {
                ty.to_string()
            }
        })
        .collect::<Vec<_>>()
        .join(",")
}

#[test]
fn a_closure_of_eight_arguments_generates_and_one_of_nine_fails_naming_the_fix() {
    let closure = r#""parameters":[{"kind":"primitive","name":"Int"}]"#;
    let eight = edit_twice(closure, &format!(r#""parameters":[{}]"#, ints(8, false)));
    let generated = rex_codegen::generate(&[&eight]).unwrap();
    assert!(
        generated.contains("f: &rex::Closure<(i32, i32, i32, i32, i32, i32, i32, i32), i32>"),
        "the eight-argument closure is missing"
    );

    let nine = edit_twice(closure, &format!(r#""parameters":[{}]"#, ints(9, false)));
    let error = rex_codegen::generate(&[&nine]).unwrap_err();
    assert!(
        error.contains("RexTestModule.twice: a closure takes at most 8 arguments and this one takes 9: pass a record"),
        "{error}"
    );
}

#[test]
fn a_kotlin_member_of_nine_arguments_fails_naming_the_fix() {
    let x = r#"{"name":"x","type":{"kind":"primitive","name":"Int"}}"#;
    // `f` and eight more: nine in all.
    let nine = edit_twice(x, &ints(8, true));
    let error = rex_codegen::generate(&[&nine]).unwrap_err();
    assert!(
        error.contains("twice: a Kotlin member takes at most 8 arguments and this one takes 9: pass a record"),
        "{error}"
    );
}
