//! A module object, as the JSI host's Modules::get builds it: `__rexcFingerprint`, `__rexcExpect` and one function per
//! member.
use super::call::{ok, string, undefined};
use super::functions::{function, member_function};
use super::scope::Scope;
use super::table::define;
use crate::js::Module;
use napi_sys::{self as sys, napi_env, napi_value};
use std::panic::{catch_unwind, AssertUnwindSafe};

impl Scope {
    pub fn module(&self, descriptor: &'static Module) -> Option<napi_value> {
        let env = self.env;
        let mut module = std::ptr::null_mut();
        if !ok(unsafe { sys::napi_create_object(env, &mut module) }) {
            return None;
        }
        let fingerprint = format!("{:016x}", (descriptor.fingerprint)());
        let expect = member_function(env, "__rexcExpect", 1, Some(expect), std::ptr::null_mut())?;
        let mut defined = unsafe {
            define(env, module, string(env, "__rexcFingerprint"), string(env, &fingerprint))
                && define(env, module, string(env, "__rexcExpect"), expect)
        };
        for member in descriptor.members() {
            defined &= unsafe { define(env, module, string(env, member.name()), function(env, member)?) };
        }
        defined.then_some(module)
    }
}

unsafe extern "C" fn expect(env: napi_env, info: sys::napi_callback_info) -> napi_value {
    let mut argument = [std::ptr::null_mut(); 1];
    let mut count = 1;
    sys::napi_get_cb_info(env, info, &mut count, argument.as_mut_ptr(), std::ptr::null_mut(), std::ptr::null_mut());
    if let Some(scope) = Scope::get(env) {
        if count > 0 && !scope.closed.get() {
            let _ = catch_unwind(AssertUnwindSafe(|| scope.expect(argument[0])));
        }
    }
    undefined(env)
}
