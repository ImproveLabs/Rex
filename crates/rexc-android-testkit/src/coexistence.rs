//! Scenarios a consumer that keeps other JNI users in the process needs (packages/dev/improve/rexc/android/rexc-test CoexistenceTest):
//!
//! - a thread that another library attaches and detaches around each callback, as JNA does, and a thread first
//!   attached by another library: Rexc must ask the VM for the thread's env, not reuse one it saw before;
//! - a thread Rust did not spawn (a plain pthread), attached by Rexc on first use;
//! - a union and a ByteArray as closure arguments and results;
//! - two-level re-entrancy: a closure calls a `@Rexc` member that calls a closure again;
//! - the same stored closure re-entered from inside itself through a `@Rexc` member;
//! - Kotlin exceptions, coded and plain, and a Rust closure's error, as Rust errors with stable codes;
//! - two blocking `@Rexc` calls on one instance from two threads at once.
use crate::generated::{KeyEvent, RexcTest, Target};
use rexc::android::Host;
use rexc::Closure;
use std::ffi::c_void;
use std::fmt::Write as _;
use std::sync::Arc;
use std::time::Instant;

type JavaVM = *const *const *const c_void;
type JNIEnv = *const *const *const c_void;

const JNI_OK: i32 = 0;
const JNI_VERSION_1_6: i32 = 0x0001_0006;

unsafe fn vm_fn(vm: JavaVM, index: usize) -> *const c_void {
    *(*vm).add(index)
}

/// The VM's invocation interface, as another library (JNA, jni-rs) uses it.
#[derive(Clone, Copy)]
struct Vm(usize);

impl Vm {
    unsafe fn of(env: JNIEnv) -> Vm {
        let get_java_vm: unsafe extern "system" fn(JNIEnv, *mut JavaVM) -> i32 = std::mem::transmute(*(*env).add(219));
        let mut vm: JavaVM = std::ptr::null();
        assert_eq!(get_java_vm(env, &mut vm), JNI_OK);
        Vm(vm as usize)
    }

    fn raw(self) -> JavaVM {
        self.0 as JavaVM
    }

    fn attach(self) {
        unsafe {
            let attach: unsafe extern "system" fn(JavaVM, *mut JNIEnv, *mut c_void) -> i32 =
                std::mem::transmute(vm_fn(self.raw(), 4));
            let mut env: JNIEnv = std::ptr::null();
            assert_eq!(attach(self.raw(), &mut env, std::ptr::null_mut()), JNI_OK);
        }
    }

    fn detach(self) {
        unsafe {
            let detach: unsafe extern "system" fn(JavaVM) -> i32 = std::mem::transmute(vm_fn(self.raw(), 5));
            detach(self.raw());
        }
    }

    fn attached(self) -> bool {
        unsafe {
            let get_env: unsafe extern "system" fn(JavaVM, *mut JNIEnv, i32) -> i32 =
                std::mem::transmute(vm_fn(self.raw(), 6));
            let mut env: JNIEnv = std::ptr::null();
            get_env(self.raw(), &mut env, JNI_VERSION_1_6) == JNI_OK
        }
    }
}

extern "C" {
    fn pthread_create(
        thread: *mut usize,
        attr: *const c_void,
        start: extern "C" fn(*mut c_void) -> *mut c_void,
        arg: *mut c_void,
    ) -> i32;
    fn pthread_join(thread: usize, result: *mut *mut c_void) -> i32;
}

/// Runs `body` on a plain pthread (not a Rust `std::thread`), and returns what it returned.
fn on_pthread<T: Send + 'static>(body: impl FnOnce() -> T + Send + 'static) -> T {
    struct Job<T> {
        body: Option<Box<dyn FnOnce() -> T + Send>>,
        result: Option<T>,
    }
    extern "C" fn start<T>(job: *mut c_void) -> *mut c_void {
        let job = unsafe { &mut *(job as *mut Job<T>) };
        job.result = Some((job.body.take().unwrap())());
        std::ptr::null_mut()
    }
    let mut job = Box::new(Job::<T> { body: Some(Box::new(body)), result: None });
    let mut thread = 0usize;
    unsafe {
        assert_eq!(
            pthread_create(&mut thread, std::ptr::null(), start::<T>, &mut *job as *mut Job<T> as *mut c_void),
            0
        );
        pthread_join(thread, std::ptr::null_mut());
    }
    job.result.take().unwrap()
}

fn show<T: std::fmt::Debug>(result: rexc::Result<T>) -> String {
    match result {
        Ok(value) => format!("{value:?}"),
        Err(error) => format!("Err({}: {})", error.code, error.message),
    }
}

