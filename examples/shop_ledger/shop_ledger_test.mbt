///|
/// Tests for Scenario 3: Management Game Deterministic Replay & Cashflow Debugging.

///|
test "shop_ledger: over-pricing or under-stocking causes day-10 cash crunch; rewind to day 4 fixes balance" {
  let eng = @shop_ledger.start_shop_session()
  // Day 1: restock 20 units at cost 8 (160 cash spent -> 40 cash left, 30 stock)
  assert_true(eng.act(Restock(20, 8)) is Ok(_))
  // Day 4: jump to 2026-06-04 (09:30), then jump to Day 11 (2026-06-11 09:30) without restocking again
  assert_true(eng.jump_to_ymd(2026, 6, 4) is Ok(_))
  // Bad decision on Day 4: raise price to 25 (demand drops to 3/day) and skip restocking
  assert_true(eng.act(SetPrice(25)) is Ok(_))
  assert_true(eng.jump_to_ymd(2026, 6, 11) is Ok(_))
  // Ran out of stock early and failed to cover both rents (250 + 350 = 600)
  let bad_cash = eng.view().world.cash
  assert_true(eng.view().world.bankrupt)
  assert_true(eng.observe(AuditLedger) is Ok(_))

  // Rewind to Day 4 (09:40 -> wait, rewind to Day 3 so Day 4's bad SetPrice(25) is pruned!)
  assert_true(eng.jump_to_ymd(2026, 6, 3) is Ok(_))
  assert_eq(eng.view().world.unit_price, 15)
  // Better decision on Day 3: set sweet-spot price 20 (6 sales/day) and restock 30 units at cost 8 (240)
  assert_true(eng.act(SetPrice(20)) is Ok(_))
  assert_true(eng.act(Restock(30, 8)) is Ok(_))
  // Jump to Day 11 again -> cashflow recovers completely and never goes bankrupt!
  assert_true(eng.jump_to_ymd(2026, 6, 11) is Ok(_))
  let good_cash = eng.view().world.cash
  assert_false(eng.view().world.bankrupt)
  assert_true(good_cash > bad_cash)
  assert_true(good_cash > 0L)
  assert_true(eng.observe(AuditLedger) is Ok(_))
  // Audit memory keeps both the failed run and the fixed run for comparison
  assert_eq(eng.view().memories.length(), 2)
}

///|
test "shop_ledger: identical action sequence produces identical deterministic ledger" {
  let run_once = fn() {
    let e = @shop_ledger.start_shop_session()
    let _ = e.act(Restock(20, 8))
    let _ = e.jump_to_ymd(2026, 6, 3)
    let _ = e.act(SetPrice(20))
    let _ = e.act(Restock(30, 8))
    let _ = e.jump_to_ymd(2026, 6, 11)
    e.view().world
  }
  assert_eq(run_once(), run_once())
}

///|
test "review: restocking cannot add inventory for free via integer wraparound" {
  let e = @shop_ledger.start_shop_session()
  assert_true(e.act(Restock(65536, 65536)) is Err(_))
}

///|
test "review: exact balances of both submitted ledger scenarios" {
  let e = @shop_ledger.start_shop_session()
  ignore(e.act(Restock(20, 8)).unwrap())
  ignore(e.jump_to_ymd(2026, 6, 4).unwrap())
  ignore(e.act(SetPrice(25)).unwrap())
  ignore(e.jump_to_ymd(2026, 6, 11).unwrap())
  assert_eq(e.view().world.cash, -50L)
  ignore(e.jump_to_ymd(2026, 6, 3).unwrap())
  ignore(e.act(SetPrice(20)).unwrap())
  ignore(e.act(Restock(30, 8)).unwrap())
  ignore(e.jump_to_ymd(2026, 6, 11).unwrap())
  assert_eq(e.view().world.cash, 320L)
}

///|
test "audit: excessive price rejected and 64-bit revenue never wraps negative" {
  let e = @shop_ledger.start_shop_session()
  assert_true(e.act(SetPrice(1000000000)) is Err(ActionRejected(_)))
  assert_true(e.act(SetPrice(1000000)) is Ok(_))
  assert_true(e.advance_minutes(530) is Ok(_))
  assert_eq(e.view().world.cash, 3000200L)
  assert_false(e.view().world.bankrupt)
  // Older rules_version 0.1.0 is rejected with SaveVersionMismatch rather than silently failing preconditions
  let legacy_save = { ..e.save(), rules_version: "0.1.0", }
  assert_true(
    @engine.TimelineEngine::load(
      @shop_ledger.shop_story_rules(),
      legacy_save,
      static_events=@shop_ledger.shop_static_events(),
    )
    is Err(SaveVersionMismatch(_)),
  )
  // Valid v0.3.0 static-indexed session count & save/load roundtrip
  assert_eq(e.static_event_count(), 12)
  let reloaded = @engine.TimelineEngine::load(
    @shop_ledger.shop_story_rules(),
    e.save(),
    static_events=@shop_ledger.shop_static_events(),
  ).unwrap()
  assert_eq(reloaded.view().world, e.view().world)
}
