//! Plain JavaScript values at the wasm boundary (no TypeScript codec).

#[cfg(target_arch = "wasm32")]
use crate::{Error, Result};
#[cfg(target_arch = "wasm32")]
use js_sys::{Array, BigInt, Object, Uint8Array};
#[cfg(target_arch = "wasm32")]
use wasm_bindgen::prelude::*;

#[cfg(target_arch = "wasm32")]
fn bad_arg(message: impl Into<String>) -> Error {
    Error::new("ERR_REX_ARGUMENT", message)
}

#[cfg(target_arch = "wasm32")]
pub fn read_i32(value: &JsValue) -> Result<i32> {
    value
        .as_f64()
        .ok_or_else(|| bad_arg("expected a number"))
        .map(|n| n as i32)
}

#[cfg(target_arch = "wasm32")]
pub fn read_i8(value: &JsValue) -> Result<i8> {
    read_i32(value).map(|n| n as i8)
}

#[cfg(target_arch = "wasm32")]
pub fn read_i16(value: &JsValue) -> Result<i16> {
    read_i32(value).map(|n| n as i16)
}

#[cfg(target_arch = "wasm32")]
fn js_kind(value: &JsValue) -> &'static str {
    if value.is_undefined() {
        "undefined"
    } else if value.is_null() {
        "null"
    } else if value.as_bool().is_some() {
        "boolean"
    } else if value.as_f64().is_some() {
        "number"
    } else if value.as_string().is_some() {
        "string"
    } else if value.dyn_ref::<BigInt>().is_some() {
        "bigint"
    } else if value.is_object() {
        "object"
    } else {
        "symbol"
    }
}

#[cfg(target_arch = "wasm32")]
pub fn read_i64(value: &JsValue) -> Result<i64> {
    let Some(n) = value.as_f64() else {
        return Err(bad_arg(format!("expected i64, got {}", js_kind(value))));
    };
    if n >= i64::MIN as f64 && n < (i64::MAX as f64 + 1.) && n.trunc() == n {
        Ok(n as i64)
    } else {
        Err(bad_arg(format!("expected i64, got {n}")))
    }
}

#[cfg(target_arch = "wasm32")]
pub fn read_u8(value: &JsValue) -> Result<u8> {
    read_i32(value).and_then(|n| u8::try_from(n).map_err(|_| bad_arg("u8 out of range")))
}

#[cfg(target_arch = "wasm32")]
pub fn read_u16(value: &JsValue) -> Result<u16> {
    read_i32(value).and_then(|n| u16::try_from(n).map_err(|_| bad_arg("u16 out of range")))
}

#[cfg(target_arch = "wasm32")]
pub fn read_u32(value: &JsValue) -> Result<u32> {
    read_i64(value).and_then(|n| u32::try_from(n).map_err(|_| bad_arg("u32 out of range")))
}

#[cfg(target_arch = "wasm32")]
pub fn read_u64(value: &JsValue) -> Result<u64> {
    if let Some(n) = value.as_f64() {
        if n >= 0.0 {
            return Ok(n as u64);
        }
    }
    let Some(bigint) = value.dyn_ref::<BigInt>() else {
        return Err(bad_arg("expected a bigint or number"));
    };
    bigint
        .to_string(10)
        .ok()
        .and_then(|text| text.as_string())
        .and_then(|digits| digits.parse::<u64>().ok())
        .ok_or_else(|| bad_arg("expected a bigint or number"))
}

#[cfg(target_arch = "wasm32")]
pub fn read_bool(value: &JsValue) -> Result<bool> {
    value.as_bool().ok_or_else(|| bad_arg("expected a boolean"))
}

#[cfg(target_arch = "wasm32")]
pub fn read_f32(value: &JsValue) -> Result<f32> {
    read_f64(value).map(|n| n as f32)
}

#[cfg(target_arch = "wasm32")]
pub fn read_f64(value: &JsValue) -> Result<f64> {
    value.as_f64().ok_or_else(|| bad_arg("expected a number"))
}

#[cfg(target_arch = "wasm32")]
pub fn read_string(value: &JsValue) -> Result<String> {
    value.as_string().ok_or_else(|| bad_arg("expected a string"))
}

#[cfg(target_arch = "wasm32")]
pub fn read_bytes(value: &JsValue) -> Result<Vec<u8>> {
    Ok(Uint8Array::new(value).to_vec())
}

#[cfg(target_arch = "wasm32")]
pub fn read_date(value: &JsValue) -> Result<crate::Date> {
    let date = js_sys::Date::new(value);
    Ok(crate::Date(date.get_time() / 1000.0))
}

