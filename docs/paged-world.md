# 大型可变世界的分页快照

如果地图有几十万个格子，每次行动只修改相邻几格，可以用 [`PagedArray[T]`](../paged_array.mbt) 保存地图。在 `clone_world_deep` 中调用 `copy()` 即可创建独立的地图快照。多个快照最初共用同一张页表，首次写入时才复制页表和涉及的数据页。原有世界类型、加速选项和存档格式都可以继续使用。

## 接入

在导入 `"linbei566/timeline_engine"` 的包中，可以这样组织世界和克隆函数。

```moonbit nocheck
#derive(Eq, Debug)
struct World {
  tiles : @timeline_engine.PagedArray[Int32]
  inventory : Array[String]
}

fn initial_world() -> World {
  {
    tiles: @timeline_engine.PagedArray::makei(512 * 512, _ => 0, page_size=256),
    inventory: [],
  }
}

fn clone_world_deep(w : World) -> World {
  { tiles: w.tiles.copy(), inventory: w.inventory.copy(), }
}
```

在规则中传入 `initial_world`，启动或读档后调用 `game.enable_acceleration(@timeline_engine.AccelerationOptions::new(clone_world_deep))`。如果整个世界就是一张地图，克隆函数可以直接写成 `w => w.copy()`。普通赋值 `let b = a` 会让两个变量指向同一张可变地图。世界的其他可变字段仍须各自深拷贝，动作、事件和记忆的克隆约定保持不变。完整规则参见[引擎集成测试](../paged_array_test.mbt)。

- 长度固定，可以为零。`makei` 按索引顺序初始化，页大小默认为 256。负长度或非正页大小会触发 panic。
- `tiles.length()` 返回格子数。`tiles.get(i)` 越界返回 `None`，`tiles[i]`、`tiles.at(i)`、`tiles[i] = value` 和 `tiles.set(i, value)` 越界会触发 panic。
- 默认要求元素及其嵌套字段不可变。若元素含有可变对象，必须传入纯函数 `clone_item=Some(...)`，深拷贝所有可变部分。初始化、写入和读取时都会调用它。对读取结果的修改须写回才会保存。

```moonbit nocheck
let slots = @timeline_engine.PagedArray::makei(
  1024, _ => [0], clone_item=Some(xs => xs.copy()),
)
let snapshot = slots.copy()
let item = slots[7]
item[0] += 1
slots[7] = item
assert_eq(slots[7], [1])
assert_eq(snapshot[7], [0])
```

## 遍历、导出与比较

`tiles.iter()` 和 `for tile in tiles` 按索引顺序读取迭代开始时的快照。迭代期间可以更新原地图，尚未访问的格子仍保留旧值。迭代器仅在取出元素时调用 `clone_item`。`tiles.to_array()` 一次性导出独立的 `Array[T]`，适合传给需要普通数组的接口。

```moonbit nocheck
let tiles = @timeline_engine.PagedArray::makei(3, i => i, page_size=2)
let values = tiles.iter()
tiles[2] = 42
assert_eq(values.to_array(), [0, 1, 2])
assert_eq(tiles.to_array(), [0, 1, 42])
```

元素支持 `Eq` 或 `Debug` 时，包含分页数组的世界可以直接派生相应的 trait。调试输出与普通数组一致。相等比较只看长度和对应元素，忽略分页方式。比较会跳过共享页，因此要求元素与自身相等，包括复合类型在内应排除 `NaN`，克隆函数也须保留元素的值。传给元素的 `Eq` 和 `Debug` 的参数同样会经过配置的 `clone_item`，避免暴露内部可变对象。

## 成本

长度为 N，每页 B 个元素，页数 P = ⌈N / B⌉。末页只分配实际需要的格子。下表按不可变元素计算，使用 `clone_item` 时还要计入对应元素的深拷贝成本。

| 操作 | 时间和额外存储 |
|---|---|
| 初始化 | O(N + P) |
| `copy()`、单格读取、写入独占页 | O(1) |
| `iter()` | 创建快照 O(1)，每取一个元素 O(1)，原数组下次写入需要分离页表 |
| `to_array()`、`Debug` | 遍历并复制 N 个元素，另计元素调试表示的成本 |
| `Eq` | 共用页表或长度不同时 O(1)。同一页大小时最多检查 P 个页引用，只逐个比较未共享页的元素。不同页大小时最多比较 N 个元素 |
| 快照任一方首次写入 | O(P + B)，标记共享页、复制页表并分离目标页 |
| 后续首次写入其他共享页 | 每页 O(B)，再次复制前对独占页的重复写入无需再分离 |

在两次快照之间编辑 D 个不同的共享页，除逐格读写外，最多复制一张页表和 D 页内容。较小的页减少单次分离的数据量，也会拉长页表。全图更新可能复制所有数据页，建议用实际地图和修改分布选择页大小。保留旧快照会延长其页的生命周期。加速器的 `estimate_world_size` 仍按每个检查点独立计费，按逻辑大小估算会重复计算共享数据。行动与记忆的复制时机取决于是否配置克隆钩子，详见[分支复制的实际成本](scheduling.md#分支复制的实际成本)。

## 复现实测

```sh
moon test paged_array_test.mbt paged_array_wbtest.mbt --target js
moon run cmd/bench_pages --target js --release
```

[结构测试](../paged_array_wbtest.mbt)直接比较页表和底层数组的对象身份。262,144 个格子、每页 256 格，复制后读操作共用整张页表。改动第 0、255、262143 格后，写入方只分离了 1 张含 1,024 个引用的页表和 2 个数据页，共 512 格。

[引擎基准](../cmd/bench_pages/main.mbt)对比 `FixedArray[Int32].copy()` 与 `PagedArray[Int32].copy()`。两组均启用加速，在 512 × 512 地图上执行每步耗时 1 游戏分钟的行动，每 8 步创建一个检查点，最多保留 8 个。每轮校验初始快照、最终地图的每个格子、克隆回调次数和检查点数。仅计时执行行动的部分，两种实现交替先后顺序，各预热 2 轮，取后 7 轮总耗时的中位数。

Windows x64，Intel Core i7-14700HX，Node.js v24.16.0，MoonBit JS Release（`moon 0.1.20261218`，`moonc v1.0.0-rc3+59b6157b9`）。两次独立运行的结果如下，单位为毫秒。

| 场景 | 每组克隆次数 | 整表复制，第 1 / 2 次 | 分页复制，第 1 / 2 次 |
|---|---:|---:|---:|
| 64 步，每步改一个新页的前 16 格 | 264 | 285.027 / 279.006 | 1.637 / 1.466 |
| 8 步，每步更新全部 262,144 格 | 33 | 41.853 / 41.040 | 27.408 / 26.152 |

在第一组中，按克隆次数和改动范围计算，整表复制累计复制 69,206,016 个整数槽位。分页方案复制 16,384 个整数槽位和 65,536 个页表引用，还需遍历页表标记共享状态。第二组每步都会分离全部数据页，收益主要来自只读回调和检查点共用快照。实际耗时受后端、垃圾回收、元素类型和访问模式影响，上述数字仅适用于本机这组负载。
