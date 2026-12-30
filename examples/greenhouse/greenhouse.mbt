///|
/// Scenario 2: Greenhouse Watering (Life Simulation / Multi-Day Scheduled Settlement).
/// Proves the core `@engine` library works on a completely different domain with ZERO edits to core.

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum PlantHealth {
  Seedling
  Thriving
  Wilted
}

///|
#derive(Eq, Debug)
pub(all) struct GreenhouseWorld {
  valve_open : Bool
  moisture : Int32
  plant : PlantHealth
  notes : Array[String]
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum GreenhouseAction {
  OpenValve
  CloseValve
  WaitHours(Int32)
}

///|
#derive(Eq, Debug)
pub(all) enum GreenhouseEvent {
  Day2Check
  Day3Settlement
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum GreenhouseMemory {
  SawPlantOutcome(PlantHealth)
}

///|
#derive(Eq, Debug)
pub(all) enum GreenhouseObservation {
  InspectPlant
}

///|
fn clone_notes(src : Array[String]) -> Array[String] {
  let out : Array[String] = []
  for i = 0; i < src.length(); i = i + 1 {
    out.push(src[i])
  }
  out
}

///|
/// Build the immutable static schedule for the Greenhouse Watering scenario.
pub fn greenhouse_static_events() -> Array[
  @engine.ScheduledEvent[GreenhouseEvent],
] {
  [
    {
      id: "day2_check",
      at: @engine.GameTime::new(2026, 4, 2, 12, 0).unwrap(),
      payload: Day2Check,
    },
    {
      id: "day3_settlement",
      at: @engine.GameTime::new(2026, 4, 3, 12, 0).unwrap(),
      payload: Day3Settlement,
    },
  ]
}

///|
pub fn greenhouse_story_rules() -> @engine.StoryRules[
  GreenhouseWorld,
  GreenhouseAction,
  GreenhouseEvent,
  GreenhouseMemory,
  GreenhouseObservation,
] {
  let origin = @engine.GameTime::new(2026, 4, 1, 8, 0).unwrap()
  let max_date = @engine.CalendarDate::new(2026, 12, 31).unwrap()
  {
    story_id: "demo.greenhouse",
    rules_version: "0.2.0",
    origin,
    max_date,
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: fn() {
      { valve_open: false, moisture: 30, plant: Seedling, notes: [], }
    },
    scheduled_events: fn(_w) { [] },
    apply_event: fn(w, ev) {
      match ev.payload {
        Day2Check => {
          let next_moisture = if w.valve_open {
            w.moisture + 40
          } else {
            w.moisture - 25
          }
          let notes = clone_notes(w.notes)
          notes.push("Day2 moisture=" + next_moisture.to_string())
          {
            world: { ..w, moisture: next_moisture, notes, },
            summary: "第二天正午土壤湿度结算：" +
            next_moisture.to_string(),
          }
        }
        Day3Settlement => {
          let final_moisture = if w.valve_open {
            w.moisture + 20
          } else {
            w.moisture - 20
          }
          let final_plant : PlantHealth = if final_moisture >= 50 {
            Thriving
          } else {
            Wilted
          }
          let notes = clone_notes(w.notes)
          notes.push("Day3 moisture=" + final_moisture.to_string())
          {
            world: { ..w, moisture: final_moisture, plant: final_plant, notes, },
            summary: match final_plant {
              Thriving => "第三天结算：植物茁壮存活"
              Wilted => "第三天结算：植物因缺水枯萎"
              Seedling => "第三天结算：幼苗期"
            },
          }
        }
      }
    },
    prepare_action: fn(w, _now, act) {
      match act {
        OpenValve =>
          if w.valve_open {
            Err("灌溉阀已经打开")
          } else {
            Ok({ duration_minutes: 5, committed_payload: OpenValve, })
          }
        CloseValve =>
          if !w.valve_open {
            Err("灌溉阀已经关闭")
          } else {
            Ok({ duration_minutes: 5, committed_payload: CloseValve, })
          }
        WaitHours(h) =>
          if h <= 0 {
            Err("等待小时数必须大于 0")
          } else if h > 87600 {
            Err("单次等待小时数超出上限（最多 87600 小时）")
          } else {
            Ok({ duration_minutes: h * 60, committed_payload: WaitHours(h), })
          }
      }
    },
    apply_action: fn(w, rec) {
      match rec.payload {
        OpenValve => {
          let notes = clone_notes(w.notes)
          notes.push("Valve opened at " + rec.completed_at.format())
          {
            world: { ..w, valve_open: true, notes, },
            summary: "打开温室灌溉阀",
          }
        }
        CloseValve => {
          let notes = clone_notes(w.notes)
          notes.push("Valve closed at " + rec.completed_at.format())
          {
            world: { ..w, valve_open: false, notes, },
            summary: "关闭温室灌溉阀",
          }
        }
        WaitHours(h) =>
          { world: w, summary: "等待了 " + h.to_string() + " 小时", }
      }
    },
    collect_live_memories: fn(_w, _rec) { [] },
    observe_world: fn(w, _now, obs) {
      match obs {
        InspectPlant => {
          let (fact_id, text) = match w.plant {
            Seedling => ("plant:seedling", "植物仍是幼苗状态")
            Thriving => ("plant:thriving", "植物存活且枝叶繁茂")
            Wilted => ("plant:wilted", "植物已缺水枯萎")
          }
          Ok({ summary: text, fact_id, memories: [SawPlantOutcome(w.plant)], })
        }
      }
    },
    can_arrive: fn(_w, _t) { Ok(()) },
  }
}

///|
pub fn clone_greenhouse_world(w : GreenhouseWorld) -> GreenhouseWorld {
  { ..w, notes: clone_notes(w.notes), }
}

///|
pub fn start_greenhouse_session() -> @engine.TimelineEngine[
  GreenhouseWorld,
  GreenhouseAction,
  GreenhouseEvent,
  GreenhouseMemory,
  GreenhouseObservation,
] {
  let eng = @engine.TimelineEngine::start(
    greenhouse_story_rules(),
    static_events=greenhouse_static_events(),
  )
  eng.enable_acceleration(
    @engine.AccelerationOptions::new(
      clone_greenhouse_world,
      checkpoint_interval=16,
      max_checkpoints=16,
    ),
  )
  eng
}
