///|
/// High-Freedom 2012 Class Time Capsule Micro-Sandbox (`demo.class_sandbox`, v0.3.0).
/// Demonstrates systemic freedom via 5 orthogonal desktop verbs x 5 contacts,
/// `CalendarDate::weekday()`, `StaticEventIndex` + `generate_recurring_events`,
/// genuinely cancellable dynamic events, `BeforeOriginPolicy::ClampToOrigin`,
/// and zero-popup 2026 desktop memo causality — with zero hardcoded quest rails.

///|
pub let current_sandbox_rules_version : String = "0.3.0"

///|
/// Maximum UTF-16 code units allowed in a player capsule text.
pub let max_capsule_chars : Int32 = 240

///|
#derive(Eq, Debug)
pub(all) enum ContactId {
  Group
  Monitor
  BestFriend
  DeskMate
  Teacher
}

///|
#derive(Eq, Debug)
pub(all) enum TalkTopic {
  SayHi
  ProbeSecret
  Tease
}

///|
#derive(Eq, Debug)
pub(all) enum SecretKind {
  DeskMateFruit
  BestFriendConfess
  MonitorDream
  TeacherWarmth
}

///|
#derive(Eq, Debug)
pub(all) enum SandboxCapsuleStatus {
  Open
  Sealed
  Expired
  Public
}

///|
#derive(Eq, Debug)
pub(all) enum SandboxColaDebt {
  NoDebt
  DeskMateOwesPlayer
  PlayerOwesDeskMate
}

///|
#derive(Eq, Debug)
pub(all) struct SandboxMessage {
  id : String
  room : ContactId
  at : @engine.GameTime
  sender : String
  text : String
  forwarded_from : String?
}

///|
#derive(Eq, Debug)
pub(all) struct SandboxWorld {
  capsule_status : SandboxCapsuleStatus
  public_wall_open : Bool
  player_capsule_text : String
  player_embedded_secrets : Array[SecretKind]
  bet_placed : Bool
  cola_debt : SandboxColaDebt
  asked_dm_in_this_timeline : Bool
  sealed_after_asking_dm : Bool
  bf_exposed_to_teacher : Bool
  bf_exposed_to_group : Bool
  bf_confession_cancelled : Bool
  dm_teased_in_group : Bool
  forwarded_echo : Bool
  teacher_touched : Bool
  prophet_shows_in_group : Int32
  poke_group : Int32
  poke_monitor : Int32
  poke_best_friend : Int32
  poke_desk_mate : Int32
  poke_teacher : Int32
  teacher_raid_at : @engine.GameTime?
  teacher_raid_fired : Bool
  bf_confession_revealed : Bool
  prophet_uproar_fired : Bool
  summer_log_days : Int32
  next_msg_id : Int32
  messages : Array[SandboxMessage]
}

///|
#derive(Eq, Debug)
pub(all) enum SandboxAction {
  Talk(ContactId, TalkTopic)
  ForwardMessage(String, ContactId)
  Poke(ContactId)
  UseMemory(SecretKind, ContactId)
  WriteCapsule(String, Array[SecretKind])
  SealCapsule
  StartColaBet
  SleepMinutes(Int32)
  SleepDays(Int32)
}

///|
#derive(Eq, Debug)
pub(all) enum SandboxEvent {
  AfternoonReminder
  EveningInvite
  EveningLeft
  DeadlineSeal
  NextDayBuzz
  SummerCheckIn(String)
  PublicWallOpens
  ColaBetSettles
  BestFriendConfessionReveals
  ProphetUproar
  TeacherHomeworkRaid
}

///|
#derive(Eq, Debug)
pub(all) enum SandboxMemory {
  KnownSecret(SecretKind)
  SawPublicCapsule(ContactId, String)
  SawColaOutcome(SandboxColaDebt)
  WitnessedTimelineTag(String)
}

///|
#derive(Eq, Debug)
pub(all) enum SandboxObservation {
  InspectPublicCapsule(ContactId)
  ReadDesktopMemo
}

///|
pub(all) struct SandboxConfig {
  max_jumps : Int32?
  max_date : @engine.CalendarDate
  policy : @engine.EnginePolicy
}

///|
pub fn SandboxConfig::default() -> SandboxConfig {
  {
    max_jumps: None,
    max_date: @engine.CalendarDate::new(2035, 12, 31).unwrap(),
    policy: { ..@engine.EnginePolicy::default(), before_origin: ClampToOrigin, },
  }
}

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
      buf.write_char('\uFFFD')
      i = i + 1
    } else if cu >= 0xDC00 && cu <= 0xDFFF {
      buf.write_char('\uFFFD')
      i = i + 1
    } else {
      buf.write_char(s[i].to_int().unsafe_to_char())
      i = i + 1
    }
  }
  buf.to_string()
}

///|
pub fn contact_name(c : ContactId) -> String {
  match c {
    Group => "高二(3)班群"
    Monitor => "班长·陈序"
    BestFriend => "死党·赵小胖"
    DeskMate => "同桌·林小雨"
    Teacher => "班主任·王老师"
  }
}

///|
pub fn secret_label(s : SecretKind) -> String {
  match s {
    DeskMateFruit => "林小雨最爱吃「芒果干」"
    BestFriendConfess => "赵小胖想借胶囊向隔壁班林然表白"
    MonitorDream => "陈序偷偷立志 2026 年当上主治医师"
    TeacherWarmth => "王老师在胶囊里写「一直很骄傲带过这届」"
  }
}

///|
pub fn weekday_zh(w : @engine.Weekday) -> String {
  match w {
    Mon => "星期一"
    Tue => "星期二"
    Wed => "星期三"
    Thu => "星期四"
    Fri => "星期五"
    Sat => "星期六"
    Sun => "星期日"
  }
}

///|
fn clone_messages(src : Array[SandboxMessage]) -> Array[SandboxMessage] {
  let out : Array[SandboxMessage] = []
  for i = 0; i < src.length(); i = i + 1 {
    out.push(src[i])
  }
  out
}

///|
fn clone_secrets(src : Array[SecretKind]) -> Array[SecretKind] {
  let out : Array[SecretKind] = []
  for i = 0; i < src.length(); i = i + 1 {
    out.push(src[i])
  }
  out
}

///|
fn has_secret(arr : Array[SecretKind], target : SecretKind) -> Bool {
  for i = 0; i < arr.length(); i = i + 1 {
    if arr[i] == target {
      return true
    }
  }
  false
}

///|
fn canonicalize_secrets(src : Array[SecretKind]) -> Array[SecretKind] {
  let order : Array[SecretKind] = [
    DeskMateFruit,
    BestFriendConfess,
    MonitorDream,
    TeacherWarmth,
  ]
  let out : Array[SecretKind] = []
  for i = 0; i < order.length(); i = i + 1 {
    if has_secret(src, order[i]) {
      out.push(order[i])
    }
  }
  out
}

