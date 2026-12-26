///|
/// Time Capsule demonstration story module.
/// Completely decoupled from the generic `@engine` core library.

///|
#derive(Eq, Debug)
pub(all) enum CapsuleStatus {
  Locked
  Draft
  Sealed
  Public
}

///|
#derive(Eq, Debug)
pub(all) enum ColaDebt {
  NoDebt
  DeskMateOwesPlayer
  PlayerOwesDeskMate
}

///|
#derive(Eq, Debug)
pub(all) struct ChatMessage {
  at : @engine.GameTime
  sender : String
  text : String
}

///|
#derive(Eq, Debug)
pub(all) struct CapsuleWorld {
  activity_open : Bool
  capsule_status : CapsuleStatus
  answer : String?
  bet_placed : Bool
  debt : ColaDebt
  desk_mate_favorite : String
  told_favorite_in_this_timeline : Bool
  sealed_after_asking : Bool
  chat_log : Array[ChatMessage]
  death_at : @engine.GameTime?
}

///|
#derive(Eq, Debug)
pub(all) enum CapsuleAction {
  SleepDays(Int32)
  AskDeskMateFavorite
  WriteAnswer(String)
  SealCapsule
  MakeColaBet
}

///|
#derive(Eq, Debug)
pub(all) enum CapsuleEvent {
  ActivityOpens
  CapsulePublishes
  EveningInviteMessage
  EveningLeftMessage
}

///|
#derive(Eq, Debug)
pub(all) enum CapsuleObservation {
  OpenCapsule
  ReadChatLog
}

///|
#derive(Eq, Debug)
pub(all) enum CapsuleMemory {
  KnowsFavorite(String)
  SawPublicOutcome(String, ColaDebt)
}

///|
pub(all) struct CapsuleConfig {
  max_jumps : Int32?
  max_date : @engine.CalendarDate
  death_at : @engine.GameTime?
  enable_evening_messages : Bool
  policy : @engine.EnginePolicy
}

///|
pub fn CapsuleConfig::default() -> CapsuleConfig {
  {
    max_jumps: None,
    max_date: @engine.CalendarDate::new(2079, 12, 31).unwrap(),
    death_at: None,
    enable_evening_messages: true,
    policy: @engine.EnginePolicy::default(),
  }
}

///|
pub let current_capsule_rules_version : String = "0.2.0"

///|
/// Maximum UTF-16 code units allowed in a capsule answer (enforced symmetrically by live act and save codec).
pub let max_answer_chars : Int32 = 200

///|
pub fn is_well_formed_utf16(s : String) -> Bool {
  let len = s.length()
  let mut i = 0
  while i < len {
    let cu = s[i].to_int()
    if cu >= 0xD800 && cu <= 0xDBFF {
      if i + 1 >= len {
        return false
      }
      let next_cu = s[i + 1].to_int()
      if next_cu < 0xDC00 || next_cu > 0xDFFF {
        return false
      }
      i = i + 2
    } else if cu >= 0xDC00 && cu <= 0xDFFF {
      return false
    } else {
      i = i + 1
    }
  }
  true
}

///|
/// Replace any unpaired UTF-16 surrogates with U+FFFD so JSON stringification can never panic.
pub fn sanitize_utf16(s : String) -> String {
  if is_well_formed_utf16(s) {
    return s
  }
  let buf = StringBuilder()
  let len = s.length()
  let mut i = 0
  while i < len {
    let cu = s[i].to_int()
    if cu >= 0xD800 && cu <= 0xDBFF {
      if i + 1 < len {
        let next_cu = s[i + 1].to_int()
        if next_cu >= 0xDC00 && next_cu <= 0xDFFF {
          let cp = 0x10000 + ((cu - 0xD800) << 10) + (next_cu - 0xDC00)
          buf.write_char(cp.unsafe_to_char())
          i = i + 2
          continue
        }
      }
      buf.write_char('\u{FFFD}')
      i = i + 1
    } else if cu >= 0xDC00 && cu <= 0xDFFF {
      buf.write_char('\u{FFFD}')
      i = i + 1
    } else {
      buf.write_char(cu.unsafe_to_char())
      i = i + 1
    }
  }
  buf.to_string()
}

