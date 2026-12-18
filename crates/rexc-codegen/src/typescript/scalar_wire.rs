//! Maps Rexc scalar type names to legacy Expo codec method names (binary wire only; web uses plain JS values).

pub fn encode_expr(var: &str, scalar: &str) -> Option<String> {
    Some(format!("w.{}({var});", encode_method(scalar)?))
}

pub fn decode_expr(scalar: &str) -> Option<String> {
    Some(format!("r.{}()", decode_method(scalar)?))
}

fn encode_method(scalar: &str) -> Option<&'static str> {
    Some(match scalar {
        "bool" => "writeBool",
        "i8" => "writeI8",
        "i16" => "writeI16",
        "i32" => "writeI32",
        "i64" => "writeI64",
        "u8" => "writeU8",
        "u16" => "writeU16",
        "u32" => "writeU32",
        "u64" => "writeU64",
        "f32" => "writeF32",
        "f64" => "writeF64",
        _ => return None,
    })
}

fn decode_method(scalar: &str) -> Option<&'static str> {
    Some(match scalar {
        "bool" => "readBool",
        "i8" => "readI8",
        "i16" => "readI16",
        "i32" => "readI32",
        "i64" => "readI64",
        "u8" => "readU8",
        "u16" => "readU16",
        "u32" => "readU32",
        "u64" => "readU64",
        "f32" => "readF32",
        "f64" => "readF64",
        _ => return None,
    })
}