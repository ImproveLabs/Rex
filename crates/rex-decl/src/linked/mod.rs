mod attribute;
mod platforms;
mod provider;
mod service_trait;
mod start_hook;

pub use attribute::{is_linked_attribute, LinkedAttribute};
pub use platforms::Platforms;
pub use provider::{read_provider, ProviderDecl, ServicePath};
pub use service_trait::{read_service, ServiceDecl};
pub use start_hook::{read_start, StartDecl};
