///|
/// Deliberately exercise a nullable view and a nullable action inside a move.
/// The codec checks representation. Traversal consistency belongs to restore.
type Sample = @sim.Progress[Unit?, @sim.Move[Unit?, Unit], Unit?, String]

///|
fn sample() -> Sample {
  let origin = @engine.GameTime::parse("2012-02-29 14:00").unwrap()
  let now = @engine.GameTime::parse("2026-07-28 14:32").unwrap()
  let save : @engine.SaveData[Unit?, String] = {
    format_version: @engine.current_save_format_version,
    story_id: "时光胶囊",
    rules_version: "1",
    max_jumps: Some(3),
    policy: @engine.EnginePolicy::default(),
    current_time: now,
    carry_seconds: 59,
    next_seq: 2,
    active_actions: [
      {
        seq: 1,
        started_at: origin,
        completed_at: origin,
        payload: None,
        after_minute_events: true,
      },
    ],
    memories: ["芒果干 🥭"],
    jumps_used: 1,
  }
  let clock : @engine.ClockStatus = {
    story_id: save.story_id,
    rules_version: save.rules_version,
    origin,
    current_time: now,
    carry_seconds: save.carry_seconds,
    jumps_used: save.jumps_used,
    max_jumps: save.max_jumps,
    active_action_count: 1,
    memory_count: 1,
    history_epoch: 0,
  }
  {
    version: @sim.progress_version,
    profile: "capsule/r1",
    order: ByTime,
    history: Every(3),
    max_depth: 100,
    max_steps: 200,
    status: Running,
    attempted: 4,
    rejected: 1,
    last_rejection: Some(ActionRejected("太晚了")),
    nodes: [
      {
        parent: None,
        depth: 0,
        clock,
        step: None,
        status: Expanded,
        view: None,
      },
      {
        parent: Some(0),
        depth: 1,
        clock,
        step: Some(Act(Observe(()))),
        status: Terminal("读卡"),
        view: Some(None),
      },
      {
        parent: Some(0),
        depth: 1,
        clock,
        step: Some(Act(Do(None))),
        status: Terminal("猜谜"),
        view: Some(Some(())),
      },
      {
        parent: Some(0),
        depth: 1,
        clock,
        step: Some(WaitSeconds(10)),
        status: Live,
        view: None,
      },
    ],
    seen: Some({ "start": 0, "同桌": 1 }),
    ranking: Some({
      objective: Minimize,
      limit: 2,
      scores: [
        { id: 1, goal: true, score: -9223372036854775808L, },
        { id: 2, goal: false, score: 9223372036854775807L, },
      ],
    }),
    frontier: [
      {
        id: 3,
        moves: [
          JumpToTime(now),
          JumpToDate(@engine.CalendarDate::parse("2026-07-29").unwrap()),
          Act(Do(Some(()))),
          Act(Observe(())),
          WaitMinutes(-1),
        ],
        save,
      },
    ],
    arrivals: [{ serial: 4, parent: 0, step: WaitMinutes(12), save, }],
    anchors: [{ id: 0, save, }],
  }
}

///|
fn read_sample(text : String) -> Result[Sample, @engine.EngineError] {
  @simulation_json.decode(text)
}

///|
test "progress preserves Int64 extremes, null views, moves, engine saves and recoverable errors" {
  let p = sample()
  let errors : Array[@engine.EngineError?] = [
    None,
    Some(ActionRejected("晚")),
    Some(ArrivalBlocked("早")),
    Some(SameDayRejected),
    Some(BeforeOrigin),
    Some(AfterMaxDate),
    Some(NoJumpsRemaining),
    Some(NegativeDuration),
  ]
  for last_rejection in errors {
    let data = { ..p, last_rejection, }
    let text = @simulation_json.encode(data).unwrap()
    assert_true(text.contains("\"score\":\"-9223372036854775808\""))
    assert_true(text.contains("\"score\":\"9223372036854775807\""))
    assert_true(text.contains("\"view\":[null]"))
    assert_true(text.contains("\"view\":[]"))
    assert_eq(read_sample(text).unwrap(), data)
  }
}

///|
test "absent optional progress keys are omitted and explicit null is rejected" {
  let short = {
    ..sample(),
    rejected: 0,
    last_rejection: None,
    seen: None,
    ranking: None,
    arrivals: [],
    anchors: [],
  }
  let text = @simulation_json.encode(short).unwrap()
  assert_eq(read_sample(text).unwrap(), short)
  guard @json.parse(text) is Object(fields) else { fail("expected an object") }
  for key in ["last_rejection", "seen", "ranking"] {
    assert_true(fields.get(key) is None, msg=key)
    let changed = fields.copy()
    changed[key] = Json::null()
    let bad = Json::object(changed).stringify()
    assert_true(read_sample(bad) is Err(CorruptedSave(_)), msg=key)
  }
}