///|
fn find_message_by_id(
  msgs : Array[SandboxMessage],
  id : String,
) -> SandboxMessage? {
  for i = 0; i < msgs.length(); i = i + 1 {
    if msgs[i].id == id {
      return Some(msgs[i])
    }
  }
  None
}

///|
fn push_msg(
  msgs : Array[SandboxMessage],
  next_id : Ref[Int32],
  room : ContactId,
  at : @engine.GameTime,
  sender : String,
  text : String,
  forwarded_from~ : String? = None,
) -> Unit {
  let id = "m_" + next_id.val.to_string()
  next_id.val = next_id.val + 1
  msgs.push({ id, room, at, sender, text, forwarded_from, })
}

///|
fn initial_sandbox_world(origin : @engine.GameTime) -> SandboxWorld {
  let msgs : Array[SandboxMessage] = [
    {
      id: "m_grp_1",
      room: Group,
      at: origin,
      sender: "班长·陈序",
      text: "咱们搞个时间胶囊吧？给十四年后的自己留段话，今晚 23:59 封存，2026 年 7 月 28 日 14:30 同学聚会一起公开！",
      forwarded_from: None,
    },
    {
      id: "m_grp_2",
      room: Group,
      at: origin,
      sender: "死党·赵小胖",
      text: "卧槽，那我不得给未来的自己留几张硬核整活截图哈哈哈哈",
      forwarded_from: None,
    },
    {
      id: "m_grp_3",
      room: Group,
      at: origin,
      sender: "班主任·王老师",
      text: "我还在群里。暑假作业写完了吗？",
      forwarded_from: None,
    },
    {
      id: "m_grp_4",
      room: Group,
      at: origin,
      sender: "死党·赵小胖",
      text: "老师好！！我在认真写数学卷子！！",
      forwarded_from: None,
    },
    {
      id: "m_mon_1",
      room: Monitor,
      at: origin,
      sender: "班长·陈序",
      text: "活动页面建好了，你打算写点什么？填完记得点封存，今晚 23:59 准时锁死。",
      forwarded_from: None,
    },
    {
      id: "m_bf_1",
      room: BestFriend,
      at: origin,
      sender: "死党·赵小胖",
      text: "兄弟跟你说个绝密的——我打算借这个胶囊跟隔壁班林然表白，反正十四年后才看得见，怕个屁！千万别外传啊！",
      forwarded_from: None,
    },
    {
      id: "m_dm_1",
      room: DeskMate,
      at: origin,
      sender: "同桌·林小雨",
      text: "喂，你先填胶囊我就跟！别想着套我话，我才不随便告诉你我最爱吃什么水果呢。",
      forwarded_from: None,
    },
    {
      id: "m_tea_1",
      room: Teacher,
      at: origin,
      sender: "班主任·王老师",
      text: "（在线签名：暑假过半，收收心，少吹空调多写卷子，有事直接说别发窗口抖动。）",
      forwarded_from: None,
    },
  ]
  {
    capsule_status: Open,
    public_wall_open: false,
    player_capsule_text: "",
    player_embedded_secrets: [],
    bet_placed: false,
    cola_debt: NoDebt,
    asked_dm_in_this_timeline: false,
    sealed_after_asking_dm: false,
    bf_exposed_to_teacher: false,
    bf_exposed_to_group: false,
    bf_confession_cancelled: false,
    dm_teased_in_group: false,
    forwarded_echo: false,
    teacher_touched: false,
    prophet_shows_in_group: 0,
    poke_group: 0,
    poke_monitor: 0,
    poke_best_friend: 0,
    poke_desk_mate: 0,
    poke_teacher: 0,
    teacher_raid_at: None,
    teacher_raid_fired: false,
    bf_confession_revealed: false,
    prophet_uproar_fired: false,
    summer_log_days: 0,
    next_msg_id: 100,
    messages: msgs,
  }
}

///|
/// Build the immutable `v0.3.0` static event schedule for `class_sandbox`,
/// combining fixed story milestones with a 14-day recurring summer bulletin generated
/// via `@engine.generate_recurring_events`.
pub fn sandbox_static_events() -> Array[@engine.ScheduledEvent[SandboxEvent]] {
  let events : Array[@engine.ScheduledEvent[SandboxEvent]] = [
    {
      id: "st_01_afternoon_reminder",
      at: @engine.GameTime::new(2012, 7, 28, 15, 0).unwrap(),
      payload: AfternoonReminder,
    },
    {
      id: "st_02_evening_invite",
      at: @engine.GameTime::new(2012, 7, 28, 17, 0).unwrap(),
      payload: EveningInvite,
    },
    {
      id: "st_03_evening_left",
      at: @engine.GameTime::new(2012, 7, 28, 17, 15).unwrap(),
      payload: EveningLeft,
    },
    {
      id: "st_04_deadline_seal",
      at: @engine.GameTime::new(2012, 7, 28, 23, 59).unwrap(),
      payload: DeadlineSeal,
    },
    {
      id: "st_05_next_day_buzz",
      at: @engine.GameTime::new(2012, 7, 29, 10, 0).unwrap(),
      payload: NextDayBuzz,
    },
    {
      id: "st_06_public_wall_open",
      at: @engine.GameTime::new(2026, 7, 28, 14, 30).unwrap(),
      payload: PublicWallOpens,
    },
  ]
  // Demonstrate v0.3.0 pure recurrence helper: 14-day summer check-in reminders
  let summer_recurring = @engine.generate_recurring_events(
    {
      rule_id: "st_summer_log",
      pattern: Daily,
      start_date: @engine.CalendarDate::new(2012, 7, 29).unwrap(),
      end_date: @engine.CalendarDate::new(2012, 8, 11).unwrap(),
      hour: 20,
      minute: 0,
      payload: fn(d) { SummerCheckIn(d.format()) },
    },
    max_events=32,
  ).unwrap()
  for i = 0; i < summer_recurring.length(); i = i + 1 {
    events.push(summer_recurring[i])
  }
  events
}