#[cfg(target_arch = "wasm32")]
pub fn read_optional<T>(value: &JsValue, read: impl FnOnce(&JsValue) -> Result<T>) -> Result<Option<T>> {
    if value.is_null() || value.is_undefined() {
        return Ok(None);
    }
    Ok(Some(read(value)?))
}

#[cfg(target_arch = "wasm32")]
pub fn read_list<T>(value: &JsValue, read: impl Fn(&JsValue) -> Result<T>) -> Result<Vec<T>> {
    let array = Array::from(value);
    let mut out = Vec::with_capacity(array.length() as usize);
    for index in 0..array.length() {
        out.push(read(&array.get(index))?);
    }
    Ok(out)
}

#[cfg(target_arch = "wasm32")]
pub fn write_i32(value: i32) -> JsValue {
    JsValue::from(value)
}

#[cfg(target_arch = "wasm32")]
pub fn write_i8(value: i8) -> JsValue {
    write_i32(value as i32)
}

#[cfg(target_arch = "wasm32")]
pub fn write_i16(value: i16) -> JsValue {
    write_i32(value as i32)
}

#[cfg(target_arch = "wasm32")]
pub fn write_i64(value: i64) -> JsValue {
    JsValue::from(value as f64)
}

#[cfg(target_arch = "wasm32")]
pub fn write_u8(value: u8) -> JsValue {
    write_i32(value as i32)
}

#[cfg(target_arch = "wasm32")]
pub fn write_u16(value: u16) -> JsValue {
    write_i32(value as i32)
}

#[cfg(target_arch = "wasm32")]
pub fn write_u32(value: u32) -> JsValue {
    JsValue::from(value as f64)
}

#[cfg(target_arch = "wasm32")]
pub fn write_u64(value: u64) -> JsValue {
    JsValue::from(BigInt::from(value))
}

#[cfg(target_arch = "wasm32")]
pub fn write_bool(value: bool) -> JsValue {
    JsValue::from(value)
}

#[cfg(target_arch = "wasm32")]
pub fn write_f32(value: f32) -> JsValue {
    write_f64(value as f64)
}

#[cfg(target_arch = "wasm32")]
pub fn write_f64(value: f64) -> JsValue {
    JsValue::from(value)
}

#[cfg(target_arch = "wasm32")]
pub fn write_string(value: &str) -> JsValue {
    JsValue::from_str(value)
}

#[cfg(target_arch = "wasm32")]
pub fn write_bytes(value: &[u8]) -> JsValue {
    Uint8Array::from(value).into()
}

#[cfg(target_arch = "wasm32")]
pub fn write_date(value: crate::Date) -> JsValue {
    js_sys::Date::new(&JsValue::from(value.0 * 1000.0)).into()
}

#[cfg(target_arch = "wasm32")]
pub fn write_unit() -> JsValue {
    JsValue::UNDEFINED
}

#[cfg(target_arch = "wasm32")]
pub fn write_optional<T>(value: &Option<T>, write: impl Fn(&T) -> JsValue) -> JsValue {
    match value {
        Some(inner) => write(inner),
        None => JsValue::NULL,
    }
}

#[cfg(target_arch = "wasm32")]
pub fn write_list<T>(values: &[T], write: impl Fn(&T) -> JsValue) -> JsValue {
    let array = Array::new();
    for value in values {
        array.push(&write(value));
    }
    array.into()
}

#[cfg(target_arch = "wasm32")]
pub fn object_get(obj: &Object, key: &str) -> Result<JsValue> {
    js_sys::Reflect::get(obj, &JsValue::from_str(key)).map_err(|error| bad_arg(format!("property {key}: {error:?}")))
}

#[cfg(target_arch = "wasm32")]
pub fn as_object(value: &JsValue) -> Result<Object> {
    value
        .dyn_ref::<Object>()
        .cloned()
        .ok_or_else(|| bad_arg("expected an object"))
}

/// Values that cross the wasm↔JavaScript boundary as ordinary JS values.
#[cfg(target_arch = "wasm32")]
pub trait JsArg: Sized {
    fn from_js(value: &JsValue) -> Result<Self>;
    fn into_js(self) -> JsValue;
}

/// Borrowed or owned call arguments pushed into a `js_sys::Array` for platform invoke.
#[cfg(target_arch = "wasm32")]
pub trait IntoJsArg {
    fn into_js_arg(&self) -> JsValue;
}

#[cfg(target_arch = "wasm32")]
impl IntoJsArg for str {
    fn into_js_arg(&self) -> JsValue {
        write_string(self)
    }
}

#[cfg(target_arch = "wasm32")]
impl IntoJsArg for &str {
    fn into_js_arg(&self) -> JsValue {
        write_string(self)
    }
}

