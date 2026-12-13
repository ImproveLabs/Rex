/// A normal Rust constant also exported by the generator.
#[rex::constant(typescript, kotlin, swift)]
pub const EXPORTED: u32 = 1 << 6;

#[rex::constant(typescript, name = "PACK_MANIFEST")]
pub const MANIFEST: &[(&str, Option<usize>)] = &[("first", Some(7)), ("second", None)];

const USED_IN_RUST: u32 = EXPORTED + 1;

#[test]
fn the_attribute_leaves_the_rust_constant_intact() {
    assert_eq!(USED_IN_RUST, 65);
    assert_eq!(MANIFEST, &[("first", Some(7)), ("second", None)]);
}
