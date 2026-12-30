///|
/// Only actions and memories have JSON traits. Replay reconstructs the world.
#derive(Eq, Debug)
struct Canvas {
  paint : String
}

///|
#derive(Eq, Debug, @json.ToJson, @json.FromJson)
struct Stroke {
  colors : Array[String]
}

///|
#derive(Eq, Debug, @json.ToJson, @json.FromJson)
struct Swatch {
  samples : Array[String]
}

///|
type Painting = @engine.SaveData[Stroke, Swatch]

///|
fn paint_rules() -> @engine.StoryRules[Canvas, Stroke, Unit, Swatch, Unit] {
  let origin = @engine.GameTime::parse("2024-02-29 23:59").unwrap()
  let at = origin.try_add_minutes(1L).unwrap()
  {
    story_id: "画布🎨",
    rules_version: "v1",
    origin,
    max_date: at.date(),
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: fn() { { paint: "world-only", } },
    scheduled_events: fn(_) { [{ id: "midnight", at, payload: (), }] },
    apply_event: fn(w, _) {
      { world: { paint: w.paint + "*", }, summary: "*", }
    },
    prepare_action: fn(_, _, a) {
      Ok({ duration_minutes: 1, committed_payload: a, })
    },
    apply_action: fn(w, rec) {
      { world: { paint: w.paint + rec.payload.colors[0], }, summary: "paint", }
    },
    collect_live_memories: fn(_, r) { [{ samples: r.payload.colors.copy(), }] },
    observe_world: fn(_, _, _) { Err("unused") },
    can_arrive: fn(_, _) { Ok(()) },
  }
}

///|
test "JSON roundtrip replays each policy and preserves carry and jump quotas" {
  let base = paint_rules()
  let order = [@engine.AutoEventsFirst, ActionsFirst]
  let same_day = [@engine.NoOp, Reject]
  let before = [@engine.Unreachable, ClampToOrigin]
  let completion = [@engine.ApplyAtCompletion, ApplyAtStart]
  for bits in 0..<16 {
    let policy : @engine.EnginePolicy = {
      same_minute_order: order[bits & 1],
      same_day_jump: same_day[(bits >> 1) & 1],
      before_origin: before[(bits >> 2) & 1],
      action_completion: completion[bits >> 3],
    }
    for max_jumps in [None, Some(0), Some(2)] {
      let rules = { ..base, policy, max_jumps, }
      let game = @engine.TimelineEngine::start(rules, minute_jumps=true)
      ignore(game.act({ colors: ["青🌸"], }).unwrap())
      ignore(game.advance_seconds(59).unwrap())
      let raw = @save_json.encode(game.save()).unwrap()
      assert_false(raw.contains("world-only"))
      let data : Painting = @save_json.decode(raw).unwrap()
      assert_eq(data, game.save())
      let copy = @engine.TimelineEngine::load(rules, data, minute_jumps=true).unwrap()
      assert_eq(copy.view(), game.view())
      let events_first = policy.same_minute_order == AutoEventsFirst &&
        policy.action_completion == ApplyAtCompletion
      let expected = if events_first {
        "world-only*青🌸"
      } else {
        "world-only青🌸*"
      }
      assert_eq(copy.world_snapshot().paint, expected)
      assert_eq(
        copy.advance_seconds(1).unwrap(),
        game.advance_seconds(1).unwrap(),
      )
      let next = Stroke::{ colors: ["金"], }
      assert_eq(copy.act(next).unwrap(), game.act(next).unwrap())
      let rewind = copy.jump_to_time(base.origin)
      assert_eq(rewind, game.jump_to_time(base.origin))
      if max_jumps == Some(0) {
        assert_true(rewind is Err(NoJumpsRemaining))
      } else {
        assert_true(rewind is Ok(_))
      }
      let again : Painting = @save_json.decode(
        @save_json.encode(copy.save()).unwrap(),
      ).unwrap()
      assert_eq(again, game.save())
      assert_eq(copy.view(), game.view())
    }
  }
}

///|
test "JSON snapshots isolate mutable actions and memories and still require matching rules" {
  let rules = paint_rules()
  let game = @engine.TimelineEngine::start(rules)
  ignore(game.act({ colors: ["蓝\n\"💧"], }).unwrap())
  let raw = @save_json.encode(game.save()).unwrap()
  let a : Painting = @save_json.decode(raw).unwrap()
  let b : Painting = @save_json.decode(raw).unwrap()
  a.active_actions[0].payload.colors[0] = "edited"
  a.memories[0].samples.clear()
  assert_eq(b.active_actions[0].payload.colors, ["蓝\n\"💧"])
  assert_eq(b.memories[0].samples, ["蓝\n\"💧"])
  assert_eq(b, game.save())
  let wrong = { ..rules, max_jumps: Some(0), }
  assert_true(
    @engine.TimelineEngine::load(wrong, b) is Err(SaveVersionMismatch(_)),
  )
  let tagged = @save_json.encode_with(
    b,
    encode_action=fn(a) { Json::array([Json("stroke"), Json(a.colors[0])]) },
    encode_memory=fn(m) { Json::array([Json("seen"), Json(m.samples[0])]) },
  ).unwrap()
  let decoded : Painting = @save_json.decode_with(
    tagged,
    decode_action=fn(v) {
      match v {
        Array([String("stroke"), String(color)]) => Ok({ colors: [color], })
        _ => Err(CorruptedSave("bad stroke"))
      }
    },
    decode_memory=fn(v) {
      match v {
        Array([String("seen"), String(color)]) => Ok({ samples: [color], })
        _ => Err(CorruptedSave("bad swatch"))
      }
    },
  ).unwrap()
  assert_eq(decoded, b)
  assert_eq(
    @engine.TimelineEngine::load(rules, decoded).unwrap().view(),
    game.view(),
  )
}
