//! A JavaScript record can contain an object handle several records deep.
//! Derive the binary traits only when all fields have a binary representation.
//! An associated type keeps this bound generic until the caller asks for a
//! codec, so a JS-only record does not need to implement any binary traits.
use crate::{wire::Text, Decode, Encode, Reader, Result, Wire, Writer};

pub trait Fields {
    type Codec;
}
impl<T> Fields for T {
    type Codec = ();
}

pub trait Field<T> {
    fn encode(value: &T, out: &mut Writer);
    fn decode(input: &mut Reader<'_>) -> Result<T>;
    fn write(text: &mut Text);
}
impl<T: Encode + Decode + Wire> Field<T> for () {
    fn encode(value: &T, out: &mut Writer) {
        value.encode(out)
    }
    fn decode(input: &mut Reader<'_>) -> Result<T> {
        T::decode(input)
    }
    fn write(text: &mut Text) {
        T::write(text)
    }
}
