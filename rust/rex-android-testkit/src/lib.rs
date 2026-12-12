//! Rust scenarios the JVM tests in `android/rex-test` run. Each entry point takes the Rex host as two
//! numbers and calls the Kotlin modules through the generated bindings, exactly as an app would.
//! JNI is spoken by hand (three functions of the JNIEnv table): no external crates.

pub mod changes;

/// The modules and types the scenarios call, declared in Rust (`rex-android-mocks`, `#[rex::module]`).
pub use rex_android_mocks as generated;

use generated::{Blob, Clipboard, KeyEvent, Mode, Point, RexBuffers, RexTest, Target, Tick};
use rex::android::{Call, Host, Kind};
use rex::{block_on, poll_once, AsyncClosure, Closure, Result, Subscription};
use std::ffi::{c_char, c_void, CStr, CString};
use std::fmt::Write as _;
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Instant;

// --- JNI, by hand ------------------------------------------------------------------------------

type JNIEnv = *const *const *const c_void;
type JString = *mut c_void;

unsafe fn env_fn(env: JNIEnv, index: usize) -> *const c_void {
    *(*env).add(index)
}

unsafe fn new_string(env: JNIEnv, value: &str) -> JString {
    let new_string_utf: unsafe extern "system" fn(JNIEnv, *const c_char) -> JString =
        std::mem::transmute(env_fn(env, 167));
    let value = CString::new(value.replace('\0', "?")).unwrap();
    new_string_utf(env, value.as_ptr())
}

unsafe fn get_string(env: JNIEnv, value: JString) -> String {
    let get: unsafe extern "system" fn(JNIEnv, JString, *mut u8) -> *const c_char =
        std::mem::transmute(env_fn(env, 169));
    let release: unsafe extern "system" fn(JNIEnv, JString, *const c_char) = std::mem::transmute(env_fn(env, 170));
    let chars = get(env, value, std::ptr::null_mut());
    let text = CStr::from_ptr(chars).to_string_lossy().into_owned();
    release(env, value, chars);
    text
}

fn host(api: i64, host: i64) -> Host {
    unsafe { Host::from_raw(api, host) }.expect("ABI")
}

fn show<T: std::fmt::Debug>(result: Result<T>) -> String {
    match result {
        Ok(value) => format!("{:?}", value),
        Err(error) => format!("Err({})", error.code),
    }
}

// --- Synchronous calls -------------------------------------------------------------------------

pub fn sync_report(host: &Host) -> String {
    let m = match RexTest::bind(host) {
        Ok(m) => m,
        Err(error) => return format!("bind failed: {error}"),
    };
    let mut out = String::new();
    let points = [Point { x: 0.0, y: 0.0 }, Point { x: 2.0, y: 4.0 }];
    let _ = writeln!(out, "add={}", show(m.add(2, 3)));
    let _ = writeln!(out, "scale={}", show(m.scale(1.5, 4.0)));
    let _ = writeln!(out, "isEven={}", show(m.is_even(1 << 40)));
    let _ = writeln!(out, "greet={}", show(m.greet("Rex")));
    let _ = writeln!(out, "greetUnicode={}", show(m.greet("Zażółć")));
    let _ = writeln!(out, "maybeGreet={}", show(m.maybe_greet(Some("Rust"))));
    let _ = writeln!(out, "maybeGreetNone={}", show(m.maybe_greet(None)));
    let _ = writeln!(out, "centroid={}", show(m.centroid(&points)));
    let _ = writeln!(out, "describeIndex={}", show(m.describe(Mode::Fast, &Target::Index(7))));
    let _ = writeln!(out, "describeAt={}", show(m.describe(Mode::Slow, &Target::At { x: 1.0, y: 2.0 })));
    let _ = writeln!(out, "describeNone={}", show(m.describe(Mode::Fast, &Target::None)));
    let _ = writeln!(out, "pick={} {} {}", show(m.pick(4)), show(m.pick(3)), show(m.pick(-1)));
    let _ = writeln!(out, "counterBefore={}", show(m.counter()));
    let _ = writeln!(out, "setCounter={}", show(m.set_counter(41)));
    let _ = writeln!(out, "counterAfter={}", show(m.counter()));
    let _ = writeln!(out, "title={}", show(m.title()));
    out
}

// --- Async calls ---------------------------------------------------------------------------------

pub fn async_report(host: &Host) -> String {
    let m = RexTest::bind(host).expect("bind");
    let mut out = String::new();
    let _ = writeln!(out, "doubleLater={}", show(block_on(m.double_later(21, 20))));
    let _ = writeln!(out, "doubleLaterNow={}", show(block_on(m.double_later(5, 0))));
    let error = block_on(m.fail("E_TEST")).unwrap_err();
    let _ = writeln!(out, "fail={}|{}", error.code, error.message);

    // Cancellation: poll the call once (it starts the coroutine), then drop the future.
    let mut hang = Box::pin(m.hang());
    let first = poll_once(&mut hang);
    let _ = writeln!(out, "hangPending={}", first.is_pending());
    drop(hang);
    let _ = writeln!(out, "hangDropped=true");

    // Many calls in flight at once, joined in any order.
    let futures: Vec<_> = (0..8).map(|i| Box::pin(m.double_later(i, 5))).collect();
    let results: Vec<i32> = futures.into_iter().map(|f| block_on(f).unwrap()).collect();
    let _ = writeln!(out, "inFlight={:?}", results);
    out
}

// --- Several Rust threads ----------------------------------------------------------------------