///|
test "text budgets include nested saves but the browser demo record cap does not apply" {
  let p = sample()
  let anchor = p.anchors[0]
  let memories = Array::makei(5000, i => i.to_string())
  p.anchors[0] = { ..anchor, save: { ..anchor.save, memories, }, }
  let text = @simulation_json.encode(p).unwrap()
  let max_chars = text.length()
  assert_eq(@simulation_json.encode(p, max_chars~).unwrap(), text)
  let copy : Sample = @simulation_json.decode(text, max_chars~).unwrap()
  assert_eq(copy, p)
  // The frontier and arrival share a save. Leave zero or one code unit
  // for the next save, including the anchor with 5000 memories.
  let saved = @saves.encode(p.frontier[0].save).unwrap().length()
  for max_chars in [-1, 0, saved, saved + 1, 2 * saved + 1, text.length() - 1] {
    assert_eq(
      @simulation_json.encode(p, max_chars~),
      Err(CorruptedSave("simulation JSON exceeds maximum allowed size")),
    )
    let bad : Result[Sample, @engine.EngineError] = @simulation_json.decode(
      text,
      max_chars~,
    )
    assert_true(bad is Err(CorruptedSave(_)))
  }
  let arrival = p.arrivals[0]
  p.arrivals[0] = { ..arrival, save: { ..arrival.save, format_version: 0, }, }
  assert_true(
    @simulation_json.encode(p, max_chars=saved) is Err(SaveVersionMismatch(_)),
  )
}

///|
test "invalid JSON, clocks, counters, unknown tags and malformed payloads fail closed" {
  let p = sample()
  let raw = @simulation_json.encode(p).unwrap()
  assert_true(read_sample("{\"version\":99}") is Err(SaveVersionMismatch(_)))
  for text in ["", "{}", "null", "[", raw + "[]"] {
    assert_true(read_sample(text) is Err(CorruptedSave(_)))
  }
  for
    (old, new) in [
      ("\"version\":1", "\"version\":1,\"version\":1"),
      ("\"profile\":", "\"unknown\":0,\"profile\":"),
      ("\"max_steps\":200", "\"max_steps\":-1"),
      ("\"attempted\":4", "\"attempted\":4.5"),
      ("\"rejected\":1", "\"rejected\":2147483648"),
      ("\"serial\":4", "\"serial\":-1"),
      ("\"history_epoch\":0", "\"history_epoch\":-1"),
      ("\"carry_seconds\":59", "\"carry_seconds\":60"),
      ("\"view\":[null]", "\"view\":[null,null]"),
      ("\"view\":[null]", "\"view\":[123]"),
      ("2012-02-29", "2012-02-30"),
      ("2026-07-29", "2026-07-32"),
      ("2026-07-28 14:32", "2026-07-28 24:32"),
      ("ByTime", "ByLuck"),
      ("ActionRejected", "UnknownError"),
      ("JumpToTime", "Skip"),
      ("\"9223372036854775807\"", "\"9223372036854775808\""),
      ("\"9223372036854775807\"", "9223372036854775807"),
      ("同桌", "\\uD800"),
      ("同桌", String::from_array([Int32::unsafe_to_char(0xDC00)])),
      ("\\\"next_seq\\\":2", "\\\"next_seq\\\":0"),
    ] {
    let changed = raw.replace(old~, new~)
    assert_true(changed != raw, msg=old)
    assert_true(read_sample(changed) is Err(CorruptedSave(_)), msg=new)
  }
  assert_true(
    read_sample(raw.replace(old="\"version\":1", new="\"version\":2"))
    is Err(SaveVersionMismatch(_)),
  )
  assert_true(
    @simulation_json.encode({ ..p, version: 0, }) is Err(SaveVersionMismatch(_)),
  )
  assert_true(
    @simulation_json.encode({ ..p, attempted: -1, }) is Err(CorruptedSave(_)),
  )
  assert_true(
    @simulation_json.encode({
      ..p,
      last_rejection: Some(CorruptedSave("invalid")),
    })
    is Err(CorruptedSave(_)),
  )
}

///|
fn[T : FromJson] tagged(
  tag : String,
  data : Json,
) -> Result[T, @engine.EngineError] {
  guard data is Array([String(label), payload]) && label == tag else {
    return Err(ActionRejected("expected " + tag))
  }
  Ok(@json.from_json(payload)) catch {
    error => Err(CorruptedSave(error.to_string()))
  }
}