///|
/// Synthesize the quiet zero-popup desktop sticky note lines for any timestamp.
/// Pure function of `(world, now, jumps_used)` — never shows meta-popups.
pub fn synthesize_desktop_memo(
  world : SandboxWorld,
  now : @engine.GameTime,
  jumps_used : Int32,
) -> Array[String] {
  let lines : Array[String] = []
  if now.year < 2026 {
    lines.push(
      "2012-07-28 备忘：冰箱里还剩半瓶冰镇可乐，电风扇别对着吹太久。",
    )
    if world.capsule_status == Open {
      lines.push(
        "班级时间胶囊今晚 23:59 截止，随时可以写内容或封存。",
      )
    } else if world.capsule_status == Sealed {
      lines.push(
        "时间胶囊已封存，静待 2026 年 7 月 28 日 14:30 解封。",
      )
    } else {
      lines.push("时间胶囊报名通道已关闭。")
    }
    if world.bet_placed {
      lines.push(
        "和林小雨打赌一瓶冰可乐：2026 公开墙见分晓。",
      )
    }
    if world.bf_confession_cancelled {
      lines.push(
        "赵小胖头像灰了——听说刚才在家里被紧急没收网线。",
      )
    }
    if world.teacher_raid_fired {
      lines.push(
        "桌面多了一份王老师发的《高二暑期数学强化卷.doc》。",
      )
    }
    if jumps_used >= 2 {
      lines.push(
        "奇怪，刚才右下角系统日期好像自己跳过……风扇还在嗡嗡转。",
      )
    }
  } else {
    if !world.public_wall_open {
      lines.push(
        "今日待办：下午 14:30 高二(3)班同学聚会，时间胶囊即将解封。",
      )
    } else {
      lines.push(
        "2026 同学聚会进行中：十四年前的班级时间胶囊墙已全部解封。",
      )
    }
    if jumps_used >= 3 {
      lines.push(
        "提醒自己：别再手痒乱改右下角系统日期了，总觉得记忆里多了几段平行下午。",
      )
    }
    match world.cola_debt {
      DeskMateOwesPlayer =>
        lines.push(
          "记得找林小雨兑现那瓶欠了十四年的冰可乐（她已经承认愿赌服输）。",
        )
      PlayerOwesDeskMate =>
        lines.push(
          "聚会路上先去便利店买瓶冰可乐，当年没猜中她的最爱，愿赌服输。",
        )
      NoDebt => ()
    }
    if world.bf_confession_cancelled {
      lines.push(
        "赵小胖说这辈子都不想再提 2012 年那个周六下午，但顺带考上了好大学。",
      )
    } else if world.bf_confession_revealed {
      lines.push(
        "赵小胖刚才在群里表白胶囊公开直接社死，晚饭记得替他打圆场。",
      )
    }
    if world.prophet_uproar_fired {
      lines.push(
        "陈序私信追问你 2012 年到底怎么精准预言全班秘密——装糊涂笑过去就行。",
      )
    }
    if world.teacher_raid_fired {
      lines.push(
        "王老师如今微信签名仍是「有事直接说，别发拍一拍」。",
      )
    }
    if world.teacher_touched {
      lines.push(
        "王老师今年退休，聚会合完影记得单独敬他一杯热茶。",
      )
    }
    if world.forwarded_echo {
      lines.push(
        "相册里还留着当年把别人消息原样转回去的沙雕截图。",
      )
    }
  }
  lines
}

///|
/// Build a deterministic public capsule card text for a contact once `public_wall_open == true`.
pub fn public_capsule_card_text(
  world : SandboxWorld,
  owner : ContactId,
) -> String {
  match owner {
    DeskMate =>
      "「写给 2026 年的林小雨：希望那时候已经实现芒果干自由！要是旁边那位还记得跟我打赌，赢了可乐别赖账。」"
    BestFriend =>
      if world.bf_confession_cancelled {
        "「（2012-07-28 晚紧急重改版）感谢老王当年夏天及时拔我网线，让我收心多刷了十套数学卷子……兄弟你给我等着！」"
      } else {
        "「写给十四年后的自己：林然，如果 2026 年你看到这行字还单身，能不能给高二(3)班赵小胖一个请你看电影的机会？」"
      }
    Monitor =>
      "「写给 2026 年的陈序：今天是 2012 年 7 月 28 日星期六，愿十四年后的你已经穿上白大褂，成为一名靠谱的主治医师。」"
    Teacher =>
      if world.teacher_touched {
        "「致高二(3)班全体：嘴上天天催你们交作业，其实能带你们这届，老师一直很骄傲。（另：某位同学当年突然说出的那句话，老师记了十四年。）」"
      } else if world.teacher_raid_fired {
        "「致高二(3)班全体：嘴上天天催你们交作业，其实能带你们这届，老师一直很骄傲。（除了某位连发三次窗口抖动的同学，数学卷子补完没有？）」"
      } else {
        "「致高二(3)班全体：嘴上天天催你们交作业，其实能带你们这届，老师一直很骄傲。祝各位前程似锦。」"
      }
    Group => {
      let own_body = if world.player_capsule_text == "" &&
        world.player_embedded_secrets.is_empty() {
        "（空白胶囊——当年什么也没留下）"
      } else {
        let buf = StringBuilder()
        if world.player_capsule_text != "" {
          buf.write_string("「")
          buf.write_string(world.player_capsule_text)
          buf.write_string("」")
        }
        if !world.player_embedded_secrets.is_empty() {
          if world.player_capsule_text != "" {
            buf.write_string(" ｜ ")
          }
          buf.write_string("附带预言条目（")
          buf.write_string(world.player_embedded_secrets.length().to_string())
          buf.write_string(" 条）：")
          for i = 0; i < world.player_embedded_secrets.length(); i = i + 1 {
            if i > 0 {
              buf.write_string("；")
            }
            buf.write_string(secret_label(world.player_embedded_secrets[i]))
          }
        }
        buf.to_string()
      }
      if world.prophet_uproar_fired {
        own_body +
        " ——【全班炸锅：2012 年精准命中多条未来隐私，被封为《2026 预言书》！】"
      } else {
        own_body
      }
    }
  }
}

///|
fn compute_timeline_tag(world : SandboxWorld) -> String {
  let parts : Array[String] = []
  match world.cola_debt {
    DeskMateOwesPlayer => parts.push("win_cola")
    PlayerOwesDeskMate => parts.push("lose_cola")
    NoDebt => ()
  }
  if world.bf_confession_cancelled {
    parts.push("bf_cancelled")
  } else if world.bf_confession_revealed {
    parts.push("bf_confessed")
  }
  if world.prophet_uproar_fired {
    parts.push("prophet_book")
  }
  if world.teacher_raid_fired {
    parts.push("teacher_raid")
  }
  if world.teacher_touched {
    parts.push("teacher_touched")
  }
  if parts.is_empty() {
    "quiet_reunion"
  } else {
    let buf = StringBuilder()
    for i = 0; i < parts.length(); i = i + 1 {
      if i > 0 {
        buf.write_char('+')
      }
      buf.write_string(parts[i])
    }
    buf.to_string()
  }
}

