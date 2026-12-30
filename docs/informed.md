# 让角色带着记忆回到过去

从仓库根目录运行 `moon run cmd/capsule --target js --release`。这是[班级时间胶囊](../cmd/capsule/main.mbt)的七步推演。网页和 CLI 共用[同一段求解逻辑](../internal/capsule/story.mbt)，使用现有的[校园规则](../examples/class_sandbox/class_sandbox.mbt)。本页接口处于源码预览阶段，尚未包含在 Mooncakes v0.5.2 中。

角色在 2026 年 7 月 29 日读到同桌的公开胶囊，记住她最爱吃芒果干。按日期跳转会保留出发时的 14:00，若选 7 月 28 日，距当天 14:30 公开还差半小时。回到 2012 年，教室和钟表都和出发时一样，角色却多了一条记忆。现在可以写下答案、封存、打赌，再去未来看谁请谁喝冰可乐。拿输掉赌约的路径调用 [`minimum_rewrite`](rewrite.md)，锁定其中六步，就能验证只改第四步能不能赢。

## 让温室里的角色自己决定何时开阀

把下面的导入写到测试包的 `moon.pkg`。本地使用源码的方式见 [moon.work 接入](guide.md#用本地-zip-接入)。

```moonbit
import {
  "linbei566/timeline_engine" @engine,
  "linbei566/timeline_engine/simulation" @sim,
  "linbei566/timeline_engine/examples/greenhouse" @gh,
} for "test"
```

把测试保存为 `memory_test.mbt`。第一次经过温室时，角色还不知道植物会枯萎。第二次经过同一时刻时，他才决定开阀。

```moonbit
///|
test "discover wilt, rewind, then water" {
  let source = @gh.start_greenhouse_session()
  let clones = @sim.CloneHooks::new(world=@gh.clone_greenhouse_world)
  let decide = fn(
    clock : @engine.ClockStatus,
    k : @sim.Knowledge[@gh.GreenhouseWorld, @gh.GreenhouseMemory],
  ) -> @sim.Decision[@sim.Move[@gh.GreenhouseAction, @gh.GreenhouseObservation]] {
    match (k.world.plant, k.memories) {
      (Thriving, _) => Terminal("存活")
      (Wilted, []) => Options([Act(Observe(InspectPlant))])
      (Wilted, _) => Options([JumpToDate(clock.origin.date())])
      (Seedling, [SawPlantOutcome(Wilted)]) if !k.world.valve_open =>
        Options([Act(Do(OpenValve))])
      _ => Options([WaitMinutes(72 * 60)])
    }
  }
  let first = @sim.start_informed(
    source, decide, history=Every(2), max_depth=5, max_steps=5, clones~,
  ).unwrap()
  ignore(first.step().unwrap())
  ignore(first.step().unwrap())
  let progress = first.checkpoint("greenhouse/1").unwrap()
  let sim = @sim.resume_informed(
    progress,
    data => @engine.TimelineEngine::load(
      @gh.greenhouse_story_rules(), data, static_events=@gh.greenhouse_static_events(),
    ),
    decide, profile="greenhouse/1", clones~,
  ).unwrap()
  assert_eq(sim.run().unwrap().status, Exhausted)
  let id = sim.terminal_ids()[0]
  let replay = @sim.try_informed(source, sim.path(id).unwrap(), clones~).unwrap()
  assert_eq(replay.world_snapshot().plant, Thriving)
  assert_eq(replay.memories_snapshot(), [SawPlantOutcome(Wilted)])
  assert_eq(source.memories_snapshot(), [])
}
```

## 启动和恢复共用一份拷贝设置

上例中只有世界包含可变数组。启动、恢复和回放都用同一个 `clones`。如果动作、记忆和观察也包含可变数据，可用 `@sim.CloneHooks::new(world=copy_world, action=copy_action, memory=copy_memory, observation=copy_observation)` 一次配齐。每个函数只接收一个值，返回它的独立副本。不可变的类型可以省略。

- `start` 和 `resume_search` 使用世界和动作两项。`start_informed` 和 `resume_informed` 使用四项。`try_informed` 和 `minimum_rewrite` 可以接收同一份设置，用于复制操作中的动作和观察。
- 旧的单项参数仍可用。显式传入的 `clone_*` 只覆盖对应项，包括显式传入 `None`。若要继承整套设置，只传 `clones=hooks`。即使恢复后只调用 `verify`，也要传入它，防止某条检查改动下一条检查看到的数组。
- 初始化和加载底层引擎时，仍须按原契约配置拷贝函数。可以复用 `clone_action=hooks.action` 和 `clone_memory=hooks.memory`。事件拷贝与加速选项单独设置。回调不会保存在文件里，跨进程恢复时须在新进程重新提供。
- 外部程序可以直接用 `@sim.Knowledge::new(world, memories)` 构造测试输入或自定义解码结果。它复制记忆数组的外层。世界或单条记忆含共享可变对象时，传入 `clone_world=hooks.world, clone_memory=hooks.memory` 进行深拷贝。

## 哪些数据参与推演

- 普通 `start` 保留原有的 `PlanStep[A]`，也无需复制角色记忆。`start_informed` 返回 `InformedSimulation[W,A,E,M,O]`。两个入口共用 `Traversal`，都支持[逐层推演](simulation.md)、[按抵达时间推演、排名与历史回放](routes.md)。
- 新入口使用 `PlanStep[Move[A,O]]`。用 `Act(Do(a))` 行动，用 `Act(Observe(o))` 观察，等待和跳转的写法不变。观察调用引擎的 `observe`，不消耗游戏时间，不增加行动记录。观察成功占一个深度，尝试一次就消耗一步预算，拒绝时也计费。需要回拨的搜索用 `ByDepth`。`ByTime` 允许同一时间的观察，拒绝向过去抵达。
- `decide` 和 `state_key` 接收时钟与 `Knowledge`。节点 `n.world` 是同一种快照，透过 `n.world.world` 和 `n.world.memories` 读取世界和记忆。评分器也能读取这些值。观察产生的摘要仅用于显示，影响后续决策的事实应由规则写入角色记忆。跨存档攻略由宿主保管。
- **合并要考虑角色知道什么。** 两个角色都只有一条记忆，其中一个知道答案，另一个只知道时间。若只按记忆条数合并，就可能丢掉获胜路线。默认不合并。自定义键要能证明等价或满足当前搜索的支配条件。重复观察没有新增记忆时，可以在决策里停止继续观察。
- 紧凑历史重放时会再次执行引擎规则，要求它们确定且无外部副作用。
- `try_informed` 在一条独立分支上重放整个操作序列。观察、等待和已撤销的操作不能从活跃行动列表里完整还原，应保存 `path(id)` 或 `best().steps` 返回的原序列和对应起点。
