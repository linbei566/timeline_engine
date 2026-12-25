///|
/// Scenario 3: Management Game Deterministic Replay & Cashflow Debugging (Shop Ledger).
/// Demonstrates using the exact same core `@engine` without modifying a single line of core
/// to audit multi-day rent/sales settlement, rewind to an earlier day, alter restock/pricing
/// decisions, and verify deterministic cashflow recovery.

///|
#derive(Eq, Debug)
pub(all) struct ShopWorld {
  cash : Int64
  stock : Int32
  unit_price : Int32
  bankrupt : Bool
  ledger : Array[String]
}

///|
#derive(Eq, Debug)
pub(all) enum ShopAction {
  Restock(Int32, Int32) // (units, unit_cost)
  SetPrice(Int32)
}

///|
#derive(Eq, Debug)
pub(all) enum ShopEvent {
  DailySales(Int32) // base demand at standard price
  RentDue(Int32)
}

///|
#derive(Eq, Debug)
pub(all) enum ShopMemory {
  AuditedBalance(String, Int64)
}

///|
#derive(Eq, Debug)
pub(all) enum ShopObservation {
  AuditLedger
}

///|
fn clone_ledger(src : Array[String]) -> Array[String] {
  let out : Array[String] = []
  for i = 0; i < src.length(); i = i + 1 {
    out.push(src[i])
  }
  out
}

///|
/// Build the immutable static event schedule for the Shop Ledger scenario using
/// `v0.3.0`'s `generate_recurring_events` helper plus fixed rent due dates.
pub fn shop_static_events() -> Array[@engine.ScheduledEvent[ShopEvent]] {
  let events = @engine.generate_recurring_events({
    rule_id: "sales_daily",
    pattern: Daily,
    start_date: @engine.CalendarDate::new(2026, 6, 1).unwrap(),
    end_date: @engine.CalendarDate::new(2026, 6, 10).unwrap(),
    hour: 18,
    minute: 0,
    payload: fn(_) { DailySales(8) },
  }).unwrap()
  events.push({
    id: "rent_day_05",
    at: @engine.GameTime::new(2026, 6, 5, 20, 0).unwrap(),
    payload: RentDue(250),
  })
  events.push({
    id: "rent_day_10",
    at: @engine.GameTime::new(2026, 6, 10, 20, 0).unwrap(),
    payload: RentDue(350),
  })
  events
}

