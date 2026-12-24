///|
/// Non-JS target stubs: native / wasm / wasm-gc enforce static `Int32` and `String` types at compile time.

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