///|
pub fn sandbox_story_rules(
  config~ : SandboxConfig = SandboxConfig::default(),
) -> @engine.StoryRules[
  SandboxWorld,
  SandboxAction,
  SandboxEvent,
  SandboxMemory,
  SandboxObservation,
] {
  let origin = @engine.GameTime::new(2012, 7, 28, 14, 0).unwrap()
  let deadline_seal_at = @engine.GameTime::new(2012, 7, 28, 23, 59).unwrap()
  let cola_settle_at = @engine.GameTime::new(2026, 7, 28, 14, 32).unwrap()
  let bf_confess_at = @engine.GameTime::new(2026, 7, 28, 14, 35).unwrap()
  let prophet_at = @engine.GameTime::new(2026, 7, 28, 14, 40).unwrap()
  {
    story_id: "demo.class_sandbox",
    rules_version: current_sandbox_rules_version,
    origin,
    max_date: config.max_date,
    max_jumps: config.max_jumps,
    policy: config.policy,
    initial_world: fn() { initial_sandbox_world(origin) },
    // Genuinely cancellable / conditional dynamic events ONLY (static schedule lives in StaticEventIndex!)
    scheduled_events: fn(w) {
      let dyn_events : Array[@engine.ScheduledEvent[SandboxEvent]] = []
      if w.bet_placed {
        dyn_events.push({
          id: "dyn_cola_bet_settle",
          at: cola_settle_at,
          payload: ColaBetSettles,
        })
      }
      // Iron Law #3: If BestFriend was exposed in 2012, confession event is GENUINELY CANCELLED (absent!)
      if !w.bf_confession_cancelled {
        dyn_events.push({
          id: "dyn_bf_confession_reveal",
          at: bf_confess_at,
          payload: BestFriendConfessionReveals,
        })
      }
      if w.player_embedded_secrets.length() >= 2 {
        dyn_events.push({
          id: "dyn_prophet_uproar",
          at: prophet_at,
          payload: ProphetUproar,
        })
      }
      match w.teacher_raid_at {
        Some(raid_t) =>
          dyn_events.push({
            id: "dyn_teacher_homework_raid",
            at: raid_t,
            payload: TeacherHomeworkRaid,
          })
        None => ()
      }
      dyn_events
    },
    apply_event: fn(w, ev) {
      let msgs = clone_messages(w.messages)
      let next_id : Ref[Int32] = Ref(w.next_msg_id)
      match ev.payload {
        AfternoonReminder => {
          push_msg(
            msgs,
            next_id,
            Group,
            ev.at,
            "班长·陈序",
            "提醒一下大家，活动今晚 23:59 自动截止，想好写什么就早点封存呀！",
          )
          {
            world: { ..w, messages: msgs, next_msg_id: next_id.val, },
            summary: "15:00 班长在群里提醒今晚截止",
          }
        }
        EveningInvite => {
          push_msg(
            msgs,
            next_id,
            Group,
            ev.at,
            "同桌·林小雨",
            "太阳下山了！我和赵小胖准备去校门口买冰棍，有人一起吗？",
          )
          {
            world: { ..w, messages: msgs, next_msg_id: next_id.val, },
            summary: "17:00 群里约校门口买冰棍",
          }
        }
        EveningLeft => {
          push_msg(
            msgs,
            next_id,
            Group,
            ev.at,
            "同桌·林小雨",
            "等了十五分钟没人应，那我们先出发啦～",
          )
          {
            world: { ..w, messages: msgs, next_msg_id: next_id.val, },
            summary: "17:15 大家不等你先出门了",
          }
        }
        DeadlineSeal => {
          let next_status : SandboxCapsuleStatus = match w.capsule_status {
            Open => Expired
            other => other
          }
          push_msg(
            msgs,
            next_id,
            Group,
            ev.at,
            "系统公告",
            "23:59 时间到！高二(3)班时间胶囊已全部封存入库，将在 2026-07-28 14:30 解封。",
          )
          {
            world: {
              ..w,
              capsule_status: next_status,
              messages: msgs,
              next_msg_id: next_id.val,
            },
            summary: "23:59 时间胶囊通道关闭并封存",
          }
        }
        NextDayBuzz => {
          push_msg(
            msgs,
            next_id,
            Group,
            ev.at,
            "班长·陈序",
            "早安！昨晚大家都提交完了吧，接下来就等十四年后的星期二拆盲盒了。",
          )
          {
            world: { ..w, messages: msgs, next_msg_id: next_id.val, },
            summary: "次日 10:00 班长在群里复盘封存",
          }
        }
        SummerCheckIn(_) =>
          {
            world: { ..w, summer_log_days: w.summer_log_days + 1, },
            summary: "暑假日常签到记录 +1",
          }
        PublicWallOpens => {
          let debt : SandboxColaDebt = if w.bet_placed {
            let guessed_right = w.player_capsule_text.contains("芒果干") ||
              has_secret(w.player_embedded_secrets, DeskMateFruit)
            if guessed_right {
              DeskMateOwesPlayer
            } else {
              PlayerOwesDeskMate
            }
          } else {
            NoDebt
          }
          push_msg(
            msgs,
            next_id,
            Group,
            ev.at,
            "班长·陈序",
            "2026 年 7 月 28 日星期二 14:30 到点！十四年前的高二(3)班时间胶囊公开墙正式解封！",
          )
          {
            world: {
              ..w,
              capsule_status: Public,
              public_wall_open: true,
              cola_debt: debt,
              messages: msgs,
              next_msg_id: next_id.val,
            },
            summary: "2026-07-28 14:30 时间胶囊公开墙解封",
          }
        }
        ColaBetSettles => {
          let line = match w.cola_debt {
            DeskMateOwesPlayer =>
              "卧槽！！你胶囊里真写着「芒果干」？！十四年前你到底怎么猜中的，这瓶冰可乐我请定了！"
            PlayerOwesDeskMate =>
              "哈哈哈哈我就说你猜不中吧！我最爱吃的是芒果干，冰可乐归我了，愿赌服输！"
            NoDebt => "哈哈当年咱们好像没把赌约立到底。"
          }
          push_msg(msgs, next_id, Group, ev.at, "同桌·林小雨", line)
          {
            world: { ..w, messages: msgs, next_msg_id: next_id.val, },
            summary: "2026 群聊结算可乐赌约",
          }
        }
        BestFriendConfessionReveals => {
          push_msg(
            msgs,
            next_id,
            Group,
            ev.at,
            "死党·赵小胖",
            "救命！！谁把公开墙投到大屏幕上了！！我十四年前写给林然的表白信全班都在起哄啊！！！",
          )
          {
            world: {
              ..w,
              bf_confession_revealed: true,
              messages: msgs,
              next_msg_id: next_id.val,
            },
            summary: "2026 赵小胖的表白胶囊公开社死",
          }
        }
        ProphetUproar => {
          push_msg(
            msgs,
            next_id,
            Group,
            ev.at,
            "班长·陈序",
            "等一下！！都来看主角的胶囊——他 2012 年居然一字不差写中了全班好几个人的秘密？！你是穿越回来的还是黑了服务器？！",
          )
          {
            world: {
              ..w,
              prophet_uproar_fired: true,
              messages: msgs,
              next_msg_id: next_id.val,
            },
            summary: "2026《预言书》胶囊引发全班炸锅",
          }
        }
        TeacherHomeworkRaid => {
          push_msg(
            msgs,
            next_id,
            Teacher,
            ev.at,
            "班主任·王老师",
            "说了别连抖三次窗口。刚把《高二暑期数学强化卷》发你邮箱了，今晚八点前拍照片交给我检查。",
          )
          push_msg(
            msgs,
            next_id,
            Group,
            ev.at,
            "班主任·王老师",
            "@全体成员 顺便抽查一下暑假作业进度，谁有空发窗口抖动说明题还不够多。",
          )
          {
            world: {
              ..w,
              teacher_raid_fired: true,
              messages: msgs,
              next_msg_id: next_id.val,
            },
            summary: "王老师发起暑假作业突击检查",
          }
        }
      }
    },
    prepare_action: fn(w, now, act) {
      match act {
        Talk(_, _) => Ok({ duration_minutes: 5, committed_payload: act, })
        ForwardMessage(msg_id, _) =>
          match find_message_by_id(w.messages, msg_id) {
            Some(_) => Ok({ duration_minutes: 3, committed_payload: act, })
            None =>
              Err("该消息在当前时间线尚未出现，无法转发")
          }
        Poke(_) => Ok({ duration_minutes: 2, committed_payload: act, })
        UseMemory(_, _) => Ok({ duration_minutes: 4, committed_payload: act, })
        WriteCapsule(raw_text, raw_secrets) =>
          if w.capsule_status != Open {
            Err(
              "时间胶囊已封存或已过 23:59 截止时间，无法修改",
            )
          } else if !is_well_formed_utf16(raw_text) {
            Err("胶囊内容包含非法 UTF-16 字符")
          } else {
            let trimmed = raw_text.trim().to_owned()
            let canon_secrets = canonicalize_secrets(raw_secrets)
            if trimmed == "" && canon_secrets.is_empty() {
              Err("胶囊正文和附带预言不能同时为空")
            } else if trimmed.length() > max_capsule_chars {
              Err(
                "胶囊内容过长（最多 " +
                max_capsule_chars.to_string() +
                " 字符）",
              )
            } else {
              Ok({
                duration_minutes: 5,
                committed_payload: WriteCapsule(trimmed, canon_secrets),
              })
            }
          }
        SealCapsule =>
          if w.capsule_status != Open {
            Err("时间胶囊当前不在可封存状态")
          } else if w.player_capsule_text == "" &&
            w.player_embedded_secrets.is_empty() {
            Err("请先写点内容或勾选预言条目再封存")
          } else {
            Ok({ duration_minutes: 5, committed_payload: SealCapsule, })
          }
        StartColaBet =>
          if w.capsule_status == Public {
            Err("胶囊已经公开，不能事后打赌")
          } else if w.capsule_status != Sealed {
            Err(
              "林小雨：你得先把胶囊封存锁定，咱俩再打赌！",
            )
          } else if w.bet_placed {
            Err("已经立下可乐赌约了")
          } else if w.sealed_after_asking_dm || w.asked_dm_in_this_timeline {
            Err(
              "林小雨：这条时间线里我都亲口告诉你最爱吃芒果干了，现在来打赌算耍赖！",
            )
          } else {
            Ok({ duration_minutes: 5, committed_payload: StartColaBet, })
          }
        SleepMinutes(m) =>
          if m <= 0 || m > 1440 {
            Err("单次摸鱼/等待时长必须在 1～1440 分钟之间")
          } else {
            match now.try_add_minutes(m.to_int64()) {
              Some(t) if t.date() <= config.max_date =>
                Ok({ duration_minutes: m, committed_payload: SleepMinutes(m), })
              _ => Err("目标时间超出允许范围")
            }
          }
        SleepDays(d) =>
          if d <= 0 || d > 3650 {
            Err("单次睡觉天数必须在 1～3650 天之间")
          } else {
            match now.try_add_days(d) {
              Some(t) if t.date() <= config.max_date =>
                Ok({
                  duration_minutes: d * 1440,
                  committed_payload: SleepDays(d),
                })
              _ => Err("目标日期超出允许范围")
            }
          }
      }
    },
    apply_action: fn(w, rec) {
      let msgs = clone_messages(w.messages)
      let next_id : Ref[Int32] = Ref(w.next_msg_id)
      let mut nw = w
      match rec.payload {
        Talk(room, topic) => {
          let (me_text, reply_sender, reply_text) = match (room, topic) {
            (Group, SayHi) =>
              (
                "各位暑假都在干嘛呢，空调开几度？", "班长·陈序",
                "吹着电风扇建活动页呢，记得今晚 23:59 前把胶囊填好！",
              )
            (Group, ProbeSecret) =>
              (
                "有没有人透露下自己胶囊准备写点啥？", "同桌·林小雨",
                "说出来就不灵啦！十四年后自己看去～",
              )
            (Group, Tease) =>
              (
                "赵小胖刚才不是说要留硬核截图吗，怎么秒怂了？",
                "死党·赵小胖", "闭嘴！！老王头像还亮着呢！！",
              )
            (Monitor, SayHi) =>
              (
                "班长辛苦了，这页面做得挺像样啊。", "班长·陈序",
                "哈哈凑合能用，主要是怕十四年后大家换号失联，留个念想。",
              )
            (Monitor, ProbeSecret) =>
              (
                "班长你自己胶囊打算写什么呀，偷偷透个底？", "班长·陈序",
                "好吧只跟你说——我写的是希望 2026 年能顺利穿上白大褂，当上一名靠谱的主治医师。",
              )
            (Monitor, Tease) =>
              (
                "十四年后你要是忘了服务器密码咋办？", "班长·陈序",
                "别乌鸦嘴，我记在纸质日记本里锁抽屉了！",
              )
            (BestFriend, SayHi) =>
              if w.bf_confession_cancelled {
                (
                  "兄弟你网线还好吗……", "死党·赵小胖", "你还有脸问！！我爸罚我今晚背三篇古文！！",
                )
              } else {
                (
                  "哥们你真打算在胶囊里表白啊？", "死党·赵小胖",
                  "废话，十四年后谁还害羞啊，万一成了呢嘿嘿。",
                )
              }
            (BestFriend, ProbeSecret) =>
              (
                "你具体写给林然哪句了，给我参谋参谋？", "死党·赵小胖",
                "我就写了「如果十四年后你还单身，能不能给赵小胖一个请你看电影的机会」——绝对不能让老王和群里知道！",
              )
            (BestFriend, Tease) =>
              (
                "要不我现在帮你直接转给隔壁班？", "死党·赵小胖",
                "别搞！！你敢点转发咱俩十年交情当场绝交！！",
              )
            (DeskMate, SayHi) =>
              (
                "在干嘛呢，写完暑假作业没？", "同桌·林小雨", "刚吃完西瓜，在想胶囊里写点什么才不会让十四年后的自己尬死。",
              )
            (DeskMate, ProbeSecret) => {
              nw = { ..nw, asked_dm_in_this_timeline: true, }
              (
                "顺口问一句，你最爱吃的水果到底是啥来着？", "同桌·林小雨",
                "其实我最爱吃芒果干啦！不过你别拿这个跟我打赌啊，我都亲口告诉你了。",
              )
            }
            (DeskMate, Tease) =>
              (
                "你是不是准备在胶囊里写一页零食清单？", "同桌·林小雨",
                "要你管！先把你自己的胶囊填好再说！",
              )
            (Teacher, SayHi) =>
              (
                "王老师暑假好！我刚写完两页数学卷子。", "班主任·王老师",
                "嗯，保持节奏，劳逸结合。班里那个时间胶囊活动我也会留一段寄语。",
              )
            (Teacher, ProbeSecret) =>
              (
                "老师您也会往时间胶囊里写东西吗？写啥呀？", "班主任·王老师",
                "到时候 2026 年你们自己拆开看。对了，赵小胖最近有点浮躁，你多盯着点他。",
              )
            (Teacher, Tease) =>
              (
                "老师您平时也偷偷在群里潜水窥屏吗哈哈", "班主任·王老师",
                "群消息自己弹出来的，顺手看一眼。有空聊闲天不如多背十个英语单词。",
              )
          }
          push_msg(msgs, next_id, room, rec.started_at, "我", me_text)
          push_msg(
            msgs,
            next_id,
            room,
            rec.completed_at,
            reply_sender,
            reply_text,
          )
          {
            world: { ..nw, messages: msgs, next_msg_id: next_id.val, },
            summary: "在「" + contact_name(room) + "」发起对话",
          }
        }
        ForwardMessage(msg_id, target) => {
          let src = find_message_by_id(w.messages, msg_id).unwrap()
          let fwd_label = src.sender + "（" + contact_name(src.room) + "）"
          push_msg(
            msgs,
            next_id,
            target,
            rec.started_at,
            "我",
            src.text,
            forwarded_from=Some(fwd_label),
          )
          if target == src.room {
            // Hilarious self-echo!
            nw = { ..nw, forwarded_echo: true, }
            let responder = match target {
              Group => "死党·赵小胖"
              _ => contact_name(target)
            }
            push_msg(
              msgs,
              next_id,
              target,
              rec.completed_at,
              responder,
              "……你把这条消息原封不动又转回本窗口干嘛？你是复读机吗哈哈哈哈？",
            )
          } else if (msg_id == "m_bf_1" || src.text.contains("林然")) &&
            target == Teacher {
            if w.public_wall_open ||
              w.bf_confession_revealed ||
              w.capsule_status == Expired ||
              rec.completed_at >= deadline_seal_at {
              // Too late to alter 2012 sealed/revealed capsule; never retroactively flip cancelled flag.
              nw = { ..nw, bf_exposed_to_teacher: true, }
              let reply = if w.public_wall_open || w.bf_confession_revealed {
                "刚才公开墙上全班都已经看完了，都是十四年前的青春往事了，现在打小报告可撤不回啦哈哈。"
              } else {
                "时间胶囊昨晚 23:59 就封存入库了，赵小胖已经改不了内容啦，等十四年后自己面对吧。"
              }
              push_msg(
                msgs,
                next_id,
                Teacher,
                rec.completed_at,
                "班主任·王老师",
                reply,
              )
            } else {
              // Signature emergent chain: ratting out BestFriend in 2012 cancels 2026 confession!
              nw = {
                ..nw,
                bf_exposed_to_teacher: true,
                bf_confession_cancelled: true,
              }
              push_msg(
                msgs,
                next_id,
                Teacher,
                rec.completed_at,
                "班主任·王老师",
                "好，我知道了。我马上给赵小胖家长打个电话，让他高二暑假收收心，别胡思乱想。",
              )
              push_msg(
                msgs,
                next_id,
                BestFriend,
                rec.completed_at,
                "死党·赵小胖",
                "卧槽兄弟你把我私聊转给老王了？！我爸刚把我网线拔了，表白计划彻底泡汤！！我记住你了！！",
              )
            }
          } else if (msg_id == "m_bf_1" || src.text.contains("林然")) &&
            target == Group {
            if w.public_wall_open ||
              w.bf_confession_revealed ||
              w.capsule_status == Expired ||
              rec.completed_at >= deadline_seal_at {
              nw = { ..nw, bf_exposed_to_group: true, }
              let reply = if w.public_wall_open || w.bf_confession_revealed {
                "公开墙刚才已经把全班社死直播完了，你还截图二次鞭尸？！有本事回 2012 年拦我啊！"
              } else {
                "晚啦！23:59 胶囊早就锁进库里删不掉了，完了完了十四年后要社死了！！"
              }
              push_msg(
                msgs,
                next_id,
                Group,
                rec.completed_at,
                "死党·赵小胖",
                reply,
              )
            } else {
              // Exposing BestFriend directly in Class Group before 23:59 deadline!
              nw = {
                ..nw,
                bf_exposed_to_group: true,
                bf_confession_cancelled: true,
              }
              push_msg(
                msgs,
                next_id,
                Group,
                rec.completed_at,
                "同桌·林小雨",
                "哇啊啊啊大瓜！！赵小胖居然想借胶囊表白林然！！",
              )
              push_msg(
                msgs,
                next_id,
                Group,
                rec.completed_at,
                "死党·赵小胖",
                "你大爷的把私聊转群里干嘛！！我不写了！我连夜把表白稿删了！！",
              )
              push_msg(
                msgs,
                next_id,
                Group,
                rec.completed_at,
                "班主任·王老师",
                "赵小胖，暑假作业写完了吗就开始琢磨隔壁班了？明天来学校一趟。",
              )
            }
          } else if msg_id == "m_dm_1" && target == Group {
            nw = { ..nw, dm_teased_in_group: true, }
            push_msg(
              msgs,
              next_id,
              Group,
              rec.completed_at,
              "同桌·林小雨",
              "喂！！你怎么把我的私聊原话转进班群里公开处刑啊！",
            )
          } else {
            let (responder, reply) = match target {
              Group =>
                (
                  "班长·陈序", "哈哈这条截图转发进群里挺乐的，大家别歪楼记得填胶囊。",
                )
              Monitor =>
                (
                  "班长·陈序", "收到，谢谢你转发给我，活动细节我会留意好的。",
                )
              BestFriend =>
                (
                  "死党·赵小胖", "哈哈哈你给我转这个干嘛，笑死我了。",
                )
              DeskMate =>
                (
                  "同桌·林小雨", "噢原来他们那边在聊这个呀，谢啦情报员！",
                )
              Teacher =>
                (
                  "班主任·王老师", "消息我看到了。同学之间多互相督促学习，少传些无关的闲话。",
                )
            }
            push_msg(msgs, next_id, target, rec.completed_at, responder, reply)
          }
          {
            world: { ..nw, messages: msgs, next_msg_id: next_id.val, },
            summary: "将「" +
            src.sender +
            "」的消息转发至「" +
            contact_name(target) +
            "」",
          }
        }
        Poke(target) => {
          push_msg(
            msgs,
            next_id,
            target,
            rec.started_at,
            "系统提示",
            "你向「" +
            contact_name(target) +
            "」发送了一个窗口抖动！",
          )
          match target {
            Teacher => {
              let next_cnt = w.poke_teacher + 1
              nw = { ..nw, poke_teacher: next_cnt, }
              if next_cnt == 1 {
                push_msg(
                  msgs,
                  next_id,
                  Teacher,
                  rec.completed_at,
                  "班主任·王老师",
                  "有事直接打字，别发窗口抖动。",
                )
              } else if next_cnt == 2 {
                push_msg(
                  msgs,
                  next_id,
                  Teacher,
                  rec.completed_at,
                  "班主任·王老师",
                  "最后提醒一次：再抖我窗口，十五分钟后我就检查你的暑假数学作业。",
                )
              } else {
                let raid_opt = match rec.completed_at.try_add_minutes(15L) {
                  Some(rt) if rt.date() <= config.max_date => Some(rt)
                  _ => None
                }
                let next_raid = match w.teacher_raid_at {
                  Some(_) => w.teacher_raid_at
                  None => raid_opt
                }
                nw = { ..nw, teacher_raid_at: next_raid, }
                push_msg(
                  msgs,
                  next_id,
                  Teacher,
                  rec.completed_at,
                  "班主任·王老师",
                  "行，胆子挺肥。等着，十五分钟后全套暑假数学强化卷发你邮箱！",
                )
              }
            }
            BestFriend => {
              let next_cnt = w.poke_best_friend + 1
              nw = { ..nw, poke_best_friend: next_cnt, }
              let reply = if next_cnt == 1 {
                "抖啥抖，我正打游戏呢差点送一血！"
              } else {
                "别抖了哥！！我屏幕都要被你震散架了哈哈哈哈！"
              }
              push_msg(
                msgs,
                next_id,
                BestFriend,
                rec.completed_at,
                "死党·赵小胖",
                reply,
              )
            }
            DeskMate => {
              let next_cnt = w.poke_desk_mate + 1
              nw = { ..nw, poke_desk_mate: next_cnt, }
              let reply = if next_cnt == 1 {
                "干嘛突然抖我窗口！吓我一跳！"
              } else {
                "再抖我我就把你拉黑十分钟哼！"
              }
              push_msg(
                msgs,
                next_id,
                DeskMate,
                rec.completed_at,
                "同桌·林小雨",
                reply,
              )
            }
            Monitor => {
              let next_cnt = w.poke_monitor + 1
              nw = { ..nw, poke_monitor: next_cnt, }
              push_msg(
                msgs,
                next_id,
                Monitor,
                rec.completed_at,
                "班长·陈序",
                "我在呢我在呢，胶囊页面没崩，放心写！",
              )
            }
            Group => {
              let next_cnt = w.poke_group + 1
              nw = { ..nw, poke_group: next_cnt, }
              push_msg(
                msgs,
                next_id,
                Group,
                rec.completed_at,
                "死党·赵小胖",
                "谁在群里疯狂戳人刷屏啊哈哈哈！",
              )
            }
          }
          {
            world: { ..nw, messages: msgs, next_msg_id: next_id.val, },
            summary: "抖动了「" + contact_name(target) + "」的窗口",
          }
        }
        UseMemory(secret, target) => {
          let claim = "我掐指一算，知道个秘密：" +
            secret_label(secret) +
            "！"
          push_msg(msgs, next_id, target, rec.started_at, "我", claim)
          match (secret, target) {
            (BestFriendConfess, Teacher) =>
              if w.public_wall_open ||
                w.bf_confession_revealed ||
                w.capsule_status == Expired ||
                rec.completed_at >= deadline_seal_at {
                nw = { ..nw, bf_exposed_to_teacher: true, }
                let reply = if w.public_wall_open || w.bf_confession_revealed {
                  "刚才公开墙上全班都已经看完了，现在拿十四年前的八卦打小报告可太晚啦。"
                } else {
                  "23:59 封存截止已经过了，赵小胖想改胶囊也改不了喽。"
                }
                push_msg(
                  msgs,
                  next_id,
                  Teacher,
                  rec.completed_at,
                  "班主任·王老师",
                  reply,
                )
              } else {
                nw = {
                  ..nw,
                  bf_exposed_to_teacher: true,
                  bf_confession_cancelled: true,
                }
                push_msg(
                  msgs,
                  next_id,
                  Teacher,
                  rec.completed_at,
                  "班主任·王老师",
                  "……竟然有这种事？谢谢你提前反映，我这就联系赵小胖家长提醒他安心学习。",
                )
                push_msg(
                  msgs,
                  next_id,
                  BestFriend,
                  rec.completed_at,
                  "死党·赵小胖",
                  "哥们你怎么把我要表白的事直接捅给老王了？！完了，我爸把网线拔了！！",
                )
              }
            (BestFriendConfess, Group) =>
              if w.public_wall_open ||
                w.bf_confession_revealed ||
                w.capsule_status == Expired ||
                rec.completed_at >= deadline_seal_at {
                nw = {
                  ..nw,
                  bf_exposed_to_group: true,
                  prophet_shows_in_group: w.prophet_shows_in_group + 1,
                }
                let reply = if w.public_wall_open || w.bf_confession_revealed {
                  "公开墙刚放完你就马后炮掐指一算？你这半仙延迟十四年啊！"
                } else {
                  "你现在说也晚了，23:59 胶囊早就封死改不了啦！！"
                }
                push_msg(
                  msgs,
                  next_id,
                  Group,
                  rec.completed_at,
                  "死党·赵小胖",
                  reply,
                )
              } else {
                nw = {
                  ..nw,
                  bf_exposed_to_group: true,
                  bf_confession_cancelled: true,
                  prophet_shows_in_group: w.prophet_shows_in_group + 1,
                }
                push_msg(
                  msgs,
                  next_id,
                  Group,
                  rec.completed_at,
                  "死党·赵小胖",
                  "卧槽你怎么在群里当场把我底裤掀了？！表白彻底黄了！！",
                )
              }
            (DeskMateFruit, DeskMate) => {
              let reply = if !w.asked_dm_in_this_timeline {
                "等等！！我今天根本还没跟你说过呀，你怎么会一口猜中我最爱吃芒果干的？！你会读心术吗？！"
              } else {
                "切，那是我刚才亲口告诉你的，装什么半仙呀～"
              }
              push_msg(
                msgs,
                next_id,
                DeskMate,
                rec.completed_at,
                "同桌·林小雨",
                reply,
              )
            }
            (MonitorDream, Monitor) =>
              push_msg(
                msgs,
                next_id,
                Monitor,
                rec.completed_at,
                "班长·陈序",
                "……你怎么知道我想当主治医师的？我还没往胶囊里提交呢，你小子真神了！",
              )
            (TeacherWarmth, Teacher) => {
              nw = { ..nw, teacher_touched: true, }
              push_msg(
                msgs,
                next_id,
                Teacher,
                rec.completed_at,
                "班主任·王老师",
                "（沉默了十秒）……这孩子，少在网上学些神神叨叨的。话虽如此，带你们这届确实挺开心，好好过暑假吧。",
              )
            }
            (_, Group) => {
              nw = {
                ..nw,
                prophet_shows_in_group: w.prophet_shows_in_group + 1,
              }
              push_msg(
                msgs,
                next_id,
                Group,
                rec.completed_at,
                "同桌·林小雨",
                "卧槽怎么全被你说中了？！你今天是不是偷看了大家电脑屏幕？！",
              )
            }
            (_, _) =>
              push_msg(
                msgs,
                next_id,
                target,
                rec.completed_at,
                contact_name(target),
                "真的假的？听着还挺像那么回事的哈哈！",
              )
          }
          {
            world: { ..nw, messages: msgs, next_msg_id: next_id.val, },
            summary: "向「" +
            contact_name(target) +
            "」亮出记忆情报：" +
            secret_label(secret),
          }
        }
        WriteCapsule(text, secrets) => {
          let label_extra = if secrets.is_empty() {
            ""
          } else {
            "（并附带 " +
            secrets.length().to_string() +
            " 条未来预言）"
          }
          {
            world: {
              ..nw,
              player_capsule_text: text,
              player_embedded_secrets: clone_secrets(secrets),
            },
            summary: "编辑时间胶囊草稿" + label_extra,
          }
        }
        SealCapsule =>
          {
            world: {
              ..nw,
              capsule_status: Sealed,
              sealed_after_asking_dm: w.asked_dm_in_this_timeline,
            },
            summary: "封存了自己的时间胶囊",
          }
        StartColaBet => {
          push_msg(
            msgs,
            next_id,
            DeskMate,
            rec.started_at,
            "我",
            "打赌一瓶冰可乐！我封存好的胶囊里，绝对写着你最爱吃的水果！",
          )
          push_msg(
            msgs,
            next_id,
            DeskMate,
            rec.completed_at,
            "同桌·林小雨",
            "成交！2026 年 7 月 28 日 14:30 解封见分晓，不许反悔！",
          )
          {
            world: {
              ..nw,
              bet_placed: true,
              messages: msgs,
              next_msg_id: next_id.val,
            },
            summary: "与同桌立下「一瓶冰可乐」赌约",
          }
        }
        SleepMinutes(m) =>
          {
            world: nw,
            summary: "吹着风扇摸鱼度过了 " + m.to_string() + " 分钟",
          }
        SleepDays(d) =>
          { world: nw, summary: "睡过去了 " + d.to_string() + " 天", }
      }
    },
    collect_live_memories: fn(_w, rec) {
      match rec.payload {
        Talk(DeskMate, ProbeSecret) => [KnownSecret(DeskMateFruit)]
        Talk(BestFriend, ProbeSecret) => [KnownSecret(BestFriendConfess)]
        Talk(Monitor, ProbeSecret) => [KnownSecret(MonitorDream)]
        _ => []
      }
    },
    observe_world: fn(w, now, obs) {
      match obs {
        ReadDesktopMemo => {
          let lines = synthesize_desktop_memo(w, now, 0)
          Ok({
            summary: "翻看了电脑桌面当前世界便条（Layer 1 共 " +
            lines.length().to_string() +
            " 条，不含跨回溯穿越次数提示），时间未推进",
            fact_id: "memo:" +
            now.date().format() +
            ":" +
            lines.length().to_string(),
            memories: [],
          })
        }
        InspectPublicCapsule(owner) =>
          if !w.public_wall_open {
            Err("时间胶囊公开墙将在 2026-07-28 14:30 准时解封")
          } else {
            let text = public_capsule_card_text(w, owner)
            let mems : Array[SandboxMemory] = match owner {
              DeskMate => {
                let arr : Array[SandboxMemory] = [
                  KnownSecret(DeskMateFruit),
                  SawPublicCapsule(DeskMate, text),
                ]
                if w.bet_placed {
                  arr.push(SawColaOutcome(w.cola_debt))
                }
                arr
              }
              BestFriend =>
                if w.bf_confession_cancelled {
                  [SawPublicCapsule(BestFriend, text)]
                } else {
                  [
                    KnownSecret(BestFriendConfess),
                    SawPublicCapsule(BestFriend, text),
                  ]
                }
              Monitor =>
                [KnownSecret(MonitorDream), SawPublicCapsule(Monitor, text)]
              Teacher =>
                [KnownSecret(TeacherWarmth), SawPublicCapsule(Teacher, text)]
              Group => {
                let tag = compute_timeline_tag(w)
                [SawPublicCapsule(Group, text), WitnessedTimelineTag(tag)]
              }
            }
            let tag = compute_timeline_tag(w)
            Ok({
              summary: "翻看 2026 公开墙【" +
              contact_name(owner) +
              "】：" +
              text,
              fact_id: "wall:" + contact_name(owner) + ":" + tag,
              memories: mems,
            })
          }
      }
    },
    can_arrive: fn(_w, _t) { Ok(()) },
  }
}

