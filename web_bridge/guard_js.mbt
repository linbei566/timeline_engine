///|
/// JS runtime boundary type guards.
/// MoonBit JS codegen treats `Int32` and `String` parameters as trusted JS primitives,
/// so external JS callers passing `1.5`, `null`, `"3"`, `true`, `Infinity`, or `NaN`
/// must be validated explicitly at the FFI boundary before arithmetic or BigInt conversion.

///|
extern "js" fn js_is_strict_i32(v : Int32) -> Bool =
  #| (v) => typeof v === 'number' && Number.isInteger(v) && v >= -2147483648 && v <= 2147483647

///|
extern "js" fn js_is_strict_string(s : String) -> Bool =
  #| (s) => typeof s === 'string'

///|
extern "js" fn js_is_strict_bool(b : Bool) -> Bool =
  #| (b) => typeof b === 'boolean'
