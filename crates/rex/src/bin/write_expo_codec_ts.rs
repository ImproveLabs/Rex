//! Copies `assets/expo_codec.ts` into the Node web host after verifying wire layout against `codec.rs`.
use rex::codec::{decode_all, Date, Encode, Writer};
use std::path::PathBuf;

fn main() {
    verify_wire_layout();
    let manifest = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
    let source = manifest.join("assets/expo_codec.ts");
    let out = manifest.join("../../hosts/node/src/web/codec.gen.ts");
    if let Some(parent) = out.parent() {
        std::fs::create_dir_all(parent).expect("create codec output dir");
    }
    let body = std::fs::read_to_string(&source).expect("read expo_codec.ts asset");
    std::fs::write(&out, body).expect("write codec.gen.ts");
    eprintln!("wrote {}", out.display());
}

fn verify_wire_layout() {
    let mut writer = Writer::new();
    1i32.encode(&mut writer);
    assert_eq!(writer.bytes(), &[1, 0, 0, 0]);
    writer = Writer::new();
    (-2i8).encode(&mut writer);
    assert_eq!(writer.bytes(), &[0xfe]);
    writer = Writer::new();
    0x0102u16.encode(&mut writer);
    #[cfg(not(all(target_vendor = "apple", not(feature = "jvm"))))]
    assert_eq!(writer.bytes(), &[2, 1, 0, 0]);
    writer = Writer::new();
    u64::MAX.encode(&mut writer);
    assert_eq!(writer.bytes(), &[0xff; 8]);
    writer = Writer::new();
    0.25f32.encode(&mut writer);
    assert_eq!(writer.bytes(), 0.25f32.to_le_bytes().to_vec());
    writer = Writer::new();
    Date(1.5).encode(&mut writer);
    assert_eq!(writer.bytes(), 1.5f64.to_le_bytes().to_vec());
    writer = Writer::new();
    "😀".encode(&mut writer);
    let bytes = writer.into_bytes();
    assert_eq!(&bytes[0..4], &(-2i32).to_le_bytes());
    decode_all::<String>(&bytes).unwrap();
}