///|
/// Deep-clone `SandboxAction` so `WriteCapsule`'s `Array[SecretKind]` never aliases across engine boundaries.
pub fn clone_sandbox_action(a : SandboxAction) -> SandboxAction {
  match a {
    WriteCapsule(text, secrets) => WriteCapsule(text, clone_secrets(secrets))
    other => other
  }
}

///|
/// Deep-clone `SandboxWorld` with complete isolation of nested arrays for Frontier & Checkpoints.
pub fn clone_sandbox_world(w : SandboxWorld) -> SandboxWorld {
  {
    ..w,
    player_embedded_secrets: clone_secrets(w.player_embedded_secrets),
    messages: clone_messages(w.messages),
  }
}

///|
/// Heuristic memory-weight estimator for `AccelerationOptions.memory_budget`.
pub fn estimate_sandbox_world_units(w : SandboxWorld) -> Int64 {
  1L +
  w.messages.length().to_int64() +
  w.player_embedded_secrets.length().to_int64()
}

///|
/// Start a new accelerated high-freedom Class Sandbox session using `v0.3.0` static events.
pub fn start_sandbox_session(
  config~ : SandboxConfig = SandboxConfig::default(),
  enable_accel~ : Bool = true,
) -> @engine.TimelineEngine[
  SandboxWorld,
  SandboxAction,
  SandboxEvent,
  SandboxMemory,
  SandboxObservation,
] {
  let eng = @engine.TimelineEngine::start(
    sandbox_story_rules(config~),
    static_events=sandbox_static_events(),
    clone_action=Some(clone_sandbox_action),
    memory_key=Some(sb_memory_dedup_key),
  )
  if enable_accel {
    eng.enable_acceleration(
      @engine.AccelerationOptions::new(
        clone_sandbox_world,
        checkpoint_interval=16,
        max_checkpoints=24,
        estimate_world_size=Some(estimate_sandbox_world_units),
        memory_budget=Some(65536L),
      ),
    )
  }
  eng
}
