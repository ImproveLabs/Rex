use super::abi::Span;
use super::target::Target;
use super::{Call, ToJs, Value};
use crate::Result;

pub struct Listener(Target);
impl Listener {
    pub fn hold(v: Value<'_>, name: &str, methods: &[&str]) -> Result<Self> {
        let c = v.call;
        let names: Vec<_> = methods.iter().map(|s| Span::new(s)).collect();
        let ptr = unsafe { (c.api.listen)(c.raw, v.handle, names.as_ptr(), names.len()) };
        Target::new(c, ptr).map(Self).ok_or_else(|| v.expected(name))
    }

    pub fn send<F>(&self, index: u32, f: F)
    where
        F: for<'a> FnOnce(Call<'a>) -> Result<Value<'a>> + Send + 'static,
    {
        self.0.send(index, f)
    }
}

impl<'a> Call<'a> {
    pub fn notify<const N: usize>(self, args: [Value<'a>; N]) -> Result<Value<'a>> {
        let handles = args.map(|v| v.handle);
        if !unsafe { (self.api.notify)(self.raw, handles.as_ptr(), N) } {
            return Err(super::call::host_error());
        }
        ().to_js(self)
    }
}
