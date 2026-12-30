///|
/// Validate strings before stringify can visit an unpaired surrogate.
/// Cap nesting on both paths, including the envelope containers. The
/// standard parser can switch to an explicit stack for deeper input.
pub fn valid_tree(value : Json, remaining : Int32) -> Bool {
  match value {
    Object(fields) => {
      if remaining <= 0 {
        return false
      }
      for k, v in fields {
        if !is_well_formed_utf16(k) || !valid_tree(v, remaining - 1) {
          return false
        }
      }
      true
    }
    Array(items) =>
      remaining > 0 && items.all(item => valid_tree(item, remaining - 1))
    String(s) => is_well_formed_utf16(s)
    Number(n, repr~) => {
      if !n.is_finite() {
        return false
      }
      // Json::stringify writes an explicitly supplied number representation
      // verbatim, so check that it denotes exactly one matching number.
      if repr is Some(s) {
        if !is_well_formed_utf16(s) {
          return false
        }
        let parsed = @json.parse(s) catch { _ => return false }
        parsed is Number(v, ..) && v == n
      } else {
        true
      }
    }
    _ => true
  }
}
