use super::interop::platform_invoke;
use crate::Result;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Function,
    Getter,
    Setter,
    Event,
}

#[derive(Clone)]
pub struct Module {
    name: String,
}

impl Module {
    pub fn bind_module(name: &str) -> Result<Self> {
        Ok(Module { name: name.to_string() })
    }

    pub fn bind(&self, kind: Kind, member: &str, _text: &str, _abi: Option<()>) -> Result<Function> {
        Ok(Function {
            entry: Entry {
                module: self.name.clone(),
                member: member.to_string(),
                kind,
            },
        })
    }

    /// Subscribes from Rust to an event; keeps JS observing hooks aligned with `addListener`.
    pub fn subscribe<T, F>(&self, event: &str, handler: F) -> Result<super::Subscription>
    where
        T: crate::codec::Decode + Send + 'static,
        F: Fn(crate::Result<T>) + Send + Sync + 'static,
    {
        super::events::subscribe(&self.name, event, handler)
    }
}

#[derive(Clone)]
struct Entry {
    module: String,
    member: String,
    kind: Kind,
}

impl Entry {
    fn call_buffer(&self, args: &[u8]) -> Result<Vec<u8>> {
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

    #[cfg(target_arch = "wasm32")]
    pub fn invoke_buffer_async(&self, args: &[u8]) -> super::AsyncCall<Vec<u8>> {
        let module = self.entry.module.clone();
        let member = self.entry.member.clone();
        let args = args.to_vec();
        super::AsyncCall::spawn(async move {
            super::interop::platform_invoke_async(&module, &member, &args).await
        })
    }
}

#[derive(Default)]
pub struct Host;

impl Host {
    pub fn module(&self, name: &str) -> Result<Module> {
        Module::bind_module(name)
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