///|
fn clone_chats(src : Array[ChatMessage]) -> Array[ChatMessage] {
  let out : Array[ChatMessage] = []
  for i = 0; i < src.length(); i = i + 1 {
    out.push(src[i])
  }
  out
}

///|
pub fn capsule_story_rules(
  config~ : CapsuleConfig = CapsuleConfig::default(),
) -> @engine.StoryRules[
  CapsuleWorld,
  CapsuleAction,
  CapsuleEvent,
  CapsuleMemory,
  CapsuleObservation,
] {
  let origin = @engine.GameTime::new(2012, 7, 27, 14, 0).unwrap()
  let activity_open_at = @engine.GameTime::new(2012, 7, 28, 14, 0).unwrap()
  let capsule_publish_at = @engine.GameTime::new(2026, 7, 28, 14, 0).unwrap()
  let invite_at = @engine.GameTime::new(2012, 7, 28, 17, 0).unwrap()
  let left_at = @engine.GameTime::new(2012, 7, 28, 17, 8).unwrap()
  {
    story_id: "demo.time_capsule",
    rules_version: current_capsule_rules_version,
    origin,
    max_date: config.max_date,
    max_jumps: config.max_jumps,
    policy: config.policy,
    initial_world: fn() {
      {
        activity_open: false,
        capsule_status: Locked,
        answer: None,
        bet_placed: false,
        debt: NoDebt,
        desk_mate_favorite: "苹果",
        told_favorite_in_this_timeline: false,
        sealed_after_asking: false,
        chat_log: [],
        death_at: config.death_at,
      }
    },
    scheduled_events: fn(_world) {
      let events : Array[@engine.ScheduledEvent[CapsuleEvent]] = [
        {
          id: "01_activity_open",
          at: activity_open_at,
          payload: ActivityOpens,
        },
        {
          id: "02_capsule_publish",
          at: capsule_publish_at,
          payload: CapsulePublishes,
        },
      ]
      if config.enable_evening_messages {
        events.push({
          id: "03_evening_invite",
          at: invite_at,
          payload: EveningInviteMessage,
        })
        events.push({
          id: "04_evening_left",
          at: left_at,
          payload: EveningLeftMessage,
        })
      }
      events
    },
    apply_event: fn(world, ev) {
      match ev.payload {
        ActivityOpens => {
          let next_status = match world.capsule_status {
            Locked => Draft
            other => other
          }
          let chats = clone_chats(world.chat_log)
          chats.push({
            at: ev.at,
            sender: "系统",
            text: "班级时间胶囊活动已开放，2026-07-28 14:00 自动公开。",
          })
          {
            world: {
              ..world,
              activity_open: true,
              capsule_status: next_status,
              chat_log: chats,
            },
            summary: "时间胶囊活动开放",
          }
        }
        CapsulePublishes => {
          let settled_debt = if world.bet_placed &&
            world.capsule_status == Sealed {
            match world.answer {
              Some(ans) =>
                if ans == world.desk_mate_favorite {
                  DeskMateOwesPlayer
                } else {
                  PlayerOwesDeskMate
                }
              None => NoDebt
            }
          } else {
            NoDebt
          }
          let chats = clone_chats(world.chat_log)
          chats.push({
            at: ev.at,
            sender: "时间胶囊",
            text: "2012 年封存的时间胶囊已到公开时间，可随时点击打开查看。",
          })
          {
            world: {
              ..world,
              capsule_status: Public,
              debt: settled_debt,
              chat_log: chats,
            },
            summary: "2026-07-28 14:00 时间胶囊自动公开",
          }
        }
        EveningInviteMessage => {
          let chats = clone_chats(world.chat_log)
          chats.push({ at: ev.at, sender: "同桌", text: "下楼吗？", })
          {
            world: { ..world, chat_log: chats, },
            summary: "收到同桌消息：下楼吗？",
          }
        }
        EveningLeftMessage => {
          let chats = clone_chats(world.chat_log)
          chats.push({ at: ev.at, sender: "同桌", text: "我们先走啦", })
          {
            world: { ..world, chat_log: chats, },
            summary: "收到同桌消息：我们先走啦",
          }
        }
      }
    },
    prepare_action: fn(world, _now, action) {
      match action {
        SleepDays(days) =>
          if days <= 0 {
            Err("睡眠天数必须大于 0")
          } else if days > 36500 {
            Err("单次睡眠天数超出上限（最多 36500 天）")
          } else {
            Ok({
              duration_minutes: days * 1440,
              committed_payload: SleepDays(days),
            })
          }
        AskDeskMateFavorite =>
          if !world.activity_open {
            Err("时间胶囊活动尚未开放（次日 14:00 开放）")
          } else if world.capsule_status == Public {
            Err("胶囊已经公开，无需再打听")
          } else {
            Ok({ duration_minutes: 10, committed_payload: AskDeskMateFavorite, })
          }
        WriteAnswer(raw) =>
          if !is_well_formed_utf16(raw) {
            Err("答案包含非法 Unicode 代理字符")
          } else {
            let trimmed = raw.trim().to_owned()
            if !world.activity_open {
              Err("时间胶囊活动尚未开放（次日 14:00 开放）")
            } else if trimmed == "" {
              Err("答案不能为空")
            } else if trimmed.length() > max_answer_chars {
              Err(
                "答案长度超出上限（最多 " +
                max_answer_chars.to_string() +
                " 个字符）",
              )
            } else {
              match world.capsule_status {
                Draft =>
                  Ok({
                    duration_minutes: 10,
                    committed_payload: WriteAnswer(trimmed),
                  })
                Sealed =>
                  Err("时间胶囊已封存，不能直接修改答案")
                Public => Err("时间胶囊已公开，不能修改")
                Locked => Err("时间胶囊尚未解锁")
              }
            }
          }
        SealCapsule =>
          if !world.activity_open {
            Err("时间胶囊活动尚未开放")
          } else {
            match world.capsule_status {
              Draft =>
                match world.answer {
                  None => Err("请先写下答案再封存")
                  Some(_) =>
                    Ok({ duration_minutes: 10, committed_payload: SealCapsule, })
                }
              Sealed => Err("时间胶囊已经封存")
              Public =>
                Err("时间胶囊已到公开时间，来不及完成封存")
              Locked => Err("时间胶囊尚未解锁")
            }
          }
        MakeColaBet =>
          if !world.activity_open {
            Err("时间胶囊活动尚未开放")
          } else if world.capsule_status == Public {
            Err("时间胶囊已到公开时间，无法再立下赌约")
          } else if world.capsule_status != Sealed {
            Err("必须先封存时间胶囊，才能和同桌打赌")
          } else if world.bet_placed {
            Err("赌约已经成立，无需重复打赌")
          } else if world.sealed_after_asking {
            Err(
              "同桌笑着拒绝了打赌：「你封存前刚听完我说爱吃" +
              world.desk_mate_favorite +
              "，抄完答案才来赌，想白嫖可乐啊？」",
            )
          } else {
            Ok({ duration_minutes: 10, committed_payload: MakeColaBet, })
          }
      }
    },
    apply_action: fn(world, record) {
      match record.payload {
        SleepDays(days) =>
          { world, summary: "睡了 " + days.to_string() + " 天", }
        AskDeskMateFavorite => {
          let chats = clone_chats(world.chat_log)
          chats.push({
            at: record.started_at,
            sender: "我",
            text: "你最爱吃什么水果啊？",
          })
          chats.push({
            at: record.completed_at,
            sender: "同桌",
            text: "那肯定是" + world.desk_mate_favorite + "啊！",
          })
          {
            world: {
              ..world,
              told_favorite_in_this_timeline: true,
              chat_log: chats,
            },
            summary: "问同桌最爱吃什么，对方回答：" +
            world.desk_mate_favorite,
          }
        }
        WriteAnswer(ans) =>
          {
            world: { ..world, answer: Some(ans), },
            summary: "在时间胶囊草稿写下答案：「" + ans + "」",
          }
        SealCapsule =>
          {
            world: {
              ..world,
              capsule_status: Sealed,
              sealed_after_asking: world.told_favorite_in_this_timeline,
            },
            summary: "封存了时间胶囊",
          }
        MakeColaBet => {
          let chats = clone_chats(world.chat_log)
          chats.push({
            at: record.started_at,
            sender: "我",
            text: "打赌一瓶可乐，我胶囊里写的绝对是你最爱吃的！",
          })
          chats.push({
            at: record.completed_at,
            sender: "同桌",
            text: "成交！2026 年公开那天看谁请客。",
          })
          {
            world: { ..world, bet_placed: true, chat_log: chats, },
            summary: "与同桌立下「一瓶可乐」的赌约",
          }
        }
      }
    },
    collect_live_memories: fn(world, record) {
      match record.payload {
        AskDeskMateFavorite => [KnowsFavorite(world.desk_mate_favorite)]
        _ => []
      }
    },
    observe_world: fn(world, _now, obs) {
      match obs {
        ReadChatLog =>
          Ok({
            summary: "翻看了聊天记录（共 " +
            world.chat_log.length().to_string() +
            " 条），时间未推进",
            fact_id: "read_chat:" + world.chat_log.length().to_string(),
            memories: [],
          })
        OpenCapsule =>
          if world.capsule_status != Public {
            Err(
              "时间胶囊尚未到公开时间（2026-07-28 14:00 自动公开）",
            )
          } else {
            let (ans_label, ans_mem, fact_suffix) = match world.answer {
              Some(a) => (a, a, "val:" + a)
              None => ("（未填写答案）", "", "empty")
            }
            let (fact_id, debt_text) = match world.debt {
              NoDebt =>
                (
                  "capsule_open:no_debt:" + fact_suffix,
                  "打开胶囊：内容为「" +
                  ans_label +
                  "」。未立赌约（或未封存），无债务。",
                )
              DeskMateOwesPlayer =>
                (
                  "capsule_open:desk_mate_owes:" + fact_suffix,
                  "打开胶囊：内容为「" +
                  ans_label +
                  "」，猜中了！同桌欠你一瓶可乐。",
                )
              PlayerOwesDeskMate =>
                (
                  "capsule_open:player_owes:" + fact_suffix,
                  "打开胶囊：内容为「" +
                  ans_label +
                  "」，猜错了！你欠同桌一瓶可乐。",
                )
            }
            Ok({
              summary: debt_text,
              fact_id,
              memories: [SawPublicOutcome(ans_mem, world.debt)],
            })
          }
      }
    },
    /// Note: `death_at` restricts主动日期穿越 (manual calendar jumps) past mortality,
    /// matching narrative settlement semantics where natural life progression is handled separately.
    can_arrive: fn(world, target_time) {
      match world.death_at {
        Some(dead_t) =>
          if target_time >= dead_t {
            Err("主角在该时刻已离世，无法抵达")
          } else {
            Ok(())
          }
        None => Ok(())
      }
    },
  }
}

