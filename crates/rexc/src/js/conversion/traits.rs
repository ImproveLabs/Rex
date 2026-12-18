use crate::js::call::host_error;
use crate::js::{Call, Value};
use crate::Result;

pub trait FromJs: Sized {
    fn from_js(value: Value<'_>) -> Result<Self>;

    // Element overrides handle typed bytes and bulk reads of numbers.
    fn from_list(value: Value<'_>) -> Result<Vec<Self>> {
        let count = value.length()?;
        let c = value.call;
        // Do not allocate the whole declared length for a sparse or hostile array.
        let mut out = Vec::with_capacity(count.min(1024));
        for i in 0..count {
            let item = c.value(unsafe { (c.api.item)(c.raw, value.handle, i) })?;
            out.push(Self::from_js(item).map_err(|mut error| {
                error.message = format!("item {i}: {}", error.message);
                error
            })?);
        }
        Ok(out)
    }
}

pub trait ToJs: Sized {
    fn to_js(self, call: Call<'_>) -> Result<Value<'_>>;

    fn list_to_js(values: Vec<Self>, call: Call<'_>) -> Result<Value<'_>> {
        let list = call.value(unsafe { (call.api.make_list)(call.raw, values.len()) })?;
        for (index, value) in values.into_iter().enumerate() {
            let item = value.to_js(call)?;
            if !unsafe { (call.api.set_item)(call.raw, list.handle, index, item.handle) } {
                return Err(host_error());
            }
        }
        Ok(list)
    }
}
