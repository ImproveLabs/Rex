use rex::Encode;

#[derive(Debug, PartialEq, rex::Record)]
pub struct Tree {
    pub children: Vec<Tree>,
    pub number: u32,
}

#[test]
fn recursive_fields_retain_their_binary_codec() {
    let value = Tree { children: vec![Tree { children: vec![], number: 7 }], number: 42 };
    let mut writer = rex::Writer::new();
    value.encode(&mut writer);
    assert_eq!(rex::decode_all::<Tree>(&writer.into_bytes()).unwrap(), value);
    assert_eq!(rex::wire::Text::of::<Tree>(), "Tree{children:[Tree],number:u32}");
}
