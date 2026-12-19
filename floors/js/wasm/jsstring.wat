;; JS String Builtins (wasm:js-string) and externref: strings without a copy through
;; linear memory, a record built by a JS import, and a JS closure called through a trampoline.
(module
  (import "wasm:js-string" "length" (func $length (param externref) (result i32)))
  (import "wasm:js-string" "charCodeAt" (func $charCodeAt (param externref i32) (result i32)))
  (import "env" "make10" (func $make10 (param f64 f64 f64 f64 f64 f64 f64 i32 i32 i32) (result externref)))
  (import "env" "invoke" (func $invoke (param externref i32) (result i32)))
  (memory (export "memory") 1)
  ;; Copy a Latin-1 string's code units into memory at 0; return the length.
  (func (export "str_in") (param $s externref) (result i32)
    (local $n i32) (local $i i32)
    (local.set $n (call $length (local.get $s)))
    (block $done
      (loop $next
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (i32.store8 (local.get $i) (call $charCodeAt (local.get $s) (local.get $i)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $next)))
    (local.get $n))
  (func (export "str_len") (param $s externref) (result i32)
    (call $length (local.get $s)))
  (func (export "rec10") (result externref)
    (call $make10 (f64.const 1) (f64.const 2) (f64.const 3.5) (f64.const 4) (f64.const 5) (f64.const 6.25)
      (f64.const 7) (i32.const 1) (i32.const 0) (i32.const 1)))
  (func (export "call_ref_n") (param $f externref) (param $n i32) (result i32)
    (local $i i32) (local $s i32)
    (block $done
      (loop $next
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $s (i32.add (local.get $s) (call $invoke (local.get $f) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $next)))
    (local.get $s))
)
