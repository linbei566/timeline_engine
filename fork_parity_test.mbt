///|
enum ForkTraceOp {
  CopyTo(Int32)
  Cache(Bool)
  Work(String, Int32)
  Seconds(Int32)
  Seek(Int32)
  Inspect
}

///|
test "six interleaved branches match independent save/load sessions after every write" {
  let t = @timeline_engine.GameTime::parse("2026-07-01 08:00").unwrap()
  let at = fn(n : Int32) { t.try_add_minutes(n.to_int64()).unwrap() }
  let max_time = Some(at(18))
  let static_events : Array[@timeline_engine.ScheduledEvent[ToyEvent]] = Array::makei(
    16,
    fn(i) { { id: i.to_string(), at: at(i + 1), payload: Ping("tick"), } },
  )
  let opts = @timeline_engine.AccelerationOptions::new(
    clone_toy_world,
    checkpoint_interval=2,
    max_checkpoints=4,
  )
  // Share one history with four siblings and a grandchild, including a
  // sequence gap, carried seconds and a fired dynamic event. Exercise each
  // first writer separately before replacing branches in the generated tail.
  let trace : Array[(Int32, ForkTraceOp)] = [
    (0, Cache(true)),
    (0, Work("root", 1)),
    (0, Work("early", 2)),
    (0, Work("discard", 5)),
    (0, Seek(7)),
    (0, Seconds(17)),
    (0, CopyTo(1)),
    (0, CopyTo(2)),
    (0, CopyTo(3)),
    (0, CopyTo(4)),
    (2, CopyTo(5)),
    (0, Seek(6)),
    (1, Inspect),
    (1, Inspect),
    (2, Work("seen7", 0)),
    (3, Seek(11)),
    (3, Seek(0)),
    (3, Inspect),
    (3, Work("late", 2)),
    (3, Seek(14)),
    (4, Cache(false)),
    (4, CopyTo(0)),
    (4, Seek(3)),
    (5, Seconds(43)),
    (5, Work("invalid", -1)),
    (5, Seek(14)),
    (0, Cache(true)),
    (0, Work("seen7", 1)),
    (1, Seek(14)),
    (2, Seek(14)),
  ]
  let mut seed = 173L
  for _ in 0..<120 {
    seed = seed * 48271L % 2147483647L
    let i = (seed % 6L).to_int()
    let n = (seed / 60L).to_int()
    let op : ForkTraceOp = match seed / 6L % 10L {
      0L | 1L => CopyTo((i + 1 + n % 5) % 6)
      2L | 3L => Work("seen" + (n % 10).to_string(), n % 4)
      4L => Seconds(n % 181)
      5L | 6L => Seek(n % 21 - 1)
      7L => Cache(n % 2 == 0)
      _ => Inspect
    }
    trace.push((i, op))
  }
  let defaults = @timeline_engine.EnginePolicy::default()
  for
    policy in [
      defaults,
      {
        ..defaults,
        same_minute_order: ActionsFirst,
        action_completion: ApplyAtStart,
      },
    ] {
    let rules = {
      ..make_toy_rules(t, t.date(), [], policy~),
      scheduled_events: fn(w) {
        // Re-advertise the same ID later. Only a rewind past its first
        // firing should allow it to appear again on the current branch.
        let when = if w.log.contains("ev:pulse:once") {
          13
        } else if w.log.contains("act:early") {
          5
        } else {
          9
        }
        [{ id: "pulse", at: at(when), payload: Ping("once"), }]
      },
      apply_event: fn(w, ev) {
        // In-place writes also expose accidental sharing of the world.
        match ev.payload {
          Ping(s) => w.log.push("ev:" + ev.id + ":" + s)
        }
        { world: { ..w, counter: w.counter + 1, }, summary: ev.id, }
      },
      observe_world: fn(_, now, _) {
        if now == t {
          Err("too early")
        } else {
          let id = "seen" + now.minute.to_string()
          Ok({
            fact_id: id,
            summary: id,
            memories: [Remembered(id), Remembered(id)],
          })
        }
      },
      can_arrive: fn(_, target) {
        if target == at(11) {
          Err("closed")
        } else {
          Ok(())
        }
      },
    }
    // Only the candidate uses memory buckets or acceleration. The reference
    // always replays from origin and creates new sessions solely through load.
    let start = fn(indexed : Bool) {
      @timeline_engine.TimelineEngine::start(
        rules,
        static_events~,
        minute_jumps=true,
        max_time~,
        memory_key=if indexed { Some(fn(_) { "collision" }) } else { None },
      )
    }
    let live = Array::makei(6, fn(_) { start(true) })
    let plain = Array::makei(6, fn(_) { start(false) })
    for (i, op) in trace {
      let a = live[i]
      let b = plain[i]
      match op {
        CopyTo(j) => {
          let stats = a.acceleration_stats()
          live[j] = a.fork().unwrap()
          assert_eq(a.acceleration_stats(), stats)
          assert_eq(live[j].acceleration_stats().enabled, stats.enabled)
          plain[j] = @timeline_engine.TimelineEngine::load(
            rules,
            b.save(),
            static_events~,
            minute_jumps=true,
            max_time~,
          ).unwrap()
        }
        Cache(true) => {
          a.enable_acceleration(opts)
          a.set_checkpoint_work_limit(Some(4))
        }
        Cache(false) => a.disable_acceleration()
        Work(label, duration) => {
          let action : ToyAction = DoWork(label, duration)
          assert_eq(a.act(action), b.act(action))
        }
        Seconds(s) => assert_eq(a.advance_seconds(s), b.advance_seconds(s))
        Seek(m) => assert_eq(check_minute_jump(a, at(m)), b.jump_to_time(at(m)))
        Inspect => assert_eq(a.observe(Peek), b.observe(Peek))
      }
      // Check untouched siblings too. An uncached view replays events, so
      // inspect the stored IDs separately before any view could hide a leak.
      for k in 0..<6 {
        let x = live[k]
        let y = plain[k]
        assert_eq(x.fired_events_snapshot(), y.fired_events_snapshot())
        assert_eq(x.save(), y.save())
        assert_eq(x.clock_status(), y.clock_status())
        assert_eq(x.last_step_report(), y.last_step_report())
        assert_eq(x.view(), y.view())
      }
    }
  }
}
