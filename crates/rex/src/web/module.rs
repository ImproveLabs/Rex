use super::interop::platform_invoke;
use crate::Result;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Function,
    Getter,
    Setter,
    Event,
}

/// A platform module bound for wasm. Members call into the TypeScript web half.
#[derive(Clone)]
pub struct Module {
    name: String,
}

impl Module {
    pub fn bind(name: &str) -> Result<Self> {
        Ok(Module { name: name.to_string() })
    }

    pub fn member(&self, js: &str, kind: Kind, text: &str, _abi: Option<()>) -> Result<Entry> {
        if kind == Kind::Event {
            return Ok(Entry {
                module: self.name.clone(),
                member: js.to_string(),
                text: text.to_string(),
            });
        }
        Ok(Entry {
            module: self.name.clone(),
            member: js.to_string(),
            text: text.to_string(),
        })
    }
}

#[derive(Clone)]
pub struct Entry {
    module: String,
    member: String,
    #[allow(dead_code)]
    text: String,
}

impl Entry {
    pub fn call_buffer(&self, args: &[u8]) -> Result<Vec<u8>> {
        platform_invoke(&self.module, &self.member, args)
    }
}

#[derive(Clone)]
pub struct Function {
    entry: Entry,
}

impl Function {
    pub fn invoke_buffer(&self, args: &[u8]) -> Result<Vec<u8>> {
        self.entry.call_buffer(args)
    }
}

/// One Rex web host per process (the wasm module instance).
#[derive(Default)]
pub struct Host;

impl Host {
    pub fn module(&self, name: &str) -> Result<Module> {
        Module::bind(name)
    }
}

pub struct HostCache<M> {
    _marker: std::marker::PhantomData<M>,
}

impl<M> HostCache<M> {
    pub const fn new() -> Self {
        HostCache { _marker: std::marker::PhantomData }
    }

    pub fn get<F>(&self, bind: F) -> Result<M>
    where
        F: FnOnce(&Host) -> Result<M>,
    {
        static HOST: Host = Host;
        bind(&HOST)
    }
}