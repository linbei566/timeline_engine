///|
/// Compare arbitrary seek positions, including days without an occurrence,
/// against the independent bounded calendar expander.
test "lazy recurrence seeks match eager expansion before, at and after the daily clock" {
  let patterns : Array[RecurrencePattern] = [
    Daily,
    EveryNDays(1),
    EveryNDays(37),
    EveryNDays(2147483647),
    Weekly([Sun, Mon, Sun, Thu]),
    Weekly([Sat]),
    Monthly(29, Skip),
    Monthly(30, ClampToMonthEnd),
    Monthly(31, Skip),
    Monthly(31, ClampToMonthEnd),
  ]
  for year in [1, 1899, 1969, 1999, 2099, 9998] {
    let start_date = CalendarDate::new(year, 1, 25).unwrap()
    let end_date = CalendarDate::new(year + 1, 12, 29).unwrap()
    for pattern in patterns {
      let rule : RecurringRule[Unit] = {
        rule_id: "calendar",
        start_date,
        end_date,
        hour: 10,
        minute: 37,
        pattern,
        payload: fn(_) { () },
      }
      let expected = generate_recurring_events(rule).unwrap()
      let frozen = freeze_recurring_rule(rule)
      let mut i = 0
      let offsets = [-1L, 0L, 1L]
      for day = start_date.to_epoch_days() - 1L
          day <= end_date.to_epoch_days() + 1L
          day = day + 1L {
        for delta in offsets {
          let lower = day * 1440L + 637L + delta
          while i < expected.length() &&
                expected[i].at.to_epoch_minutes() < lower {
            i = i + 1
          }
          let want = if i < expected.length() {
            Some(expected[i].at.to_epoch_minutes())
          } else {
            None
          }
          assert_eq(next_occurrence_minute(frozen, lower), want)
        }
      }
    }
  }
}

///|
test "lazy recurrence handles Int64 limits and never constructs unselected payloads" {
  let weekdays : Array[Weekday] = [Mon, Mon]
  let rule : RecurringRule[Unit] = {
    rule_id: "limits",
    start_date: CalendarDate::new(1, 1, 1).unwrap(),
    end_date: CalendarDate::new(9999, 12, 31).unwrap(),
    hour: 0,
    minute: 0,
    pattern: Weekly(weekdays),
    payload: fn(_) { abort("seeking must never run a payload factory") },
  }
  let frozen = freeze_recurring_rule(rule)
  weekdays[0] = Tue
  weekdays[1] = Sun
  assert_eq(frozen.pattern, Weekly([Mon]))
  assert_eq(
    next_occurrence_minute(frozen, -9223372036854775807L - 1L),
    Some(min_epoch_minutes),
  )
  assert_eq(next_occurrence_minute(frozen, max_epoch_minutes), None)
  let huge = { ..rule, pattern: EveryNDays(2147483647), }
  assert_eq(next_occurrence_minute(huge, min_epoch_minutes + 1L), None)
  let monthly = { ..rule, pattern: Monthly(31, Skip), hour: 23, minute: 59, }
  assert_eq(
    next_occurrence_minute(monthly, max_epoch_minutes),
    Some(max_epoch_minutes),
  )
  assert_eq(next_occurrence_minute(monthly, max_epoch_minutes + 1L), None)
  assert_eq(next_occurrence_minute(monthly, 9223372036854775807L), None)
  assert_eq(
    next_occurrence_minute(
      { ..monthly, pattern: Monthly(30, Skip), },
      max_epoch_minutes,
    ),
    None,
  )
}
