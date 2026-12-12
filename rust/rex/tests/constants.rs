/// A normal Rust constant also exported by the generator.
#[rex::constant(typescript, kotlin, swift)]
pub const EXPORTED: u32 = 1 << 6;

const USED_IN_RUST: u32 = EXPORTED + 1;

#[test]
fn the_attribute_leaves_the_rust_constant_intact() {
    assert_eq!(USED_IN_RUST, 65);
}
