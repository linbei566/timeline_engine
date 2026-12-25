///|
/// Pure Gregorian calendar date with strict validation.
/// Fields are publicly readable and pattern-matchable, while external construction
/// and mutation are forbidden at compile time — use `CalendarDate::new`, `parse`,
/// or `try_*` arithmetic helpers.
#derive(Eq, Compare, Debug)
pub struct CalendarDate {
  year : Int32
  month : Int32
  day : Int32
}

///|
/// Pure in-game timestamp down to minute precision.
/// Fields are publicly readable and pattern-matchable, while external construction
/// and mutation are forbidden at compile time — use `GameTime::new`, `parse`,
/// or `try_*` arithmetic helpers.
#derive(Eq, Compare, Debug)
pub struct GameTime {
  year : Int32
  month : Int32
  day : Int32
  hour : Int32
  minute : Int32
}

///|
/// Day of week in the proleptic Gregorian calendar (`Mon` .. `Sun`).
#derive(Eq, Debug)
pub(all) enum Weekday {
  Mon
  Tue
  Wed
  Thu
  Fri
  Sat
  Sun
}

///|
/// Return `true` if `year` is a Gregorian leap year.
pub fn is_leap_year(year : Int32) -> Bool {
  (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
}

///|
/// Return the number of days in `month` (1..12) of `year`, or `0` for invalid months.
pub fn days_in_month(year : Int32, month : Int32) -> Int32 {
  match month {
    1 | 3 | 5 | 7 | 8 | 10 | 12 => 31
    4 | 6 | 9 | 11 => 30
    2 => if is_leap_year(year) { 29 } else { 28 }
    _ => 0
  }
}

///|
/// Construct a strictly validated Gregorian date in `0001-01-01..9999-12-31`.
/// Returns `None` for out-of-range or invalid dates (such as non-leap Feb 29 or Feb 30).
pub fn CalendarDate::new(
  year : Int32,
  month : Int32,
  day : Int32,
) -> CalendarDate? {
  if year < 1 || year > 9999 {
    return None
  }
  if month < 1 || month > 12 {
    return None
  }
  let max_day = days_in_month(year, month)
  if day < 1 || day > max_day {
    return None
  }
  Some({ year, month, day, })
}

///|
/// Re-validate a CalendarDate struct (internal defense-in-depth against invalid values).
pub fn CalendarDate::is_valid(self : CalendarDate) -> Bool {
  CalendarDate::new(self.year, self.month, self.day) is Some(_)
}

///|
/// Re-validate a GameTime struct (internal defense-in-depth against invalid values).
pub fn GameTime::is_valid(self : GameTime) -> Bool {
  GameTime::new(self.year, self.month, self.day, self.hour, self.minute)
  is Some(_)
}

///|
/// Convert a validated Gregorian date into days since 1970-01-01 (Howard Hinnant's O(1) algorithm).
pub fn CalendarDate::to_epoch_days(self : CalendarDate) -> Int64 {
  let y0 = self.year.to_int64()
  let m0 = self.month.to_int64()
  let d0 = self.day.to_int64()
  let y = if m0 <= 2L { y0 - 1L } else { y0 }
  let era = (if y >= 0L { y } else { y - 399L }) / 400L
  let yoe = y - era * 400L
  let mp = if m0 > 2L { m0 - 3L } else { m0 + 9L }
  let doy = (153L * mp + 2L) / 5L + d0 - 1L
  let doe = yoe * 365L + yoe / 4L - yoe / 100L + doy
  era * 146097L + doe - 719468L
}

///|
fn from_epoch_days_unchecked(z_in : Int64) -> CalendarDate {
  let z = z_in + 719468L
  let era = (if z >= 0L { z } else { z - 146096L }) / 146097L
  let doe = z - era * 146097L
  let yoe = (doe - doe / 1460L + doe / 36524L - doe / 146096L) / 365L
  let y = yoe + era * 400L
  let doy = doe - (365L * yoe + yoe / 4L - yoe / 100L)
  let mp = (5L * doy + 2L) / 153L
  let d = doy - (153L * mp + 2L) / 5L + 1L
  let m = if mp < 10L { mp + 3L } else { mp - 9L }
  let final_y = if m <= 2L { y + 1L } else { y }
  { year: final_y.to_int(), month: m.to_int(), day: d.to_int(), }
}

///|
/// Minimum supported epoch day count (`0001-01-01`, relative to `1970-01-01`).
pub let min_epoch_days : Int64 = -719162L // 0001-01-01

///|
/// Maximum supported epoch day count (`9999-12-31`, relative to `1970-01-01`).
pub let max_epoch_days : Int64 = 2932896L // 9999-12-31

///|
/// Minimum supported epoch minute count (`0001-01-01 00:00`).
pub let min_epoch_minutes : Int64 = -719162L * 1440L

///|
/// Maximum supported epoch minute count (`9999-12-31 23:59`).
pub let max_epoch_minutes : Int64 = 2932896L * 1440L + 1439L

///|
/// Checked conversion from days since 1970-01-01 into a validated CalendarDate (0001-01-01..9999-12-31).
pub fn CalendarDate::try_from_epoch_days(z_in : Int64) -> CalendarDate? {
  if z_in < min_epoch_days || z_in > max_epoch_days {
    None
  } else {
    Some(from_epoch_days_unchecked(z_in))
  }
}

///|
/// Checked date addition: returns None if `self` is invalid or result falls outside 0001-01-01..9999-12-31.
pub fn CalendarDate::try_add_days(
  self : CalendarDate,
  delta_days : Int32,
) -> CalendarDate? {
  if !self.is_valid() {
    return None
  }
  CalendarDate::try_from_epoch_days(
    self.to_epoch_days() + delta_days.to_int64(),
  )
}

///|
fn weekday_from_epoch_days(epoch_days : Int64) -> Weekday {
  // 1970-01-01 (epoch_days = 0) was Thursday (index 3 when Mon = 0 .. Sun = 6).
  let rem = ((epoch_days + 3L) % 7L + 7L) % 7L
  match rem.to_int() {
    0 => Mon
    1 => Tue
    2 => Wed
    3 => Thu
    4 => Fri
    5 => Sat
    _ => Sun
  }
}

///|
/// Compute the day of week (`Mon` .. `Sun`) for a validated `CalendarDate` in O(1) time.
pub fn CalendarDate::weekday(self : CalendarDate) -> Weekday {
  weekday_from_epoch_days(self.to_epoch_days())
}

///|
/// Checked day-of-week helper returning `None` if `self` is not a valid calendar date.
pub fn CalendarDate::try_weekday(self : CalendarDate) -> Weekday? {
  if !self.is_valid() {
    None
  } else {
    Some(self.weekday())
  }
}

///|
/// Construct a strictly validated minute-precision timestamp in `0001-01-01 00:00..9999-12-31 23:59`.
/// Returns `None` if the date, hour (`0..23`), or minute (`0..59`) is out of range.
pub fn GameTime::new(
  year : Int32,
  month : Int32,
  day : Int32,
  hour : Int32,
  minute : Int32,
) -> GameTime? {
  match CalendarDate::new(year, month, day) {
    None => None
    Some(_) =>
      if hour < 0 || hour > 23 || minute < 0 || minute > 59 {
        None
      } else {
        Some({ year, month, day, hour, minute, })
      }
  }
}

///|
/// Extract the calendar date component (`YYYY-MM-DD`) from a `GameTime`.
pub fn GameTime::date(self : GameTime) -> CalendarDate {
  { year: self.year, month: self.month, day: self.day, }
}

///|
/// Compute the day of week (`Mon` .. `Sun`) for a validated `GameTime` in O(1) time.
pub fn GameTime::weekday(self : GameTime) -> Weekday {
  self.date().weekday()
}

///|
/// Checked calendar-date replacement: returns None if either `self` or `target` is invalid.
pub fn GameTime::try_with_date(
  self : GameTime,
  target : CalendarDate,
) -> GameTime? {
  if !self.is_valid() || !target.is_valid() {
    return None
  }
  Some({
    year: target.year,
    month: target.month,
    day: target.day,
    hour: self.hour,
    minute: self.minute,
  })
}

///|
/// Convert a validated `GameTime` into signed minutes since `1970-01-01 00:00`.
pub fn GameTime::to_epoch_minutes(self : GameTime) -> Int64 {
  let days = self.date().to_epoch_days()
  days * 1440L + self.hour.to_int64() * 60L + self.minute.to_int64()
}

///|
fn from_epoch_minutes_unchecked(total_minutes : Int64) -> GameTime {
  let mut days = total_minutes / 1440L
  let mut rem = total_minutes % 1440L
  if rem < 0L {
    rem = rem + 1440L
    days = days - 1L
  }
  let date = from_epoch_days_unchecked(days)
  let hour = (rem / 60L).to_int()
  let minute = (rem % 60L).to_int()
  { year: date.year, month: date.month, day: date.day, hour, minute, }
}

///|
/// Checked conversion from epoch minutes into a validated GameTime (0001-01-01 00:00..9999-12-31 23:59).
pub fn GameTime::try_from_epoch_minutes(total_minutes : Int64) -> GameTime? {
  if total_minutes < min_epoch_minutes || total_minutes > max_epoch_minutes {
    None
  } else {
    Some(from_epoch_minutes_unchecked(total_minutes))
  }
}

///|
/// Checked minute addition: guards against invalid `self`, Int64 overflow, and years outside 0001..9999.
pub fn GameTime::try_add_minutes(
  self : GameTime,
  delta_minutes : Int64,
) -> GameTime? {
  if !self.is_valid() {
    return None
  }
  let base = self.to_epoch_minutes()
  if delta_minutes > 0L && base > max_epoch_minutes - delta_minutes {
    return None
  }
  if delta_minutes < 0L && base < min_epoch_minutes - delta_minutes {
    return None
  }
  GameTime::try_from_epoch_minutes(base + delta_minutes)
}

///|
/// Checked day addition preserving `HH:MM`: guards against invalid `self` and years outside 0001..9999.
pub fn GameTime::try_add_days(self : GameTime, delta_days : Int32) -> GameTime? {
  if !self.is_valid() {
    return None
  }
  self.try_add_minutes(delta_days.to_int64() * 1440L)
}

///|
fn pad2(n : Int32) -> String {
  if n < 0 {
    n.to_string()
  } else if n < 10 {
    "0" + n.to_string()
  } else {
    n.to_string()
  }
}

///|
fn pad4(n : Int32) -> String {
  if n < 0 {
    n.to_string()
  } else if n < 10 {
    "000" + n.to_string()
  } else if n < 100 {
    "00" + n.to_string()
  } else if n < 1000 {
    "0" + n.to_string()
  } else {
    n.to_string()
  }
}

///|
/// Format a `CalendarDate` as zero-padded `"YYYY-MM-DD"`.
pub fn CalendarDate::format(self : CalendarDate) -> String {
  pad4(self.year) + "-" + pad2(self.month) + "-" + pad2(self.day)
}

///|
/// Format a `GameTime` as zero-padded `"YYYY-MM-DD HH:MM"`.
pub fn GameTime::format(self : GameTime) -> String {
  self.date().format() + " " + pad2(self.hour) + ":" + pad2(self.minute)
}

///|
fn parse_uint_slice(s : String, start : Int32, end : Int32) -> Int32? {
  if start < 0 || end <= start || end > s.length() {
    return None
  }
  let mut acc = 0
  for i = start; i < end; i = i + 1 {
    let ch = s[i]
    if ch < '0' || ch > '9' {
      return None
    }
    acc = acc * 10 + (ch.to_int() - '0'.to_int())
  }
  Some(acc)
}

///|
/// Parse strict "YYYY-MM-DD" format.
pub fn CalendarDate::parse(s : String) -> CalendarDate? {
  if s.length() != 10 {
    return None
  }
  if s[4] != '-' || s[7] != '-' {
    return None
  }
  match
    (
      parse_uint_slice(s, 0, 4),
      parse_uint_slice(s, 5, 7),
      parse_uint_slice(s, 8, 10),
    ) {
    (Some(y), Some(m), Some(d)) => CalendarDate::new(y, m, d)
    _ => None
  }
}

///|
/// Parse strict "YYYY-MM-DD HH:MM" format.
pub fn GameTime::parse(s : String) -> GameTime? {
  if s.length() != 16 {
    return None
  }
  if s[4] != '-' || s[7] != '-' || s[10] != ' ' || s[13] != ':' {
    return None
  }
  match
    (
      parse_uint_slice(s, 0, 4),
      parse_uint_slice(s, 5, 7),
      parse_uint_slice(s, 8, 10),
      parse_uint_slice(s, 11, 13),
      parse_uint_slice(s, 14, 16),
    ) {
    (Some(y), Some(m), Some(d), Some(h), Some(min)) =>
      GameTime::new(y, m, d, h, min)
    _ => None
  }
}