pub fn threads_report(host: &Host, threads: usize, iterations: usize) -> String {
    let m = Arc::new(RexTest::bind(host).expect("bind"));
    let names = Arc::new(Mutex::new(Vec::new()));
    let failures = Arc::new(AtomicUsize::new(0));
    let handles: Vec<_> = (0..threads)
        .map(|t| {
            let m = m.clone();
            let names = names.clone();
            let failures = failures.clone();
            std::thread::Builder::new()
                .name(format!("rust-{t}"))
                .spawn(move || {
                    for i in 0..iterations {
                        let i = i as i32;
                        let t = t as i32;
                        if m.add(t, i).ok() != Some(t + i) {
                            failures.fetch_add(1, Ordering::Relaxed);
                        }
                        let name = format!("t{t}-{i}");
                        if m.greet(&name).ok().as_deref() != Some(&*format!("Hello, {name}")) {
                            failures.fetch_add(1, Ordering::Relaxed);
                        }
                        let p = [Point { x: t as f64, y: i as f64 }, Point { x: t as f64, y: i as f64 }];
                        if m.centroid(&p).ok() != Some(p[0].clone()) {
                            failures.fetch_add(1, Ordering::Relaxed);
                        }
                        if i % 50 == 0 && block_on(m.double_later(i, 0)).ok() != Some(i * 2) {
                            failures.fetch_add(1, Ordering::Relaxed);
                        }
                    }
                    names.lock().unwrap().push(m.thread_name().unwrap_or_default());
                })
                .unwrap()
        })
        .collect();
    for handle in handles {
        handle.join().unwrap();
    }
    let mut names = names.lock().unwrap().clone();
    names.sort();
    format!(
        "calls={} failures={} kotlinThreads={:?}",
        threads * iterations * 3,
        failures.load(Ordering::Relaxed),
        names
    )
}

// --- Events ------------------------------------------------------------------------------------

pub struct Sink {
    _module: RexTest,
    subscription: Option<Subscription>,
    seen: Arc<Mutex<Vec<String>>>,
}

pub fn subscribe(host: &Host) -> Box<Sink> {
    let m = RexTest::bind(host).expect("bind");
    let seen = Arc::new(Mutex::new(Vec::new()));
    let into = seen.clone();
    let subscription = m
        .on_tick(move |tick: Result<Tick>| {
            let line = match tick {
                Ok(tick) => format!("{}:{}:{:?}", tick.count, tick.label, tick.at.map(|p| (p.x, p.y))),
                Err(error) => format!("error {error}"),
            };
            into.lock().unwrap().push(line);
        })
        .expect("subscribe");
    Box::new(Sink { _module: m, subscription: Some(subscription), seen })
}

// --- Benchmark --------------------------------------------------------------------------------

pub fn bench_report(host: &Host, iterations: usize) -> String {
    let m = RexTest::bind(host).expect("bind");
    let points = [Point { x: 1.0, y: 2.0 }, Point { x: 3.0, y: 4.0 }];
    let mut out = String::new();
    // Warm up: let the JIT compile the trampolines.
    for i in 0..20_000 {
        let _ = m.add(i, 1);
        let _ = m.greet("Rex");
        let _ = m.centroid(&points);
    }
    let time = |f: &mut dyn FnMut(i32)| {
        let start = Instant::now();
        for i in 0..iterations as i32 {
            f(i);
        }
        start.elapsed().as_nanos() as f64 / iterations as f64
    };
    let mut sink = 0i64;
    let add = time(&mut |i| sink += m.add(i, 1).unwrap() as i64);
    let scale = time(&mut |i| sink += m.scale(i as f64, 2.0).unwrap() as i64);
    let greet = time(&mut |_| sink += m.greet("Rex").unwrap().len() as i64);
    let centroid = time(&mut |_| sink += m.centroid(&points).unwrap().x as i64);
    let counter = time(&mut |_| sink += m.counter().unwrap() as i64);
    let _ = write!(
        out,
        "add(Int,Int)={add:.1}ns scale(Double,Double)={scale:.1}ns greet(String)={greet:.1}ns centroid(List<Point>)={centroid:.1}ns counter(get)={counter:.1}ns sink={sink}"
    );
    out
}

/// Calls one member `iterations` times on the calling thread, for JVM allocation counting and the ART benchmark:
/// 0 `add`, 1 `greet`, 2 `centroid`, 3 the `counter` property, 4 `add` through `RexTest::try_get()` on every call,
/// 5 `RexBuffers.frame()` (a `RexBuffer` result, let go at once), 6 the same and a typed view of it.
pub fn run_loop(host: &Host, kind: i32, iterations: usize) -> i64 {
    let m = RexTest::bind(host).expect("bind");
    let buffers = RexBuffers::bind(host).expect("bind");
    let points = [Point { x: 1.0, y: 2.0 }, Point { x: 3.0, y: 4.0 }];
    let mut sink = 0i64;
    for i in 0..iterations as i32 {
        sink += match kind {
            0 => m.add(i, 1).unwrap() as i64,
            1 => m.greet("Rex").unwrap().len() as i64,
            2 => m.centroid(&points).unwrap().x as i64,
            3 => m.counter().unwrap() as i64,
            4 => RexTest::try_get().unwrap().add(i, 1).unwrap() as i64,
            5 => rex::rex_buffer::Region::len(&buffers.frame().unwrap()) as i64,
            6 => {
                use rex::rex_buffer::RegionExt;
                let frame = buffers.frame().unwrap();
                let view = frame.view::<buffer_layouts::Frame>().unwrap();
                std::hint::black_box(&view);
                1
            }
            _ => 0,
        };
    }
    sink
}

// --- Drift -------------------------------------------------------------------------------------

/// Binds every member of the generated `RexTest` bindings against `module`, one by one, and
/// reports each outcome; then shows what an unchecked bind (shape only, or nothing) lets through.
pub fn drift_report(host: &Host, module: &str) -> String {
    let mut out = String::new();
    let _ =
        writeln!(out, "bind_as={}", RexTest::bind_as(host, module).err().map(|e| e.to_string()).unwrap_or("ok".into()));
    let target = host.module(module).expect("module");
    for signature in RexTest::signatures() {
        let name = signature.name;
        let kind = match signature.kind {
            rex::wire::Kind::Event => {
                // Only `tick` carries a `Tick`: the drifted module declares no other event.
                if name != "tick" {
                    continue;
                }
                let result = target.subscribe::<Tick, _>(name, &signature.fingerprint(), |_| {});
                let _ = writeln!(out, "event {name}: {}", result.err().map(|e| e.to_string()).unwrap_or("ok".into()));
                continue;
            }
            rex::wire::Kind::Function => Kind::Function,
            rex::wire::Kind::Getter => Kind::Getter,
            rex::wire::Kind::Setter => Kind::Setter,
        };
        let result = target.bind(kind, name, &signature.android().expect("a Kotlin member has a shape"));
        let _ = writeln!(out, "{kind:?} {name}: {}", result.err().map(|e| e.to_string()).unwrap_or("ok".into()));
    }

    // Without the fingerprint (the shape alone, which is all JNI itself could check), the changed
    // buffer layout goes through: Rust writes two doubles per point, Kotlin reads three.
    if let Ok(centroid) = target.function("centroid", "(b)b") {
        let points = [Point { x: 1.0, y: 2.0 }, Point { x: 3.0, y: 4.0 }];
        let result = rex::android::Call::new(&centroid).arg(&points[..]).invoke().and_then(|o| o.decode::<Point>());
        let _ = writeln!(out, "unchecked centroid: {}", show(result));
    }
    // With no check at all, a changed slot type is not caught either: the jvalue union is passed as is.
    if let Ok(add) = target.function("add", "") {
        let result = rex::android::Call::new(&add).int(2).int(3).invoke().map(|o| o.int());
        let _ = writeln!(out, "unchecked add: {}", show(result));
    }
    out
}

