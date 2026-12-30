# JSON 存读档

从 v0.5.1 起，导入 `linbei566/timeline_engine/save_json` 即可把 `SaveData[A, M]` 转成 JSON 字符串。游戏只需给行动 `A` 和记忆 `M` 提供转换方式。引擎会根据行动和日程重建世界，地图、回调、缓存和跨档攻略都不写进存档。

## 跑一次完整存读档

在 MoonBit 项目里执行 `moon add linbei566/timeline_engine@0.6.0`。把以下导入放进测试包的 `moon.pkg`。

```moonbit
import {
  "linbei566/timeline_engine" @engine,
  "linbei566/timeline_engine/save_json" @saves,
  "linbei566/timeline_engine/examples/greenhouse" @gh,
} for "test"
```

将下面的代码保存为同目录的 `save_test.mbt`，运行 `moon test save_test.mbt --target js`。示例只保留一段字符串，模拟关掉游戏后从存档重新开始。

```moonbit
///|
test "从枯萎的温室读档，回到第一天开阀" {
  let game = @gh.start_greenhouse_session()
  ignore(game.advance_minutes(52 * 60).unwrap())
  ignore(game.observe(InspectPlant).unwrap())
  let raw = @saves.encode(game.save()).unwrap()

  let saved : @engine.SaveData[@gh.GreenhouseAction, @gh.GreenhouseMemory] =
    @saves.decode(raw).unwrap()
  let loaded = @engine.TimelineEngine::load(
    @gh.greenhouse_story_rules(),
    saved,
    static_events=@gh.greenhouse_static_events(),
  ).unwrap()
  assert_eq(loaded.view(), game.view())

  ignore(loaded.jump_to_ymd(2026, 4, 1).unwrap())
  assert_eq(loaded.clock_status().history_epoch, 1)
  let resumed = @engine.TimelineEngine::load(
    @gh.greenhouse_story_rules(),
    loaded.save(),
    static_events=@gh.greenhouse_static_events(),
  ).unwrap()
  assert_eq(resumed.view(), loaded.view())
  assert_eq(resumed.clock_status().history_epoch, 0)
  ignore(loaded.act(OpenValve).unwrap())
  ignore(loaded.jump_to_ymd(2026, 4, 3).unwrap())
  assert_eq(loaded.world_snapshot().plant, Thriving)
  assert_eq(loaded.memories_snapshot(), [SawPlantOutcome(Wilted)])
}
```

示例中的 `unwrap()` 用于测试断言。实际接入时处理 `Err(EngineError)`，读档和回放都成功后再替换当前会话。文件、浏览器存储或云端的读写由应用决定。

**读档会新建会话。** `history_epoch` 是当前会话内的历史修订号。上例回拨一次后它变为 1，保存再读入时会从 0 开始。比较恢复结果可检查 `view()`、记忆和行动记录。若界面用 `actions_since` 增量刷新，读档后先重新读取完整行动列表，再用新会话的修订号和序号跟踪后续变化。

## 自定义格式

- 新项目可以给行动和记忆类型加 `#derive(Eq, ToJson, FromJson)`，嵌套类型也需能转换。温室的[行动与记忆](../examples/greenhouse/greenhouse.mbt)就是例子。整数 ID 超过 JavaScript 的安全范围时可使用 MoonBit 的 `Int64`，其标准 JSON 表示为十进制字符串。
- 旧项目可以调用 `encode_with(data, encode_action=..., encode_memory=...)`，两个回调分别把行动和记忆转成 `Json`。用 `decode_with(raw, decode_action=..., decode_memory=...)` 提供逆向转换，回调返回 `Result[T, @engine.EngineError]`。引擎原样返回回调报告的错误。不要让回调修改游戏状态。
- 旧的[时间胶囊](../examples/time_capsule/save_codec.mbt)与[班级沙盒](../examples/class_sandbox/save_codec.mbt)保留已有的业务字段、载荷标签和迁移规则。仍请用各自的加载入口处理这些示例的旧档。改用自动派生时，应用已有的 JSON 标签可能和默认表示不同。自定义格式见[回归用例](../save_json/roundtrip_test.mbt)。

## 校验分两步

1. `decode` 检查 v2 外层格式、必需字段、时间戳、策略、跳转计数和载荷类型。重复对象键、非法 UTF-16 和超过 128 层的嵌套均被拒绝。四个转换函数均接受可选的 `limits`。默认上限为 2,000,000 个 UTF-16 代码单元、4,096 条行动和 4,096 条记忆，可使用 `{ ..@saves.Limits::default(), max_actions: 8192 }` 调整。读写两端应使用相同的限制。
2. `TimelineEngine::load` 使用宿主提供的故事规则、日程和时间选项，检查版本与配额绑定、记忆重复、历史顺序和行动前提，再重放得到当前世界。请重新传入原有的 `static_events`、`recurring_rules`、`minute_jumps` 和 `max_time` 等配置。改变游戏规则或载荷含义时应调整 `rules_version` 并提供迁移。

计数上限在载荷回调前检查。解码先检查输入长度，编码在序列化后检查最终长度。这些上限不代表整个过程的峰值内存上界。格式检查也不能证明任意手改的游戏经历真实可达。

## 兼容性验证

在源码根目录执行前两条命令。跨版本检查还需要本地 Git 仓库、对应版本标签和 tar。

```sh
moon test save_json examples/greenhouse examples/time_capsule examples/class_sandbox --target js --release
node scripts/check-archive.mjs
node scripts/check-save-compat.mjs
node scripts/check-save-compat.mjs v0.5.1
node scripts/check-save-compat.mjs v0.5.2
```

[跨版本脚本](../scripts/check-save-compat.mjs)将 v0.5.0、v0.5.1、v0.5.2 分别与当前源码的网页桥接进行对照。每轮在两个版本里执行相同的行动，比较原始存档字符串，再交换存档继续游戏，并与未中断的会话核对。覆盖两个示例的中文、表情、回拨、记忆和剩余秒数。新项目的自定义载荷仍需自行验证。