///|
pub fn shop_story_rules() -> @engine.StoryRules[
  ShopWorld,
  ShopAction,
  ShopEvent,
  ShopMemory,
  ShopObservation,
] {
  let origin = @engine.GameTime::new(2026, 6, 1, 9, 0).unwrap()
  let max_date = @engine.CalendarDate::new(2026, 6, 30).unwrap()
  {
    story_id: "demo.shop_ledger",
    rules_version: "0.2.0",
    origin,
    max_date,
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: fn() {
      { cash: 200L, stock: 10, unit_price: 15, bankrupt: false, ledger: [], }
    },
    scheduled_events: fn(_w) { [] },
    apply_event: fn(w, ev) {
      let ledger = clone_ledger(w.ledger)
      match ev.payload {
        DailySales(base_demand) => {
          // Higher price trims demand deterministically
          let demand = if w.unit_price <= 15 {
            base_demand
          } else if w.unit_price <= 20 {
            base_demand - 2
          } else {
            base_demand - 5
          }
          let safe_demand = if demand < 0 { 0 } else { demand }
          let sold = if safe_demand < w.stock { safe_demand } else { w.stock }
          let rev = sold.to_int64() * w.unit_price.to_int64()
          let next_cash = w.cash + rev
          let next_stock = w.stock - sold
          let bankrupt = w.bankrupt || next_cash < 0L
          ledger.push(
            ev.at.format() +
            " sold=" +
            sold.to_string() +
            " rev=" +
            rev.to_string() +
            " cash=" +
            next_cash.to_string(),
          )
          {
            world: {
              ..w,
              cash: next_cash,
              stock: next_stock,
              bankrupt,
              ledger,
            },
            summary: "日结售出 " +
            sold.to_string() +
            " 件，收入 " +
            rev.to_string(),
          }
        }
        RentDue(rent) => {
          let next_cash = w.cash - rent.to_int64()
          let bankrupt = w.bankrupt || next_cash < 0L
          ledger.push(
            ev.at.format() +
            " rent=-" +
            rent.to_string() +
            " cash=" +
            next_cash.to_string(),
          )
          {
            world: { ..w, cash: next_cash, bankrupt, ledger, },
            summary: "扣除房租 " +
            rent.to_string() +
            "，余额 " +
            next_cash.to_string(),
          }
        }
      }
    },
    prepare_action: fn(w, _now, act) {
      match act {
        Restock(units, unit_cost) =>
          if units <= 0 || unit_cost <= 0 {
            Err("进货数量和单价必须大于 0")
          } else {
            let total = units.to_int64() * unit_cost.to_int64()
            let next_stock = w.stock.to_int64() + units.to_int64()
            if total > w.cash {
              Err("现金不足，无法进货")
            } else if next_stock > 2147483647L {
              Err("库存超出上限，无法进货")
            } else {
              Ok({
                duration_minutes: 30,
                committed_payload: Restock(units, unit_cost),
              })
            }
          }
        SetPrice(p) =>
          if p <= 0 {
            Err("售价必须大于 0")
          } else if p > 1000000 {
            Err("售价超出合理上限（最高 1000000）")
          } else {
            Ok({ duration_minutes: 10, committed_payload: SetPrice(p), })
          }
      }
    },
    apply_action: fn(w, rec) {
      let ledger = clone_ledger(w.ledger)
      match rec.payload {
        Restock(units, unit_cost) => {
          let total = units.to_int64() * unit_cost.to_int64()
          let next_cash = w.cash - total
          let next_stock = w.stock + units
          ledger.push(
            rec.completed_at.format() +
            " restock +" +
            units.to_string() +
            " cost=-" +
            total.to_string(),
          )
          {
            world: { ..w, cash: next_cash, stock: next_stock, ledger, },
            summary: "进货 " +
            units.to_string() +
            " 件，花费 " +
            total.to_string(),
          }
        }
        SetPrice(p) => {
          ledger.push(rec.completed_at.format() + " set_price=" + p.to_string())
          {
            world: { ..w, unit_price: p, ledger, },
            summary: "调整售价为 " + p.to_string(),
          }
        }
      }
    },
    collect_live_memories: fn(_w, _rec) { [] },
    observe_world: fn(w, now, obs) {
      match obs {
        AuditLedger =>
          Ok({
            summary: "账本审计：现金 " +
            w.cash.to_string() +
            "，库存 " +
            w.stock.to_string() +
            (if w.bankrupt {
              "（资金链断裂）"
            } else {
              "（经营健康）"
            }),
            fact_id: "audit:" + now.date().format() + ":" + w.cash.to_string(),
            memories: [AuditedBalance(now.date().format(), w.cash)],
          })
      }
    },
    can_arrive: fn(_w, _t) { Ok(()) },
  }
}

///|
pub fn clone_shop_world(w : ShopWorld) -> ShopWorld {
  { ..w, ledger: clone_ledger(w.ledger), }
}

///|
pub fn start_shop_session() -> @engine.TimelineEngine[
  ShopWorld,
  ShopAction,
  ShopEvent,
  ShopMemory,
  ShopObservation,
] {
  let eng = @engine.TimelineEngine::start(
    shop_story_rules(),
    static_events=shop_static_events(),
  )
  eng.enable_acceleration(
    @engine.AccelerationOptions::new(
      clone_shop_world,
      checkpoint_interval=16,
      max_checkpoints=16,
    ),
  )
  eng
}