// --- JNI entry points ----------------------------------------------------------------------------

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_sync(env: JNIEnv, _: *mut c_void, api: i64, h: i64) -> JString {
    new_string(env, &sync_report(&host(api, h)))
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_asyncCalls(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
) -> JString {
    new_string(env, &async_report(&host(api, h)))
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_threads(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
    threads: i32,
    iterations: i32,
) -> JString {
    new_string(env, &threads_report(&host(api, h), threads as usize, iterations as usize))
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_subscribe(_: JNIEnv, _: *mut c_void, api: i64, h: i64) -> i64 {
    Box::into_raw(subscribe(&host(api, h))) as i64
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_received(env: JNIEnv, _: *mut c_void, sink: i64) -> JString {
    let sink = &*(sink as *const Sink);
    let seen = sink.seen.lock().unwrap().join(",");
    new_string(env, &seen)
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_unsubscribe(_: JNIEnv, _: *mut c_void, sink: i64) {
    let mut sink = Box::from_raw(sink as *mut Sink);
    sink.subscription.take();
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_emit(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
    count: i32,
) -> JString {
    let m = RexTest::bind(&host(api, h)).expect("bind");
    let results: Vec<String> = (1..=count).map(|i| show(m.send_tick(i))).collect();
    new_string(env, &results.join(","))
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_bench(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
    iterations: i32,
) -> JString {
    new_string(env, &bench_report(&host(api, h), iterations as usize))
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_loop(
    _: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
    kind: i32,
    iterations: i32,
) -> i64 {
    run_loop(&host(api, h), kind, iterations as usize)
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_drift(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
    module: JString,
) -> JString {
    let module = get_string(env, module);
    new_string(env, &drift_report(&host(api, h), &module))
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_clipboard(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
) -> JString {
    let host = host(api, h);
    let report = match Clipboard::bind(&host) {
        Ok(clipboard) => format!(
            "{}|{}|{}",
            show(clipboard.write("copied from Rust")),
            show(clipboard.read()),
            show(RexTest::bind(&host).expect("bind").clipboard_text()),
        ),
        Err(error) => format!("bind failed: {error}"),
    };
    new_string(env, &report)
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_loaded(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
    name: JString,
) -> u8 {
    let name = get_string(env, name);
    host(api, h).is_library_loaded(&name) as u8
}

#[allow(dead_code)]
fn _kinds_are_used(_: Kind) {}

// --- Reentrancy (cf. upstream PR #78) -------------------------------------------------------------

/// A buffered call (`echoTick`) emits while it is running; the Rust handler makes nested buffered
/// calls (`centroid`, `greet`) on the same thread before the outer call returns its buffered result.
pub fn reentrant_report(host: &Host) -> String {
    let m = Arc::new(RexTest::bind(host).expect("bind"));
    let nested = Arc::new(Mutex::new(Vec::new()));
    let (inner, into) = (m.clone(), nested.clone());
    let subscription = m
        .on_tick(move |tick: Result<Tick>| {
            let tick = tick.expect("payload");
            let p = [Point { x: tick.count as f64, y: 1.0 }, Point { x: tick.count as f64, y: 3.0 }];
            let centroid = inner.centroid(&p).map(|p| (p.x, p.y));
            let greet = inner.greet(&tick.label);
            into.lock().unwrap().push(format!("{}|{:?}|{:?}", tick.label, centroid, greet));
        })
        .expect("subscribe");
    let outer = m.echo_tick(&Tick { count: 9, label: "outer".into(), at: Some(Point { x: 5.0, y: 6.0 }) });
    drop(subscription);
    // A result held across another call on the same thread points into memory that call reused.
    let module = host.module("RexTest").expect("module");
    let signatures = RexTest::signatures();
    let signature = |name: &str| signatures.iter().find(|s| s.name == name).unwrap().android().unwrap();
    let centroid = module.function("centroid", &signature("centroid")).expect("centroid");
    let greet = module.function("greet", &signature("greet")).expect("greet");
    let held = Call::new(&centroid).arg(&[Point { x: 1.0, y: 2.0 }][..]).invoke().expect("call");
    let _ = Call::new(&greet).arg("next").invoke().expect("call").string();
    let stale = held.decode::<Point>().map(|_| ()).map_err(|e| e.code);
    format!("outer={:?} nested={:?} stale={:?}", outer, nested.lock().unwrap(), stale)
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_reentrant(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
) -> JString {
    new_string(env, &reentrant_report(&host(api, h)))
}

/// Handlers Kotlin calls, which re-enter themselves through a `@Rex` member (`rex.test.Reentrancy`): a plain closure
/// (`onKey`, `pressKey`) and a primitive `fun interface` (`onPrimitive`, `pressPrimitive`). Each logs its argument and
/// its thread, then, above 0, calls the member that makes Kotlin call the same handler again with one less.
pub struct Reentrant {
    module: Arc<RexTest>,
    _key: Closure<(KeyEvent,), bool>,
    _primitive: Closure<(i32,), i32>,
    seen: Arc<Mutex<Vec<String>>>,
    threads: Arc<Mutex<Vec<std::thread::ThreadId>>>,
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_installReentrant(
    _: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
) -> i64 {
    let host = host(api, h);
    let module = Arc::new(RexTest::bind(&host).expect("bind"));
    let seen = Arc::new(Mutex::new(Vec::new()));
    let threads = Arc::new(Mutex::new(Vec::new()));
    let note = {
        let (seen, threads) = (seen.clone(), threads.clone());
        move |line: String| {
            // Each lock is taken and released here: nothing is held while the member re-enters.
            seen.lock().unwrap().push(line);
            let thread = std::thread::current().id();
            let mut threads = threads.lock().unwrap();
            if !threads.contains(&thread) {
                threads.push(thread);
            }
        }
    };
    let key = {
        let (module, note) = (module.clone(), note.clone());
        Closure::new_in(&host, move |key: KeyEvent| {
            note(format!("key {}", key.code));
            if key.code > 0 {
                module.press_key(key.code - 1).unwrap_or(false)
            } else {
                true
            }
        })
    };
    let primitive = {
        let module = module.clone();
        Closure::new_in(&host, move |code: i32| {
            note(format!("primitive {code}"));
            if code > 0 {
                module.press_primitive(code - 1).map(|depth| depth + 1).unwrap_or(-1000)
            } else {
                0
            }
        })
    };
    module.on_key(&key).expect("onKey");
    module.on_primitive(&primitive).expect("onPrimitive");
    Box::into_raw(Box::new(Reentrant { module, _key: key, _primitive: primitive, seen, threads })) as i64
}

/// "seen=..|threads=N": what the handlers logged, in order, and on how many threads they ran.
#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_reentrantLog(env: JNIEnv, _: *mut c_void, handle: i64) -> JString {
    let reentrant = &*(handle as *const Reentrant);
    let report = format!(
        "seen={}|threads={}",
        reentrant.seen.lock().unwrap().join(">"),
        reentrant.threads.lock().unwrap().len()
    );
    new_string(env, &report)
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_dropReentrant(_: JNIEnv, _: *mut c_void, handle: i64) {
    let reentrant = Box::from_raw(handle as *mut Reentrant);
    let _ = reentrant.module.forget_key_handler();
    drop(reentrant);
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_coexistence(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
) -> JString {
    new_string(env, &coexistence::report(env, &host(api, h)))
}

/// `rex_counter::sum()`: the one call site rust/rex-counter compiles for both platforms, here on Kotlin's Adder.
#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_counterSum(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
) -> JString {
    let _ = rex::android::init(api, h);
    new_string(env, &show(rex_counter::sum()))
}

// --- The floor: a hand-written JNI static call, no Rex ----------------------------------------

/// `iterations` calls of the static `RustKit.rawAdd(int, int)` through `CallStaticIntMethodA`, the
/// cheapest Rust-to-Kotlin call JNI offers: the floor Rex's per-call cost is measured against.
/// Returns nanoseconds per call.
#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_rawFloor(env: JNIEnv, class: *mut c_void, iterations: i32) -> f64 {
    type GetStaticMethodId =
        unsafe extern "system" fn(JNIEnv, *mut c_void, *const c_char, *const c_char) -> *mut c_void;
    type CallStaticIntMethodA = unsafe extern "system" fn(JNIEnv, *mut c_void, *mut c_void, *const i64) -> i32;
    let get_static_method_id: GetStaticMethodId = std::mem::transmute(env_fn(env, 113));
    let call: CallStaticIntMethodA = std::mem::transmute(env_fn(env, 131));
    let method = get_static_method_id(env, class, c"rawAdd".as_ptr(), c"(II)I".as_ptr());
    let mut sink = 0i64;
    let mut run = |n: i32| {
        for i in 0..n {
            // jvalue is a 64-bit union: an int argument sits in its low 32 bits.
            let args = [i as u32 as i64, 1i64];
            sink += call(env, class, method, args.as_ptr()) as i64;
        }
    };
    run(20_000);
    let start = Instant::now();
    run(iterations);
    let ns = start.elapsed().as_nanos() as f64 / iterations as f64;
    std::hint::black_box(sink);
    ns
}

/// The floor for a call that hands back a buffer: `iterations` hand-written JNI static calls of
/// `RustKit.rawBuffer()` (a direct `ByteBuffer`), reading its address and letting go of the local reference, as
/// Rex's `RexBuffer` result does short of the global reference Rust keeps. Returns nanoseconds per call.
#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_rawBufferFloor(
    env: JNIEnv,
    class: *mut c_void,
    iterations: i32,
) -> f64 {
    type GetStaticMethodId =
        unsafe extern "system" fn(JNIEnv, *mut c_void, *const c_char, *const c_char) -> *mut c_void;
    type CallStaticObjectMethodA =
        unsafe extern "system" fn(JNIEnv, *mut c_void, *mut c_void, *const i64) -> *mut c_void;
    type GetDirectBufferAddress = unsafe extern "system" fn(JNIEnv, *mut c_void) -> *mut c_void;
    type DeleteLocalRef = unsafe extern "system" fn(JNIEnv, *mut c_void);
    let get_static_method_id: GetStaticMethodId = std::mem::transmute(env_fn(env, 113));
    let call: CallStaticObjectMethodA = std::mem::transmute(env_fn(env, 116));
    let address: GetDirectBufferAddress = std::mem::transmute(env_fn(env, 230));
    let delete_local: DeleteLocalRef = std::mem::transmute(env_fn(env, 23));
    let method = get_static_method_id(env, class, c"rawBuffer".as_ptr(), c"()Ljava/nio/ByteBuffer;".as_ptr());
    let mut sink = 0usize;
    let mut run = |n: i32| {
        for _ in 0..n {
            let buffer = call(env, class, method, std::ptr::null());
            sink = sink.wrapping_add(address(env, buffer) as usize);
            delete_local(env, buffer);
        }
    };
    run(20_000);
    let start = Instant::now();
    run(iterations);
    let ns = start.elapsed().as_nanos() as f64 / iterations as f64;
    std::hint::black_box(sink);
    ns
}

// --- An Android library's module (android.* bodies), bound from its compile-time manifest ---------

#[path = "buffer_layouts.rs"]
pub mod buffer_layouts;
#[path = "buffers.rs"]
pub mod buffers;
#[path = "coexistence.rs"]
pub mod coexistence;
#[path = "shared_refs.rs"]
pub mod shared_refs;

use rex_android_mocks as android_extra;

/// `Reaches`: every case of the union `Reach` (a tag, a case of one named value, a case of two) through a parameter
/// and a result.
#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_reaches(env: JNIEnv, _: *mut c_void, api: i64, h: i64) -> JString {
    use generated::{Reach, Reaches};
    let host = host(api, h);
    let report = match Reaches::bind(&host) {
        Ok(reaches) => [Reach::Nowhere, Reach::Start { online: true }, Reach::Start { online: false }, Reach::Span { from: 1, to: 2 }]
            .iter()
            .map(|reach| show(reaches.widen(reach)))
            .collect::<Vec<_>>()
            .join(" "),
        Err(error) => format!("bind failed: {error}"),
    };
    new_string(env, &report)
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_uptime(env: JNIEnv, _: *mut c_void, api: i64, h: i64) -> JString {
    let host = host(api, h);
    let report = match android_extra::Uptime::bind(&host) {
        Ok(uptime) => format!(
            "uptimePositive={}|length={}",
            show(uptime.uptime_millis().map(|ms| ms > 0)),
            show(uptime.length(&android_extra::Offset { dx: 3.0, dy: 4.0 })),
        ),
        Err(error) => format!("bind failed: {error}"),
    };
    new_string(env, &report)
}

// --- Rust closures for function-typed parameters ---------------------------------------------------

/// Dropped when a detached closure's box is finally dropped (Kotlin let go of the last lambda).
static DETACHED_DROPPED: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

struct DropFlag;

impl Drop for DropFlag {
    fn drop(&mut self) {
        DETACHED_DROPPED.store(true, Ordering::SeqCst);
    }
}

pub fn closure_report(host: &Host) -> String {
    let mut out = String::new();
    let rex = Arc::new(RexTest::bind(host).expect("bind"));
    let caller = std::thread::current().id();

    // 1. Stored, then invoked by Kotlin inline on the calling thread; a record in, a Boolean out.
    let ran_on = Arc::new(Mutex::new(Vec::new()));
    let seen = ran_on.clone();
    let even = Closure::new_in(host, move |event: KeyEvent| {
        seen.lock().unwrap().push((std::thread::current().id(), event.name.clone()));
        event.code % 2 == 0
    });
    let _ = writeln!(out, "onKey: {}", show(rex.on_key(&even)));
    let _ = writeln!(out, "pressKey(4): {}", show(rex.press_key(4)));
    let _ = writeln!(out, "pressKey(3): {}", show(rex.press_key(3)));
    let inline = ran_on.lock().unwrap().iter().all(|(thread, _)| *thread == caller);
    let _ = writeln!(out, "inline on the caller's thread: {inline}");

    // 2. Called later from another Kotlin thread.
    let _ = writeln!(out, "pressKeyOnThread(6): {}", show(rex.press_key_on_thread(6)));
    let other = ran_on.lock().unwrap().last().map(|(thread, _)| *thread != caller).unwrap_or(false);
    let _ = writeln!(out, "ran on Kotlin's thread: {other}");

    // 3. Rust dropped the closure: Kotlin's lambda now throws, never crashes or blocks.
    drop(even);
    let _ = writeln!(out, "after drop pressKey(2): {}", show(rex.press_key(2)));
    let _ = writeln!(out, "after drop pressKeyOnThread(2): {}", show(rex.press_key_on_thread(2)));

    // 4. A panic in the closure becomes a Kotlin exception with a code.
    let panicky = Closure::new_in(host, |event: KeyEvent| -> bool { panic!("boom {}", event.code) });
    let _ = rex.on_key(&panicky);
    let _ = writeln!(out, "panic pressKey(1): {:?}", rex.press_key(1).map_err(|e| e.to_string()));
    let _ = writeln!(out, "panic pressKeyOnThread(1): {}", show(rex.press_key_on_thread(1)));
    drop(panicky);

    // 5. Reentrancy: the closure calls back into the module while Kotlin is inside twice().
    let inner = rex.clone();
    let add_ten = Closure::new_in(host, move |x: i32| inner.add(x, 10).unwrap_or(-1));
    let _ = writeln!(out, "twice(add 10, 5): {}", show(rex.twice(&add_ten, 5)));

    // 6. Nested buffers: a buffered call (centroid) inside a closure invoked inside a buffered call.
    let inner = rex.clone();
    let shift = Closure::new_in(host, move |p: Point| {
        let c = inner.centroid(&[p.clone(), Point { x: p.x + 2.0, y: p.y + 2.0 }]).expect("centroid");
        Point { x: c.x * 10.0, y: c.y * 10.0 }
    });
    let points = [Point { x: 0.0, y: 0.0 }, Point { x: 1.0, y: 2.0 }];
    let _ = writeln!(out, "mapPoints: {}", show(rex.map_points(&points, &shift)));

    // 7. Two arguments, Unit result.
    let visited = Arc::new(Mutex::new(Vec::new()));
    let log = visited.clone();
    let visit =
        Closure::new_in(host, move |index: i32, label: String| log.lock().unwrap().push(format!("{index}:{label}")));
    let labels = vec!["a".to_string(), "b".to_string()];
    let _ = writeln!(out, "each: {} {:?}", show(rex.each(&labels, &visit)), visited.lock().unwrap());

    // 7b. Eight arguments, the most a closure takes.
    let join = Closure::new_in(host, |a: i32, b: i64, c: f64, d: bool, e: String, f: f32, g: Vec<i32>, h: Point| {
        format!("{a} {b} {c} {d} {e} {f} {g:?} ({}, {})", h.x, h.y)
    });
    let _ = writeln!(out, "spread: {}", show(rex.spread(&join)));

    // 7c. Primitive `fun interface`s: the same closures, called by Kotlin with nothing boxed (the slot path).
    let actions = Arc::new(AtomicUsize::new(0));
    let counted = actions.clone();
    let f = Closure::new_in(host, |x: i32| x * 2);
    let mix = Closure::new_in(host, |a: i32, b: i64, c: f32, d: f64, e: bool| {
        a as f64 + b.wrapping_sub(i64::MIN) as f64 + c as f64 + d + if e { 100.0 } else { 0.0 }
    });
    let action = Closure::new_in(host, move || {
        counted.fetch_add(1, Ordering::SeqCst);
    });
    let float_of = Closure::new_in(host, |v: i64| (v >> 38) as f32 / 8.0);
    let test = Closure::new_in(host, |d: f64| d.is_sign_negative());
    let _ = writeln!(
        out,
        "primitives: {} actions={}",
        show(rex.primitives(&f, &mix, &action, &float_of, &test)),
        actions.load(Ordering::SeqCst)
    );
    // A dropped one fails as a generic closure does.
    let gone = Closure::new_in(host, |x: i32| x);
    rex.on_primitive(&gone).expect("onPrimitive");
    drop(gone);

    // 8. Detached: Kotlin owns it; it is dropped once Kotlin lets go (checked from Kotlin after GC).
    DETACHED_DROPPED.store(false, Ordering::SeqCst);
    let flag = DropFlag;
    let detached = Closure::new_in(host, move |event: KeyEvent| {
        let _ = &flag;
        event.code > 0
    });
    let _ = rex.on_key(&detached);
    detached.detach();
    let _ = writeln!(out, "detached pressKey(9): {}", show(rex.press_key(9)));
    out
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_closures(env: JNIEnv, _: *mut c_void, api: i64, h: i64) -> JString {
    new_string(env, &closure_report(&host(api, h)))
}

#[no_mangle]
pub extern "system" fn Java_rex_test_RustKit_detachedDropped(_: JNIEnv, _: *mut c_void) -> u8 {
    DETACHED_DROPPED.load(Ordering::SeqCst) as u8
}

/// Installs detached closures for Kotlin to time: (KeyEvent) -> Boolean and (Int) -> Int.
#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_installBenchClosures(_: JNIEnv, _: *mut c_void, api: i64, h: i64) {
    let host = host(api, h);
    let rex = RexTest::bind(&host).expect("bind");
    let key = Closure::new_in(&host, |event: KeyEvent| event.code >= 0);
    rex.on_key(&key).expect("onKey");
    key.detach();
    let int = Closure::new_in(&host, |x: i32| x + 1);
    rex.on_int(&int).expect("onInt");
    int.detach();
    let primitive = Closure::new_in(&host, |x: i32| x + 1);
    rex.on_primitive(&primitive).expect("onPrimitive");
    primitive.detach();
    // `Action` (nothing in or out) and `Ready` (a Boolean out): they count, so the calls are not optimized away.
    let action = Closure::new_in(&host, || {
        BENCH_ACTIONS.fetch_add(1, Ordering::Relaxed);
    });
    rex.on_action(&action).expect("onAction");
    action.detach();
    let ready = Closure::new_in(&host, || BENCH_ACTIONS.fetch_add(1, Ordering::Relaxed) % 2 == 0);
    rex.on_ready(&ready).expect("onReady");
    ready.detach();
}

/// What the benchmark's `Action` and `Ready` closures count.
static BENCH_ACTIONS: AtomicU64 = AtomicU64::new(0);

/// The floor for Kotlin calling Rust: a static native method, (I)I, nothing else.
#[no_mangle]
pub extern "system" fn Java_rex_test_RustKit_rawEcho(_: JNIEnv, _: *mut c_void, x: i32) -> i32 {
    x.wrapping_add(1)
}

// --- Activity-scoped services (Android only) --------------------------------------------------------

/// Rust's view of the activities: the lifecycle events it received, and the module it calls with ids.
pub struct ActivityWatch {
    module: android_extra::ActivityServices,
    _subscription: Subscription,
    seen: Arc<Mutex<Vec<String>>>,
    /// The same lifecycle from Rex itself (rex::on_activity), with no module's event in between.
    _lifecycle: Subscription,
    lifecycle: Arc<Mutex<Vec<String>>>,
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_watchActivities(
    _: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
) -> i64 {
    let host = host(api, h);
    let module = android_extra::ActivityServices::bind(&host).expect("bind ActivityServices");
    let seen = Arc::new(Mutex::new(Vec::new()));
    let into = seen.clone();
    let subscription = module
        .on_activity_change(move |change| {
            let line = match change {
                Ok(change) => format!("{}:{}", change.activity.0, change.state),
                Err(error) => format!("error {error}"),
            };
            into.lock().unwrap().push(line);
        })
        .expect("subscribe");
    let lifecycle = Arc::new(Mutex::new(Vec::new()));
    let into = lifecycle.clone();
    let lifecycle_subscription = rex::on_activity(move |change| {
        into.lock().unwrap().push(match change {
            rex::android::ActivityChange::Created(id) => format!("{}:created", id.0),
            rex::android::ActivityChange::Destroyed(id) => format!("{}:destroyed", id.0),
        });
    })
    .expect("on_activity");
    Box::into_raw(Box::new(ActivityWatch {
        module,
        _subscription: subscription,
        seen,
        _lifecycle: lifecycle_subscription,
        lifecycle,
    })) as i64
}

/// "events=[..]|ids=[..]|describe(id)=..|env=..": what Rust sees right now about [id].
#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_activityReport(
    env: JNIEnv,
    _: *mut c_void,
    watch: i64,
    id: i32,
) -> JString {
    let watch = &*(watch as *const ActivityWatch);
    let report = format!(
        "events={:?}|lifecycle={:?}|ids={}|describe={}|env={}",
        watch.seen.lock().unwrap(),
        watch.lifecycle.lock().unwrap(),
        show(watch.module.activities().map(|ids| ids.iter().map(|id| id.0).collect::<Vec<_>>())),
        match watch.module.describe(rex::android::ActivityId(id)) {
            Ok(text) => text,
            Err(error) => format!("Err({} {:?})", error.code, error.kind()),
        },
        show(watch.module.environment()),
    );
    new_string(env, &report)
}

/// "current=..|activities=..|front=..|react=..|env=..": what a process that runs only services can and cannot do.
/// `current` is whether `rex::android::host()` finds this process's host without the pointers Kotlin passed.
#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_serviceProcess(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
) -> JString {
    let host = host(api, h);
    let code = |result: rex::Result<String>| match result {
        Ok(text) => text,
        Err(error) => format!("Err({})", error.code),
    };
    let report = match android_extra::ActivityServices::bind(&host) {
        Ok(module) => format!(
            "current={}|activities={}|front={}|react={}|env={}",
            match rex::android::host() {
                Ok(current) if current.id() == host.id() => "this host".to_string(),
                Ok(_) => "another host".to_string(),
                Err(error) => format!("Err({})", error.code),
            },
            show(module.activities().map(|ids| ids.len())),
            code(module.front()),
            code(module.react_package()),
            code(module.environment()),
        ),
        Err(error) => format!("bind failed: {error}"),
    };
    new_string(env, &report)
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_unwatchActivities(_: JNIEnv, _: *mut c_void, watch: i64) {
    drop(Box::from_raw(watch as *mut ActivityWatch));
}

// --- Bytes, string maps, and values over the 256 KiB buffer ------------------------------------------

pub fn values_report(host: &Host) -> String {
    let rex = RexTest::bind(host).expect("bind");
    let mut out = String::new();
    // ByteArray in its JNI slot: one copy each way, and no buffer limit.
    let _ = writeln!(out, "checksum: {}", show(rex.checksum(&[1, 2, 255])));
    let big = vec![7u8; 1_000_000];
    let _ = writeln!(out, "checksum 1 MB: {}", show(rex.checksum(&big)));
    // The other primitive arrays as top-level arguments, also in their JNI slots.
    let ints: Vec<i32> = (1..=1_000_000).collect();
    let _ = writeln!(out, "sumInts 1M: {}", show(rex.sum_ints(&ints)));
    let _ = writeln!(out, "sumLongs: {}", show(rex.sum_longs(&[i64::MAX / 2, 1, -3])));
    let _ = writeln!(out, "sumFloats: {}", show(rex.sum_floats(&[0.5, 0.25, -1.0])));
    let _ = writeln!(out, "sumDoubles: {}", show(rex.sum_doubles(&[1.5, 2.25])));
    let _ = writeln!(out, "countTrue: {}", show(rex.count_true(&[true, false, true, true])));
    let _ = writeln!(out, "sumInts empty: {}", show(rex.sum_ints(&[])));
    let _ = writeln!(out, "scaleAll: {}", show(rex.scale_all("x", &[1.0, 2.5], 2)));
    let _ = writeln!(out, "reversed: {}", show(rex.reversed_bytes(&[1, 2, 3])));
    let mut ramp: Vec<u8> = (0..1_000_000u32).map(|i| i as u8).collect();
    let reversed = rex.reversed_bytes(&ramp).expect("reversed 1 MB");
    ramp.reverse();
    let _ = writeln!(out, "reversed 1 MB: {}", reversed == ramp);
    // ByteArray inside a buffered record.
    let blob = Blob { name: "b".into(), data: vec![9; 1000] };
    let _ = writeln!(out, "blobSize: {}", show(rex.blob_size(&blob)));
    let _ = writeln!(out, "makeBlob: {}", show(rex.make_blob("m", 5).map(|b| (b.name, b.data))));
    // Map<String, List<Int>> in, Map<String, Int> out.
    let scores: std::collections::HashMap<String, Vec<i32>> =
        [("a".to_string(), vec![1, 2]), ("b".to_string(), vec![])].into_iter().collect();
    let totals = rex.totals(&scores).map(|map| {
        let mut entries: Vec<_> = map.into_iter().collect();
        entries.sort();
        entries
    });
    let _ = writeln!(out, "totals: {}", show(totals));
    // Over 256 KiB: 40,000 points are 640 KB of arguments, and of result.
    let points: Vec<Point> = (0..40_000).map(|i| Point { x: i as f64, y: 0.0 }).collect();
    let _ = writeln!(out, "pointCount 640 KB: {}", show(rex.point_count(&points, "big")));
    let many = rex.many_points(40_000);
    let _ = writeln!(out, "manyPoints 640 KB: {}", show(many.map(|p| (p.len(), p.last().map(|l| (l.x, l.y))))));
    // A small call right after, on the same thread: the buffer is still fine.
    let _ = writeln!(out, "after: {}", show(rex.point_count(&points[..2], "small")));
    let text = "x".repeat(300_000);
    let _ = writeln!(out, "greet 300 KB: {}", show(rex.greet(&text).map(|s| s.len())));
    out
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_values(env: JNIEnv, _: *mut c_void, api: i64, h: i64) -> JString {
    new_string(env, &values_report(&host(api, h)))
}

// --- Async closures and Promise results ------------------------------------------------------------

/// A future that is ready `ms` after its first poll, woken from a thread of its own (not a JVM thread).
struct Delay {
    ms: u64,
    started: Option<Arc<AtomicBool>>,
}

fn delay(ms: u64) -> Delay {
    Delay { ms, started: None }
}

impl std::future::Future for Delay {
    type Output = ();
    fn poll(mut self: std::pin::Pin<&mut Self>, cx: &mut std::task::Context<'_>) -> std::task::Poll<()> {
        match &self.started {
            Some(done) if done.load(Ordering::SeqCst) => std::task::Poll::Ready(()),
            Some(_) => std::task::Poll::Pending,
            None => {
                let done = Arc::new(AtomicBool::new(false));
                let (flag, waker, ms) = (done.clone(), cx.waker().clone(), self.ms);
                std::thread::spawn(move || {
                    std::thread::sleep(std::time::Duration::from_millis(ms));
                    flag.store(true, Ordering::SeqCst);
                    waker.wake();
                });
                self.started = Some(done);
                std::task::Poll::Pending
            }
        }
    }
}

/// Counts futures dropped before they finished.
static ASYNC_DROPPED: AtomicUsize = AtomicUsize::new(0);

struct DropCounter(bool);

impl Drop for DropCounter {
    fn drop(&mut self) {
        if !self.0 {
            ASYNC_DROPPED.fetch_add(1, Ordering::SeqCst);
        }
    }
}

fn wait_until(mut condition: impl FnMut() -> bool) -> bool {
    let deadline = std::time::Instant::now() + std::time::Duration::from_secs(10);
    while !condition() {
        if std::time::Instant::now() > deadline {
            return false;
        }
        std::thread::sleep(std::time::Duration::from_millis(5));
    }
    true
}

pub fn async_closure_report(host: &Host) -> String {
    let mut out = String::new();
    let rex = RexTest::bind(host).expect("bind");
    let error = |e: rex::Error| format!("Err({})", e.code);

    // 1. Ready at the first poll: Kotlin gets the value without suspending.
    let ready = AsyncClosure::new_in(host, |x: i32| async move { Ok(x + 1) });
    let _ = writeln!(out, "ready: {}", show(block_on(rex.await_closure(&ready, 41, 0))));

    // 2. Pending, then woken from a non-JVM thread; Kotlin resumes there.
    let later = AsyncClosure::new_in(host, |x: i32| async move {
        delay(20).await;
        Ok(x * 2)
    });
    let _ = writeln!(out, "pending: {}", show(block_on(rex.await_closure(&later, 42, 0))));

    // 3. Errors, ready and late: a coded RexCallException in Kotlin.
    let failing = AsyncClosure::new_in(host, |x: i32| async move {
        if x > 0 {
            delay(5).await;
        }
        Err::<i32, _>(rex::Error::new("E_ASYNC", &format!("bad {x}")))
    });
    let _ = writeln!(out, "error now: {}", show(block_on(rex.await_closure(&failing, 0, 0))));
    let _ = writeln!(out, "error later: {}", show(block_on(rex.await_closure(&failing, 1, 0))));

    // 4. Rust gives up: the Kotlin coroutine is cancelled.
    let giving_up = AsyncClosure::new_in(host, |_: i32| async move {
        delay(5).await;
        Err::<i32, _>(rex::Error::cancelled("rust gave up"))
    });
    let _ = writeln!(out, "rust cancels: {}", show(block_on(rex.await_closure(&giving_up, 1, 0))));

    // 5. Kotlin gives up (withTimeout): the Rust future is dropped, not settled.
    ASYNC_DROPPED.store(0, Ordering::SeqCst);
    let slow = AsyncClosure::new_in(host, |x: i32| async move {
        let mut guard = DropCounter(false);
        delay(5_000).await;
        guard.0 = true;
        Ok(x)
    });
    let _ = writeln!(out, "kotlin cancels: {}", show(block_on(rex.await_closure(&slow, 1, 50))));
    let dropped = wait_until(|| ASYNC_DROPPED.load(Ordering::SeqCst) == 1);
    let _ = writeln!(out, "future dropped: {dropped} pending={}", rex::android::pending_async_calls());

    // 6. The closure dropped while a call is pending: that call finishes; new calls fail.
    let held = AsyncClosure::new_in(host, |x: i32| async move {
        delay(30).await;
        Ok(x * 10)
    });
    let _ = writeln!(out, "onAsync: {}", show(rex.on_async(&held)));
    let mut first = Box::pin(rex.call_async_handler(5));
    let started = poll_once(&mut first).is_pending();
    drop(held);
    let _ = writeln!(out, "dropped while pending: started={started} result={}", show(block_on(first)));
    let _ = writeln!(out, "after drop: {}", show(block_on(rex.call_async_handler(6))));

    // 7. Promise results: a Promise<Int> member settled later on a Kotlin thread.
    let _ = writeln!(out, "tripleLater: {}", show(block_on(rex.triple_later(4, 10))));
    let _ = writeln!(out, "tripleLater rejects: {}", block_on(rex.triple_later(-1, 5)).map_err(error).unwrap_err());
    let mut abandoned = Box::pin(rex.triple_later(9, 30));
    let _ = poll_once(&mut abandoned);
    drop(abandoned);
    let _ = writeln!(out, "after abandoning one: {}", show(block_on(rex.triple_later(2, 0))));

    // 8. (Int) -> Promise<Int>: the module hands the closure's promise back; Rust awaits it.
    let _ = writeln!(out, "relay now: {}", show(block_on(rex.relay(&ready, 6))));
    let _ = writeln!(out, "relay later: {}", show(block_on(rex.relay(&later, 7))));
    let _ = writeln!(out, "relay error: {}", block_on(rex.relay(&failing, 1)).map_err(error).unwrap_err());
    let _ = writeln!(out, "relay rust cancels: {}", block_on(rex.relay(&giving_up, 1)).map_err(error).unwrap_err());

    // 9. Over 256 KiB: a closure argument both ways, and an async result ready now and later.
    let big = "x".repeat(300_000);
    let length = Closure::new_in(host, |text: String| text.len() as i32);
    let _ = writeln!(out, "sync closure 300 KB argument: {}", show(rex.text_length(&length, &big)));
    let echo_now = AsyncClosure::new_in(host, |text: String| async move { Ok(format!("{text}{text}")) });
    let echo_later = AsyncClosure::new_in(host, |text: String| async move {
        delay(5).await;
        Ok(format!("{text}{text}"))
    });
    let _ = writeln!(out, "async 300 KB in, 600 KB out now: {}", show(block_on(rex.await_text(&echo_now, &big))));
    let _ = writeln!(out, "async 300 KB in, 600 KB out later: {}", show(block_on(rex.await_text(&echo_later, &big))));
    let _ = writeln!(out, "small after: {}", show(block_on(rex.await_closure(&ready, 1, 0))));
    let _ = writeln!(out, "pending at end: {}", rex::android::pending_async_calls());
    out
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_asyncClosures(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
    h: i64,
) -> JString {
    new_string(env, &async_closure_report(&host(api, h)))
}

/// `rex_counter::sum()` with nothing handed over from Kotlin: Rust finds librex-core's table through the loaded
/// library and the host through it (rex::android::host), the way an app's own native library (its JNI_OnLoad, or any
/// function it calls) would. Also reports whether the table found that way is the one Kotlin reports.
#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_counterSumUnaided(
    env: JNIEnv,
    _: *mut c_void,
    api: i64,
) -> JString {
    let found = rex::android::library_api().map(|table| table as *const _ as i64);
    new_string(env, &format!("{} same_table={}", show(rex_counter::sum()), found == Some(api)))
}

#[no_mangle]
pub unsafe extern "system" fn Java_rex_test_RustKit_changes(env: JNIEnv, _: *mut c_void, api: i64, h: i64) -> JString {
    new_string(env, &changes::report(&host(api, h)))
}
