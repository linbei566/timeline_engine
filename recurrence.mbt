///|
/// Pure, standalone recurring-event generator (`v0.3.0`, Direction C).
/// Generate a bounded array for inspection or static binding. For an on-demand
/// schedule, pass the rules directly as recurring_rules to start, try_start or load.

///|
/// Strategy when a monthly recurrence targets a day (e.g. 31) that does not exist
/// in a shorter month (e.g. February or April).
#derive(Eq, Debug)
pub(all) enum MonthEndPolicy {
  Skip
  ClampToMonthEnd
}

///|
/// Calendar recurrence cadence.
/// Note: `Daily` reuses `EveryNDays(1)` internally so both share identical semantics.
#derive(Eq, Debug)
pub(all) enum RecurrencePattern {
  Daily
  EveryNDays(Int32)
  Weekly(Array[Weekday])
  Monthly(Int32, MonthEndPolicy)
}

///|
/// Configuration for generating deterministic bounded `ScheduledEvent[E]` instances.
/// Each emitted event gets canonical ID `rule_id + "@" + at.format()`.
/// A lazy binding reserves this ID pattern even on skipped dates. Use unique
/// rule IDs and deterministic payload factories safe to call during replay.
pub(all) struct RecurringRule[E] {
  rule_id : String
  pattern : RecurrencePattern
  start_date : CalendarDate
  end_date : CalendarDate
  hour : Int32
  minute : Int32
  payload : (GameTime) -> E
}

///|
fn weekday_index(w : Weekday) -> Int32 {
  match w {
    Mon => 0
    Tue => 1
    Wed => 2
    Thu => 3
    Fri => 4
    Sat => 5
    Sun => 6
  }
}

///|
fn[E] validate_recurring_rule(
  rule : RecurringRule[E],
  max_events : Int32,
) -> Result[Unit, EngineError] {
  if rule.rule_id == "" {
    return Err(InvalidStaticEvent("recurring rule_id must not be empty"))
  }
  if !rule.start_date.is_valid() || !rule.end_date.is_valid() {
    return Err(
      InvalidStaticEvent("recurring rule start_date or end_date is invalid"),
    )
  }
  if rule.start_date > rule.end_date {
    return Err(InvalidStaticEvent("recurring rule start_date exceeds end_date"))
  }
  if rule.hour < 0 || rule.hour > 23 || rule.minute < 0 || rule.minute > 59 {
    return Err(
      InvalidStaticEvent("recurring rule hour or minute is out of range"),
    )
  }
  if max_events < 0 {
    return Err(
      RecurrenceBudgetExceeded("max_events budget must not be negative"),
    )
  }
  match rule.pattern {
    Daily => Ok(())
    EveryNDays(n) =>
      if n < 1 {
        Err(InvalidStaticEvent("EveryNDays interval must be at least 1"))
      } else {
        Ok(())
      }
    Weekly(days) =>
      if days.is_empty() {
        Err(InvalidStaticEvent("Weekly weekday set must not be empty"))
      } else {
        Ok(())
      }
    Monthly(dom, _) =>
      if dom < 1 || dom > 31 {
        Err(InvalidStaticEvent("Monthly day_of_month must be in 1..31"))
      } else {
        Ok(())
      }
  }
}

///|
fn[E] push_recurring_event(
  out : Array[ScheduledEvent[E]],
  rule : RecurringRule[E],
  date : CalendarDate,
  max_events : Int32,
) -> Result[Unit, EngineError] {
  if out.length() >= max_events {
    return Err(
      RecurrenceBudgetExceeded(
        "recurring rule '" +
        rule.rule_id +
        "' exceeded max_events budget (" +
        max_events.to_string() +
        ")",
      ),
    )
  }
  match GameTime::new(date.year, date.month, date.day, rule.hour, rule.minute) {
    None =>
      Err(
        InvalidStaticEvent(
          "recurring rule '" + rule.rule_id + "' produced invalid timestamp",
        ),
      )
    Some(at) => {
      out.push({
        id: rule.rule_id + "@" + at.format(),
        at,
        payload: (rule.payload)(at),
      })
      Ok(())
    }
  }
}

///|
fn[E] generate_every_n_days(
  rule : RecurringRule[E],
  interval_days : Int32,
  eff_start : CalendarDate,
  eff_end : CalendarDate,
  max_events : Int32,
) -> Result[Array[ScheduledEvent[E]], EngineError] {
  let out : Array[ScheduledEvent[E]] = []
  let rule_start_epoch = rule.start_date.to_epoch_days()
  let eff_start_epoch = eff_start.to_epoch_days()
  let eff_end_epoch = eff_end.to_epoch_days()
  let step = interval_days.to_int64()
  // Align first candidate >= eff_start_epoch to rule_start_epoch + k * step.
  let offset = eff_start_epoch - rule_start_epoch
  let rem = offset % step
  let mut cur = if rem == 0L {
    eff_start_epoch
  } else {
    eff_start_epoch + (step - rem)
  }
  while cur <= eff_end_epoch {
    match CalendarDate::try_from_epoch_days(cur) {
      None => break
      Some(d) =>
        match push_recurring_event(out, rule, d, max_events) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
    }
    if cur > max_epoch_days - step {
      break
    }
    cur = cur + step
  }
  Ok(out)
}

