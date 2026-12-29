///|
/// Own the only mutable part of a validated schedule. A set of weekdays
/// always fits in seven entries, even for a very repetitive input.
fn[E] freeze_recurring_rule(rule : RecurringRule[E]) -> RecurringRule[E] {
  match rule.pattern {
    Weekly(days) => {
      let unique : Array[Weekday] = []
      for day in days {
        if !unique.contains(day) {
          unique.push(day)
        }
      }
      { ..rule, pattern: Weekly(unique), }
    }
    _ => rule
  }
}

///|
/// Seek a validated rule without generating payloads or walking from its
/// start. Round up a nonnegative distance from its first possible clock
/// time, so dates before 1970 and extreme Int64 bounds behave identically.
fn[E] next_occurrence_minute(rule : RecurringRule[E], lower : Int64) -> Int64? {
  let clock = (rule.hour * 60 + rule.minute).to_int64()
  let end_day = rule.end_date.to_epoch_days()
  if lower > end_day * 1440L + clock {
    return None
  }
  let start_day = rule.start_date.to_epoch_days()
  let first = start_day * 1440L + clock
  let offset = if lower <= first { 0L } else { (lower - first + 1439L) / 1440L }
  let day = start_day + offset
  let candidate = match rule.pattern {
    Daily => day
    EveryNDays(n) => {
      let step = n.to_int64()
      start_day + (offset + step - 1L) / step * step
    }
    Weekly(days) => {
      let today = weekday_index(weekday_from_epoch_days(day))
      let mut best = 7
      for wd in days {
        let distance = (weekday_index(wd) - today + 7) % 7
        if distance < best {
          best = distance
        }
      }
      day + best.to_int64()
    }
    Monthly(anchor, policy) => {
      // day is in [start_day, end_day]. A missing day can skip at most
      // one month, since no two consecutive months have fewer than 31 days.
      let from = from_epoch_days_unchecked(day)
      for y = from.year, m = from.month {
        let size = days_in_month(y, m)
        if anchor <= size || policy == ClampToMonthEnd {
          let d = if anchor <= size { anchor } else { size }
          let date : CalendarDate = { year: y, month: m, day: d, }
          if date >= from {
            break date.to_epoch_days()
          }
        }
        if y == rule.end_date.year && m == rule.end_date.month {
          return None
        }
        if m == 12 {
          continue y + 1, 1
        } else {
          continue y, m + 1
        }
      }
    }
  }
  if candidate <= end_day {
    Some(candidate * 1440L + clock)
  } else {
    None
  }
}