pub fn report(env: JNIEnv, host: &Host) -> String {
    let vm = unsafe { Vm::of(env) };
    let m = Arc::new(RexcTest::bind(host).expect("bind"));
    let mut out = String::new();

    // Another library attaches the thread, Rexc calls on it, the library detaches it (JNA's pattern around a
    // callback), and Rexc calls again: each call must find the thread's current env.
    let jna = {
        let m = m.clone();
        on_pthread(move || {
            let mut wrong = 0;
            let mut detached_after = 0;
            for i in 0..200 {
                if i < 2 {
                    trace(&format!("jna round {i}: attach"));
                }
                vm.attach();
                if i < 2 {
                    trace(&format!("jna round {i}: attached={}, calling", vm.attached()));
                }
                if m.add(i, 1).ok() != Some(i + 1) {
                    wrong += 1;
                }
                vm.detach();
                if i < 2 {
                    trace(&format!("jna round {i}: detached={}, calling", !vm.attached()));
                }
                if m.add(i, 2).ok() != Some(i + 2) {
                    wrong += 1;
                }
                if !vm.attached() {
                    detached_after += 1;
                }
            }
            format!("wrong={wrong} detached_after_call={detached_after}")
        })
    };
    trace("jna_cycle");
    let _ = writeln!(out, "jna_cycle: {jna}");

    // A thread first attached by another library, then left attached: Rexc uses it as it is.
    let first = {
        let m = m.clone();
        on_pthread(move || {
            vm.attach();
            let result = show(m.greet("attached elsewhere"));
            vm.detach();
            result
        })
    };
    trace("attached_elsewhere");
    let _ = writeln!(out, "attached_elsewhere: {first}");

    // A plain native thread, attached by Rexc on its first call.
    let foreign = {
        let m = m.clone();
        on_pthread(move || {
            let before = vm.attached();
            let result = show(m.add(2, 3));
            format!("attached_before={before} add={result}")
        })
    };
    trace("foreign_thread");
    let _ = writeln!(out, "foreign_thread: {foreign}");

    // A union and a ByteArray as closure arguments and results.
    let doubled = Closure::new_in(host, |target: Target| match target {
        Target::Index(index) => Target::Index(index * 2),
        other => other,
    });
    trace("union_closure");
    let _ = writeln!(out, "union_closure: {}", show(m.map_target(&Target::Index(21), &doubled)));
    let reversed = Closure::new_in(host, |bytes: Vec<u8>| bytes.into_iter().rev().collect::<Vec<u8>>());
    trace("bytes_closure");
    let _ = writeln!(out, "bytes_closure: {}", show(m.map_bytes(&[1, 2, 3, 250], &reversed)));

    // Two levels: Kotlin calls the outer closure, which calls `twice` with an inner closure, which Kotlin calls.
    let host_copy = *host;
    let inner_module = m.clone();
    let outer = Closure::new_in(host, move |x: i32| {
        let inner = Closure::new_in(&host_copy, |y: i32| y + 1);
        inner_module.twice(&inner, x).unwrap_or(-1000)
    });
    // twice(outer, 1) = outer(outer(1)) = outer(3) = 5.
    trace("reentrant_two_levels");
    let _ = writeln!(out, "reentrant_two_levels: {}", show(m.twice(&outer, 1)));

    // The same stored closure re-entered from inside itself: Kotlin calls the key handler (a Rust closure), which
    // calls the `@Rexc` member `pressKey`, whose Kotlin body calls the same handler again, three levels deep. Each
    // level's record argument must decode intact although every level reuses the thread's buffer.
    let seen = Arc::new(std::sync::Mutex::new(Vec::<String>::new()));
    let handler = {
        let seen = seen.clone();
        let m = m.clone();
        Closure::new_in(host, move |key: KeyEvent| {
            seen.lock().unwrap().push(format!("{}:{}", key.code, key.name));
            if key.code > 0 {
                m.press_key(key.code - 1).unwrap_or(false)
            } else {
                true
            }
        })
    };
    let installed = m.on_key(&handler);
    let pressed = show(m.press_key(3));
    trace("reentrant_same_closure");
    let _ = writeln!(
        out,
        "reentrant_same_closure: installed={} pressed={pressed} seen={}",
        installed.is_ok(),
        seen.lock().unwrap().join(">")
    );
    let _ = m.forget_key_handler();
    drop(handler);

    // Kotlin exceptions as Rust errors with stable codes (sync members; the async ones are in NoJavaScriptTest), and
    // a Rust closure's own error passing through a Kotlin member unchanged.
    let describe = |result: rexc::Result<i32>| match result {
        Ok(value) => format!("Ok({value})"),
        Err(error) => format!("{}|{:?}|{}", error.code, error.kind(), error.message),
    };
    let _ = writeln!(out, "coded_error: {}", describe(m.fail_now("ERR_TEST_CODED")));
    let _ = writeln!(out, "plain_error: {}", describe(m.fail_plain("no code here")));
    let failing = Closure::try_new_in(host, |x: i32| -> rexc::Result<i32> {
        Err(rexc::Error::new("ERR_FROM_RUST", format!("refused {x}")))
    });
    let _ = writeln!(out, "closure_error: {}", describe(m.twice(&failing, 7)));
    trace("errors");

    // Two blocking calls on one instance from two threads: they run at once.
    let started = Instant::now();
    let calls: Vec<_> = (0..2)
        .map(|_| {
            let m = m.clone();
            std::thread::spawn(move || m.block_for(300))
        })
        .collect();
    let peaks: Vec<String> = calls.into_iter().map(|c| show(c.join().unwrap())).collect();
    trace("two_blocking");
    let _ = writeln!(out, "two_blocking: peaks={peaks:?} overlapped={}", started.elapsed().as_millis() < 550);
    out
}

/// A line in logcat (tag RexcCoexistence) on Android, stderr elsewhere: where a scenario got to if the process dies.
fn trace(line: &str) {
    #[cfg(target_os = "android")]
    {
        extern "C" {
            fn __android_log_write(priority: i32, tag: *const std::ffi::c_char, text: *const std::ffi::c_char) -> i32;
        }
        let text = std::ffi::CString::new(line).unwrap_or_default();
        unsafe { __android_log_write(4, c"RexcCoexistence".as_ptr(), text.as_ptr()) };
    }
    #[cfg(not(target_os = "android"))]
    eprintln!("RexcCoexistence: {line}");
}
