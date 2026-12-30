///|
pub fn is_well_formed_utf16(s : String) -> Bool {
  let len = s.length()
  let mut i = 0
  while i < len {
    let cu = s[i].to_int()
    if cu >= 0xD800 && cu <= 0xDBFF {
      if i + 1 >= len {
        return false
      }
      let next_cu = s[i + 1].to_int()
      if next_cu < 0xDC00 || next_cu > 0xDFFF {
        return false
      }
      i = i + 2
    } else if cu >= 0xDC00 && cu <= 0xDFFF {
      return false
    } else {
      i = i + 1
    }
  }
  true
}

///|
/// Replace any unpaired UTF-16 surrogates with U+FFFD so JSON stringification can never panic.
pub fn sanitize_utf16(s : String) -> String {
  if is_well_formed_utf16(s) {
    return s
  }
  let buf = StringBuilder()
  let len = s.length()
  let mut i = 0
  while i < len {
    let cu = s[i].to_int()
    if cu >= 0xD800 && cu <= 0xDBFF {
      if i + 1 < len {
        let next_cu = s[i + 1].to_int()
        if next_cu >= 0xDC00 && next_cu <= 0xDFFF {
          let cp = 0x10000 + ((cu - 0xD800) << 10) + (next_cu - 0xDC00)
          buf.write_char(cp.unsafe_to_char())
          i = i + 2
          continue
        }
      }
      buf.write_char('\u{FFFD}')
      i = i + 1
    } else if cu >= 0xDC00 && cu <= 0xDFFF {
      buf.write_char('\u{FFFD}')
      i = i + 1
    } else {
      buf.write_char(cu.unsafe_to_char())
      i = i + 1
    }
  }
  buf.to_string()
}
