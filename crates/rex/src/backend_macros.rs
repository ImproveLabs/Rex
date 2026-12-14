/// The items inside, on the Apple backend only; nothing elsewhere. Generated code uses it for what only Swift
/// modules have (a vtable symbol, a main-actor member), and for each platform's half of a method body.
#[cfg(all(target_vendor = "apple", not(feature = "jvm")))]
#[macro_export]
macro_rules! on_apple {
    ($($body:tt)*) => { $($body)* };
}

#[cfg(not(all(target_vendor = "apple", not(feature = "jvm"))))]
#[macro_export]
macro_rules! on_apple {
    ($($body:tt)*) => {};
}

/// The items or statements inside when the Apple backend calls the Swift modules (no `mock` feature); nothing with
/// `mock`. Generated code puts the vtable binding and each member's call in it.
#[cfg(not(feature = "mock"))]
#[macro_export]
macro_rules! apple_native {
    ($($body:tt)*) => { $($body)* };
}

#[cfg(feature = "mock")]
#[macro_export]
macro_rules! apple_native {
    ($($body:tt)*) => {};
}

/// The items or statements inside when the Apple backend calls mocks (the `mock` feature, [`mock`]); nothing
/// without it. Generated code puts each module's `<Module>Mock` trait and the calls to it in it.
#[cfg(feature = "mock")]
#[macro_export]
macro_rules! apple_mock {
    ($($body:tt)*) => { $($body)* };
}

#[cfg(not(feature = "mock"))]
#[macro_export]
macro_rules! apple_mock {
    ($($body:tt)*) => {};
}

/// The items or statements inside when the generated API of a Kotlin module calls Kotlin: on the Android backend,
/// without the `mock` feature. Generated code puts the binding and each member's call in it.
#[cfg(all(
    not(target_arch = "wasm32"),
    not(all(target_vendor = "apple", not(feature = "jvm"))),
    not(feature = "mock")
))]
#[macro_export]
macro_rules! kotlin_native {
    ($($body:tt)*) => { $($body)* };
}

#[cfg(not(all(
    not(target_arch = "wasm32"),
    not(all(target_vendor = "apple", not(feature = "jvm"))),
    not(feature = "mock")
)))]
#[macro_export]
macro_rules! kotlin_native {
    ($($body:tt)*) => {};
}

/// The items or statements inside when the generated API of a Kotlin module calls a mock ([`mock`]): with the `mock`
/// feature, and on the Apple backend, where no Kotlin runs. Generated code puts each module's `<Module>Mock` trait
/// and the calls to it in it.
#[cfg(not(all(
    not(target_arch = "wasm32"),
    not(all(target_vendor = "apple", not(feature = "jvm"))),
    not(feature = "mock")
)))]
#[macro_export]
macro_rules! kotlin_mock {
    ($($body:tt)*) => { $($body)* };
}

#[cfg(all(
    not(target_arch = "wasm32"),
    not(all(target_vendor = "apple", not(feature = "jvm"))),
    not(feature = "mock")
))]
#[macro_export]
macro_rules! kotlin_mock {
    ($($body:tt)*) => {};
}

/// The items inside, on the Android (JNI) backend only; nothing elsewhere.
#[cfg(all(not(target_arch = "wasm32"), not(all(target_vendor = "apple", not(feature = "jvm")))))]
#[macro_export]
macro_rules! on_android {
    ($($body:tt)*) => { $($body)* };
}

#[cfg(not(all(not(target_arch = "wasm32"), not(all(target_vendor = "apple", not(feature = "jvm"))))))]
#[macro_export]
macro_rules! on_android {
    ($($body:tt)*) => {};
}

/// The items inside on the wasm web backend only.
#[cfg(target_arch = "wasm32")]
#[macro_export]
macro_rules! on_web {
    ($($body:tt)*) => { $($body)* };
}

#[cfg(not(target_arch = "wasm32"))]
#[macro_export]
macro_rules! on_web {
    ($($body:tt)*) => {};
}

#[cfg(all(target_arch = "wasm32", not(feature = "mock")))]
#[macro_export]
macro_rules! web_native {
    ($($body:tt)*) => { $($body)* };
}

#[cfg(not(all(target_arch = "wasm32", not(feature = "mock"))))]
#[macro_export]
macro_rules! web_native {
    ($($body:tt)*) => {};
}

#[cfg(all(target_arch = "wasm32", not(feature = "mock")))]
#[macro_export]
macro_rules! web_mock {
    ($($body:tt)*) => {};
}

#[cfg(not(all(target_arch = "wasm32", not(feature = "mock"))))]
#[macro_export]
macro_rules! web_mock {
    ($($body:tt)*) => { $($body)* };
}