///|
fn[E] generate_weekly(
  rule : RecurringRule[E],
  days : Array[Weekday],
  eff_start : CalendarDate,
  eff_end : CalendarDate,
  max_events : Int32,
) -> Result[Array[ScheduledEvent[E]], EngineError] {
  let mask : Array[Bool] = [false, false, false, false, false, false, false]
  let mut any_day = false
  for i = 0; i < days.length(); i = i + 1 {
    mask[weekday_index(days[i])] = true
    any_day = true
  }
  let out : Array[ScheduledEvent[E]] = []
  if !any_day {
    return Ok(out)
  }
  let mut cur = eff_start.to_epoch_days()
  let end_epoch = eff_end.to_epoch_days()
  while cur <= end_epoch {
    let wd = weekday_from_epoch_days(cur)
    if mask[weekday_index(wd)] {
      match CalendarDate::try_from_epoch_days(cur) {
        None => break
        Some(d) =>
          match push_recurring_event(out, rule, d, max_events) {
            Err(e) => return Err(e)
            Ok(_) => ()
          }
      }
    }
    if cur >= max_epoch_days {
      break
    }
    cur = cur + 1L
  }
  Ok(out)
}

///|
fn[E] generate_monthly(
  rule : RecurringRule[E],
  anchor_dom : Int32,
  month_end : MonthEndPolicy,
  eff_start : CalendarDate,
  eff_end : CalendarDate,
  max_events : Int32,
) -> Result[Array[ScheduledEvent[E]], EngineError] {
  let out : Array[ScheduledEvent[E]] = []
  let mut y = eff_start.year
  let mut m = eff_start.month
  while y < eff_end.year || (y == eff_end.year && m <= eff_end.month) {
    let dim = days_in_month(y, m)
    // Always evaluate against the original `anchor_dom` so Jan 31 -> Feb 28 -> Mar 31 never drifts.
    let day_opt : Int32? = if anchor_dom <= dim {
      Some(anchor_dom)
    } else {
      match month_end {
        Skip => None
        ClampToMonthEnd => Some(dim)
      }
    }
    match day_opt {
      None => ()
      Some(d_num) =>
        match CalendarDate::new(y, m, d_num) {
          None => ()
          Some(d) =>
            if d >= eff_start && d <= eff_end {
              match push_recurring_event(out, rule, d, max_events) {
                Err(e) => return Err(e)
                Ok(_) => ()
              }
            }
        }
    }
    if m == 12 {
      if y >= 9999 {
        break
      }
      y = y + 1
      m = 1
    } else {
      m = m + 1
    }
  }
  Ok(out)
}

///|
/// Generate all deterministic recurring `ScheduledEvent[E]` occurrences across
/// `[rule.start_date, rule.end_date]`, failing explicitly with `RecurrenceBudgetExceeded`
/// if more than `max_events` occurrences would be produced (never truncating silently).
pub fn[E] generate_recurring_events(
  rule : RecurringRule[E],
  max_events~ : Int32 = 4096,
) -> Result[Array[ScheduledEvent[E]], EngineError] {
  generate_recurring_events_in_window(
    rule,
    rule.start_date,
    rule.end_date,
    max_events~,
  )
}

///|
/// Generate recurring occurrences intersecting `[window_start, window_end]` while keeping
/// `EveryNDays` phase and `Monthly` anchor day strictly aligned to `rule.start_date`.
pub fn[E] generate_recurring_events_in_window(
  rule : RecurringRule[E],
  window_start : CalendarDate,
  window_end : CalendarDate,
  max_events~ : Int32 = 4096,
) -> Result[Array[ScheduledEvent[E]], EngineError] {
  match validate_recurring_rule(rule, max_events) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if !window_start.is_valid() || !window_end.is_valid() {
    return Err(
      InvalidStaticEvent("recurrence window_start or window_end is invalid"),
    )
  }
  if window_start > window_end {
    return Err(InvalidStaticEvent("recurrence window_start exceeds window_end"))
  }
  let eff_start = if window_start > rule.start_date {
    window_start
  } else {
    rule.start_date
  }
  let eff_end = if window_end < rule.end_date {
    window_end
  } else {
    rule.end_date
  }
  if eff_start > eff_end {
    return Ok([])
  }
  match rule.pattern {
    Daily => generate_every_n_days(rule, 1, eff_start, eff_end, max_events)
    EveryNDays(n) =>
      generate_every_n_days(rule, n, eff_start, eff_end, max_events)
    Weekly(days) => generate_weekly(rule, days, eff_start, eff_end, max_events)
    Monthly(dom, policy) =>
      generate_monthly(rule, dom, policy, eff_start, eff_end, max_events)
  }
}