///|
fn read_custom(text : String) -> Result[Sample, @engine.EngineError] {
  @simulation_json.decode_with(
    text,
    decode_view=v => tagged("view", v),
    decode_move=v => tagged("move", v),
    decode_action=v => tagged("action", v),
    decode_memory=v => tagged("memory", v),
  )
}

///|
test "all four custom codecs roundtrip and keep host errors" {
  let p = sample()
  let text = @simulation_json.encode_with(
    p,
    encode_view=v => Json::array([Json("view"), Json(v)]),
    encode_move=v => Json::array([Json("move"), Json(v)]),
    encode_action=v => Json::array([Json("action"), Json(v)]),
    encode_memory=v => Json::array([Json("memory"), Json(v)]),
  ).unwrap()
  assert_eq(read_custom(text).unwrap(), p)
  for tag in ["view", "move", "action", "memory"] {
    let quote = if tag == "action" || tag == "memory" { "\\\"" } else { "\"" }
    let bad = text.replace(
      old="[" + quote + tag + quote,
      new="[" + quote + "wrong" + quote,
    )
    assert_eq(read_custom(bad), Err(ActionRejected("expected " + tag)))
  }
}

///|
test "invalid UTF-16, deep nesting and misleading JSON numbers fail before stringify" {
  let p = sample()
  let mut nested = Json(0)
  for _ in 0..<130 {
    nested = Json::array([nested])
  }
  let raw = @simulation_json.encode(p).unwrap()
  let too_deep = raw.replace(
    old="\"view\":[]",
    new="\"view\":" + nested.stringify(),
  )
  assert_true(read_sample(too_deep) is Err(CorruptedSave(_)))
  let surrogate = String::from_array([Int32::unsafe_to_char(0xDC00)])
  let broken = sample()
  broken.frontier[0].save.memories[0] = surrogate
  assert_eq(
    @simulation_json.encode(broken),
    Err(CorruptedSave("save contains invalid JSON data or nesting exceeds 128")),
  )
  for bad in [nested, Json(surrogate), Json::number(1.0, repr="1,\"field\":2")] {
    assert_true(
      @simulation_json.encode_with(
        p,
        encode_view=_ => bad,
        encode_move=@json.to_json,
        encode_action=@json.to_json,
        encode_memory=@json.to_json,
      )
      is Err(CorruptedSave(_)),
    )
  }
}

///|
test "a real checkpoint resumes with retained knowledge, a queued observation and an in-flight arrival" {
  let origin = @engine.GameTime::parse("2026-07-28 14:30").unwrap()
  let rules : @engine.StoryRules[Unit?, Unit, Unit, String, String] = {
    story_id: "reader",
    rules_version: "1",
    origin,
    max_date: origin.date(),
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: () => None,
    scheduled_events: _ => [],
    apply_event: (world, _) => { world, summary: "", },
    prepare_action: (_, _, action) => {
      Ok({ duration_minutes: 1, committed_payload: action, })
    },
    apply_action: (world, _) => { world, summary: "", },
    collect_live_memories: (_, _) => [],
    observe_world: (_, _, fact_id) => {
      Ok({ fact_id, summary: "", memories: [fact_id], })
    },
    can_arrive: (_, _) => Ok(()),
  }
  let decide = fn(
    c : @engine.ClockStatus,
    k : @sim.Knowledge[Unit?, String],
  ) -> @sim.Decision[@sim.Move[Unit, String]] {
    match k.memories {
      [] if c.current_time == origin =>
        Options([Act(Observe("tea")), WaitMinutes(5)])
      ["tea"] => Options([Act(Observe("sugar"))])
      _ => Terminal("end")
    }
  }
  let original = @sim.start_informed(
    @engine.TimelineEngine::start(rules),
    decide,
    max_steps=4,
    max_depth=3,
    order=ByTime,
  ).unwrap()
  ignore(original.step().unwrap())
  let p = original.checkpoint("reader/v1").unwrap()
  assert_eq(p.arrivals.length(), 1)
  assert_eq(p.frontier[0].moves, [Act(Observe("sugar"))])
  let text = @simulation_json.encode(p).unwrap()
  let restored = @sim.resume_informed(
    @simulation_json.decode(text).unwrap(),
    data => @engine.TimelineEngine::load(rules, data),
    decide,
    profile="reader/v1",
  ).unwrap()
  assert_eq(restored.checkpoint("reader/v1").unwrap(), p)
  assert_eq(restored.run().unwrap(), original.run().unwrap())
  assert_eq(
    restored.checkpoint("reader/v1").unwrap(),
    original.checkpoint("reader/v1").unwrap(),
  )
  assert_eq(restored.node(2).unwrap().world.memories, ["tea", "sugar"])
}