#[cfg(target_arch = "wasm32")]
impl<T: JsArg + Clone> IntoJsArg for T {
    fn into_js_arg(&self) -> JsValue {
        self.clone().into_js()
    }
}

#[cfg(target_arch = "wasm32")]
impl<T: JsArg + Clone> IntoJsArg for &[T] {
    fn into_js_arg(&self) -> JsValue {
        write_list(self, |item| item.clone().into_js())
    }
}

#[cfg(target_arch = "wasm32")]
impl IntoJsArg for [u8] {
    fn into_js_arg(&self) -> JsValue {
        write_bytes(self)
    }
}

#[cfg(target_arch = "wasm32")]
impl<A, R> IntoJsArg for super::Closure<A, R> {
    fn into_js_arg(&self) -> JsValue {
        write_i32(self.js_id())
    }
}

#[cfg(target_arch = "wasm32")]
impl<A, R> IntoJsArg for &super::Closure<A, R> {
    fn into_js_arg(&self) -> JsValue {
        write_i32(self.js_id())
    }
}

#[cfg(target_arch = "wasm32")]
impl IntoJsArg for super::RexBuffer {
    fn into_js_arg(&self) -> JsValue {
        write_bytes(self.as_slice())
    }
}

#[cfg(target_arch = "wasm32")]
impl IntoJsArg for &super::RexBuffer {
    fn into_js_arg(&self) -> JsValue {
        write_bytes(self.as_slice())
    }
}

#[cfg(target_arch = "wasm32")]
pub fn into_js_arg<T: IntoJsArg + ?Sized>(value: &T) -> JsValue {
    value.into_js_arg()
}

#[cfg(target_arch = "wasm32")]
macro_rules! js_scalar {
    ($ty:ty, $read:ident, $write:ident) => {
        impl JsArg for $ty {
            fn from_js(value: &JsValue) -> Result<Self> {
                $read(value)
            }
            fn into_js(self) -> JsValue {
                $write(self)
            }
        }
    };
}

#[cfg(target_arch = "wasm32")]
js_scalar!(i8, read_i8, write_i8);
#[cfg(target_arch = "wasm32")]
js_scalar!(i16, read_i16, write_i16);
#[cfg(target_arch = "wasm32")]
js_scalar!(i32, read_i32, write_i32);
#[cfg(target_arch = "wasm32")]
js_scalar!(i64, read_i64, write_i64);
#[cfg(target_arch = "wasm32")]
js_scalar!(u8, read_u8, write_u8);
#[cfg(target_arch = "wasm32")]
js_scalar!(u16, read_u16, write_u16);
#[cfg(target_arch = "wasm32")]
js_scalar!(u32, read_u32, write_u32);
#[cfg(target_arch = "wasm32")]
js_scalar!(u64, read_u64, write_u64);
#[cfg(target_arch = "wasm32")]
js_scalar!(bool, read_bool, write_bool);
#[cfg(target_arch = "wasm32")]
js_scalar!(f32, read_f32, write_f32);
#[cfg(target_arch = "wasm32")]
js_scalar!(f64, read_f64, write_f64);

#[cfg(target_arch = "wasm32")]
impl JsArg for String {
    fn from_js(value: &JsValue) -> Result<Self> {
        read_string(value)
    }
    fn into_js(self) -> JsValue {
        write_string(&self)
    }
}

#[cfg(target_arch = "wasm32")]
impl JsArg for crate::Date {
    fn from_js(value: &JsValue) -> Result<Self> {
        read_date(value)
    }
    fn into_js(self) -> JsValue {
        write_date(self)
    }
}

#[cfg(target_arch = "wasm32")]
impl JsArg for () {
    fn from_js(value: &JsValue) -> Result<Self> {
        if value.is_undefined() || value.is_null() {
            Ok(())
        } else {
            Err(bad_arg("expected void"))
        }
    }
    fn into_js(self) -> JsValue {
        write_unit()
    }
}

#[cfg(target_arch = "wasm32")]
impl<T: JsArg + Clone> JsArg for Option<T> {
    fn from_js(value: &JsValue) -> Result<Self> {
        read_optional(value, T::from_js)
    }
    fn into_js(self) -> JsValue {
        write_optional(&self, |inner| inner.clone().into_js())
    }
}

#[cfg(target_arch = "wasm32")]
impl<T: JsArg + Clone> JsArg for Vec<T> {
    fn from_js(value: &JsValue) -> Result<Self> {
        read_list(value, T::from_js)
    }
    fn into_js(self) -> JsValue {
        write_list(&self, |item| item.clone().into_js())
    }
}

