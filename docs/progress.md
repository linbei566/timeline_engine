# 暂停推演，换一个进程继续

在仓库根目录运行 `node scripts/check-progress.mjs`。第一个进程读取路牌，记下近路，同时另一条路线仍在赶往码头。第二个进程从文件恢复，把总预算从 4 次提高到 8 次，继续推演到所有人抵达。脚本分别让 JS 写、Wasm GC 读，再交换方向，并把完整的树和[剧情报告](verification-report.md)与一次跑完的结果比较。

脚本打印的 `_build/story-check-*/` 目录中有四个文件。

| 文件 | 可以看到什么 |
|---|---|
| `pause-js.json`、`pause-wasm-gc.json` | 第 3 次尝试后的树、待选路线、在途分支和历史锚点 |
| `tree.json` | 共 6 个节点、5 次尝试。父编号和进入操作可以还原每条路径 |
| `report.json` | 三种结局的可达性、两次错过开船时间的首条证据和总数 |

[MoonBit 示例](../cmd/story_check/main.mbt)只负责生成、读取文本和求解。[Node 脚本](../scripts/check-progress.mjs)负责文件读写。示例的两个进程通过环境变量传递几 KB 的文件内容。实际项目应直接从自己的存储层读写 JSON，大文件不要放进环境变量。

## 保存和重启

`sim.checkpoint(profile)` 返回独立的 `Progress`。只需在内存中保存时，可以直接使用这个值。需要文本时，再导入 `"linbei566/timeline_engine/simulation_json" @wire`。推演存档格式当前为 v1，里面各条活跃时间线仍用原来的[游戏存档 v2](save-json.md)。

下面沿用末班船的 `begin`、`rules`、`decide`、`profile` 和 `Archive`，导入写法见 [moon.pkg](../cmd/story_check/moon.pkg)。示例为简洁使用 `unwrap`，实际读取时应处理 `Err` 并保留旧文件。

```moonbit
let sim = begin(4)
ignore(sim.step().unwrap())
ignore(sim.step().unwrap())
let text = @wire.encode(sim.checkpoint(profile).unwrap()).unwrap()

// 把 text 写入文件。可以在另一进程中读出，再执行以下操作。
let p : Archive = @wire.decode(text).unwrap()
let next = @sim.resume_informed(
  p, save => @engine.TimelineEngine::load(rules(), save),
  decide, profile~, max_steps=8,
).unwrap()
assert_eq(next.in_flight(), 1)
assert_eq(next.run().unwrap().attempted, 5)
```

| 推演入口 | 存档类型 | 恢复函数 |
|---|---|---|
| `start` | `Progress[W,A,A,M]` | `resume_search` |
| `start_informed` | `Progress[Knowledge[W,M], Move[A,O], A, M]` | `resume_informed` |

**在 `step()` 返回、搜索仍为 `Running` 时存盘。** 这时可以增加总尝试次数和深度。两项都用绝对值，不能调小。旧的硬限制语义不变。已经被截掉的选择无法补回，出现 `Cut` 后无法再增加深度，步数已用尽且有截断时也不能再加步数。若一次展开可能耗尽预算，在展开前存一份进度。已完成的 `Exhausted`、`StepLimit` 和 `DepthLimit` 仍可导出，恢复后可查树、查排名、生成报告，不能追加工作。`Failed` 会返回原错误。

## 宿主负责的约定

1. 选定非空的 `profile`，例如 `last-ferry/1`。更改故事规则、选项、合并键、评分方式、载荷格式或时间限制时同步修改它。读档时传入程序期望的版本，不能照抄文件中的值。
2. `load` 对每份游戏存档创建独立会话。使用对应版本的规则、事件表、跳转策略和拷贝函数。需要加速时可以给每个新会话重新启用。把原来的 `decide`、`state_key`、`ranking` 和深拷贝设置传给恢复入口。即使只恢复后查看报告，也要用启动时的 [`clones` 设置](informed.md#启动和恢复共用一份拷贝设置)。宿主回调及缓存不写入文件。
3. 默认编解码要求四种载荷都有 `ToJson` 和 `FromJson`。自定义格式使用 `encode_with`、`decode_with`，分别指定 view（节点视图）、move（Act 内部值）、action（活跃行动）、memory（角色记忆）的转换函数。观察属于 move。自定义 `decode_view` 解析出世界和记忆后，可直接返回 `Ok(@sim.Knowledge::new(world, memories))`。顶层可选字段 `last_rejection`、`seen`、`ranking` 无值时必须省略对应的键，显式写入 `null` 会导致解码失败。节点的 `view` 必须是数组。`"view": []` 表示未保留快照，`"view": [null]` 表示保留了值为 `null` 的快照。
4. 仅从可信来源恢复。文本解码限制总长度（默认 134,217,728 个 UTF-16 码元，参数 `max_chars`），外层与嵌套的游戏存档分别限制 128 层。恢复时检查版本、父子关系、时钟、预算、去重索引、待处理分支、锚点和排名等结构。检查无法证明自定义世界、评分、合并键或宿主回调的业务含义正确。对外分享请先检查存档中的世界和记忆内容。

### 截断和在途分支的检查

- 按时间推演时，在途分支不能比父节点少记忆，跳转次数和活跃行动数各自只能不变或增加一次。一条操作可以增加多条记忆。恢复时会在加载分支前检查这些计数。
- 在 `Every(k)` 下，位于锚点深度的父节点若已产生子节点或在途操作，即使途中被截断，也必须保留对应锚点。尚未尝试的截断节点可以没有锚点。
- `max_chars` 是整份推演文档的字符上限。嵌套会话耗尽剩余字符时，编码器返回文档过大的错误。

## 恢复成本

恢复会加载待展开分支、在途操作和历史锚点的引擎存档，按已保存的序号重建抵达顺序。它不会对旧节点重新调用决策、合并键或评分函数。引擎加载单条存档仍需校验并回放其活跃行动，之后读取紧凑历史也可能回放路径。调用 `checkpoint` 不会消费队列或推进时间。

`Full` 导出每个节点的视图，`PathsOnly` 主要导出操作和一份起点存档，`Every(k)` 还导出稀疏锚点。每个待处理分支或锚点都带独立的活跃行动和记忆前缀。长路径、宽前沿和频繁锚点可能产生大文件。JSON 编解码会在内存里构造整份文档，长度上限不等于内存上限。

[恢复顺序及隔离测试](../simulation/progress_test.mbt) · [预算边界及损坏存档测试](../simulation/restore_test.mbt) · [编解码测试](../simulation_json/progress_test.mbt)
