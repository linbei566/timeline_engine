///|
fn sample_painting() -> Painting {
  let e = @engine.TimelineEngine::start(paint_rules())
  ignore(e.act({ colors: ["墨🌙"], }).unwrap())
  e.save()
}

///|
fn read_painting(s : String) -> Result[Painting, @engine.EngineError] {
  @save_json.decode(s)
}

///|
test "save limits are inclusive, symmetric and checked before converting payloads" {
  let data = sample_painting()
  let raw = @save_json.encode(data).unwrap()
  let exact : @save_json.Limits = {
    max_chars: raw.length(),
    max_actions: 1,
    max_memories: 1,
  }
  let restored : Painting = @save_json.decode(raw, limits=exact).unwrap()
  assert_eq(restored, data)
  assert_eq(@save_json.encode(data, limits=exact).unwrap(), raw)
  for
    limits in [
      { ..exact, max_chars: raw.length() - 1, },
      { ..exact, max_actions: 0, },
      { ..exact, max_memories: 0, },
      { ..exact, max_memories: -1, },
    ] {
    assert_true(@save_json.encode(data, limits~) is Err(CorruptedSave(_)))
    let bad : Result[Painting, @engine.EngineError] = @save_json.decode(
      raw,
      limits~,
    )
    assert_true(bad is Err(CorruptedSave(_)))
  }
  let mut calls = 0
  let limits = { ..exact, max_memories: 0, }
  let bad : Result[Painting, @engine.EngineError] = @save_json.decode_with(
    raw,
    limits~,
    decode_action=fn(_) {
      calls += 1
      Ok(data.active_actions[0].payload)
    },
    decode_memory=fn(_) {
      calls += 1
      Ok(data.memories[0])
    },
  )
  assert_true(bad is Err(CorruptedSave(_)))
  assert_eq(calls, 0)
}

///|
test "v2 fields reject malformed, ambiguous, out of range and unsupported values" {
  let data = sample_painting()
  let raw = @save_json.encode(data).unwrap()
  for input in ["", "[]", "null", "{", "{}", raw + "{}"] {
    assert_true(read_painting(input) is Err(CorruptedSave(_)))
  }
  for
    (old, new) in [
      ("\"carry_seconds\":0", "\"carry_seconds\":60"),
      ("\"carry_seconds\":0", "\"carry_seconds\":0,\"carry_seconds\":1"),
      ("\"carry_seconds\":0", "\"carry_seconds\":-1"),
      ("\"seq\":1", "\"seq\":1.5"),
      ("\"seq\":1", "\"seq\":2147483648"),
      ("\"seq\":1", "\"seq\":-2147483649"),
      ("\"next_seq\":2", "\"next_seq\":0"),
      ("\"max_jumps\":null", "\"max_jumps\":-1"),
      (
        "\"max_jumps\":null", "\"max_jumps\":0,\"unknown\":false,\"max_jumps\":null",
      ),
      ("\"jumps_used\":0", "\"jumps_used\":-1"),
      ("\"after_minute_events\":true", "\"after_minute_events\":1"),
      ("\"payload\"", "\"missing\""),
      ("\"memories\"", "\"gone\""),
      ("\"colors\"", "\"other\""),
      ("\"samples\"", "\"other\""),
      ("2024-02-29", "2024-02-30"),
      ("auto_events_first", "neither"),
      ("apply_at_completion", "tomorrow"),
      ("unreachable", "away"),
      ("no_op", "noop"),
    ] {
    let candidate = raw.replace(old~, new~)
    assert_true(candidate != raw)
    assert_true(read_painting(candidate) is Err(CorruptedSave(_)))
  }
  assert_true(
    read_painting(
      raw.replace(old="\"format_version\":2", new="\"format_version\":3"),
    )
    is Err(SaveVersionMismatch(_)),
  )
  assert_true(
    @save_json.encode({ ..data, format_version: 3, })
    is Err(SaveVersionMismatch(_)),
  )
  assert_true(
    @save_json.encode({ ..data, max_jumps: Some(0), jumps_used: 1, })
    is Err(CorruptedSave(_)),
  )
}

///|
test "structural decoding does not grant authority to replay an invalid action" {
  let rules = paint_rules()
  let active = sample_painting()
  let action = active.active_actions[0]
  let forged = {
    ..active,
    active_actions: [{ ..action, after_minute_events: false, }],
  }
  let snapshot = read_painting(@save_json.encode(forged).unwrap()).unwrap()
  assert_true(
    @engine.TimelineEngine::load(rules, snapshot) is Err(CorruptedSave(_)),
  )
  let duplicate = {
    ..active,
    memories: [active.memories[0], active.memories[0]],
  }
  let repeated = read_painting(@save_json.encode(duplicate).unwrap()).unwrap()
  assert_true(
    @engine.TimelineEngine::load(rules, repeated) is Err(CorruptedSave(_)),
  )
}

///|
test "invalid raw and escaped UTF-16, custom errors and deep payloads are rejected" {
  let data = sample_painting()
  let raw = @save_json.encode(data).unwrap()
  let invalid = String::from_array([Int32::unsafe_to_char(0xDC00)])
  assert_true(
    read_painting(raw.replace(old="墨", new=invalid)) is Err(CorruptedSave(_)),
  )
  assert_true(
    read_painting(raw.replace(old="墨", new="\\uDC00"))
    is Err(CorruptedSave(_)),
  )
  let damaged = { ..data, memories: [{ samples: [invalid], }], }
  assert_true(@save_json.encode(damaged) is Err(CorruptedSave(_)))
  let failure : Result[Painting, @engine.EngineError] = @save_json.decode_with(
    raw,
    decode_action=fn(_) { Err(ActionRejected("host-specific payload")) },
    decode_memory=fn(_) { Ok(data.memories[0]) },
  )
  assert_true(failure is Err(ActionRejected("host-specific payload")))
  let mut nested = Json(1)
  for _ in 0..<130 {
    nested = Json::array([nested])
  }
  let bad = @save_json.encode_with(data, encode_action=_ => nested, encode_memory=m => {
    Json(m)
  })
  assert_true(bad is Err(CorruptedSave(_)))
  let too_deep = raw.replace(
    old="\"memories\":",
    new="\"ignored\":" + nested.stringify() + ",\"memories\":",
  )
  assert_true(read_painting(too_deep) is Err(CorruptedSave(_)))
}

///|
test "misleading number representations cannot inject a field in a custom payload" {
  let data = sample_painting()
  for literal in ["1,\"other\":2", "null", "2", "1e400"] {
    let bad = @save_json.encode_with(
      data,
      encode_action=_ => Json::number(1.0, repr=literal),
      encode_memory=m => Json(m),
    )
    assert_true(bad is Err(CorruptedSave(_)))
  }
}
