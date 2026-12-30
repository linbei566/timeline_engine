///|
/// Typed MoonBit callers need no JS checks. On the Wasm-GC web target,
/// web/wasm-bridge.js validates JS primitives before Wasm coerces them.

///|
fn js_is_strict_i32(_v : Int32) -> Bool {
  true
}

///|
fn js_is_strict_string(_s : String) -> Bool {
  true
}

///|
fn js_is_strict_bool(_b : Bool) -> Bool {
  true
}