///|
/// Deep-copy helper isolating `CapsuleWorld`'s mutable `chat_log` array for Frontier & Checkpoint acceleration.
pub fn clone_capsule_world(w : CapsuleWorld) -> CapsuleWorld {
  { ..w, chat_log: clone_chats(w.chat_log), }
}

///|
/// Default runtime acceleration options for Time Capsule sessions (Frontier + bounded 4 MiB checkpoint pool).
pub fn capsule_acceleration_options() -> @engine.AccelerationOptions[
  CapsuleWorld,
] {
  @engine.AccelerationOptions::new(
    clone_capsule_world,
    checkpoint_interval=32,
    max_checkpoints=24,
    estimate_world_size=Some(fn(w) {
      (w.chat_log.length() * 96 + 256).to_int64()
    }),
    memory_budget=Some(4194304L),
  )
}

///|
pub fn start_capsule_session(
  config~ : CapsuleConfig = CapsuleConfig::default(),
) -> @engine.TimelineEngine[
  CapsuleWorld,
  CapsuleAction,
  CapsuleEvent,
  CapsuleMemory,
  CapsuleObservation,
] {
  let eng = @engine.TimelineEngine::start(
    capsule_story_rules(config~),
    memory_key=Some(memory_dedup_key),
  )
  eng.enable_acceleration(capsule_acceleration_options())
  eng
}
