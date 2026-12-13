use super::{FromJs, ToJs};
use crate::js::abi::Span;
use crate::js::call::host_error;
use crate::js::{Call, Value};
use crate::Result;
use std::collections::HashMap;

impl Value<'_> {
    pub(super) fn length(self) -> Result<usize> {
        let mut len = 0;
        if unsafe { (self.call.api.length)(self.call.raw, self.handle, &mut len) } {
            Ok(len)
        } else {
            Err(self.expected("array"))
        }
    }
}

impl<T: FromJs> FromJs for Option<T> {
    fn from_js(value: Value<'_>) -> Result<Self> {
        if value.kind() <= 1 {
            Ok(None)
        } else {
            T::from_js(value).map(Some)
        }
    }
}

impl<T: ToJs> ToJs for Option<T> {
    fn to_js(self, c: Call<'_>) -> Result<Value<'_>> {
        match self {
            Some(v) => v.to_js(c),
            None => c.value(unsafe { (c.api.null_value)(c.raw) }),
        }
    }
}

impl<T: FromJs> FromJs for Vec<T> {
    fn from_js(value: Value<'_>) -> Result<Self> {
        T::from_list(value)
    }
}

impl<T: ToJs> ToJs for Vec<T> {
    fn to_js(self, c: Call<'_>) -> Result<Value<'_>> {
        T::list_to_js(self, c)
    }
}

impl<T: FromJs> FromJs for HashMap<String, T> {
    fn from_js(value: Value<'_>) -> Result<Self> {
        value.record("object")?;
        let c = value.call;
        let keys = c.value(unsafe { (c.api.keys)(c.raw, value.handle) })?;
        let mut map = HashMap::new();
        for key in Vec::<String>::from_js(keys)? {
            let item = c.value(unsafe { (c.api.lookup)(c.raw, value.handle, Span::new(&key)) })?;
            map.insert(key, T::from_js(item)?);
        }
        Ok(map)
    }
}

impl<T: ToJs> ToJs for HashMap<String, T> {
    fn to_js(self, c: Call<'_>) -> Result<Value<'_>> {
        let map = c.object()?;
        for (key, value) in self {
            let item = value.to_js(c)?;
            if !unsafe { (c.api.insert)(c.raw, map.handle, Span::new(&key), item.handle) } {
                return Err(host_error());
            }
        }
        Ok(map)
    }
}
