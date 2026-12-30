///|
#derive(Eq, Debug)
pub(all) enum Mode {
  Plain
  Key
  Timed
}

///|
/// The same seed and dimensions give all three modes the same passage graph.
/// Cells are row-major. The last cell is a destination, never a shortcut.
pub struct Maze {
  width : Int32
  height : Int32
  seed : Int32
  mode : Mode
  key_cell : Int32
  deadline : Int32
  priv edges : Array[Int32]
}

///|
/// Snapshot for drawing. Open sides are N=1, E=2, S=4, W=8.
pub fn Maze::openings(self : Maze) -> Array[Int32] {
  self.edges.copy()
}

///|
fn neighbor(cell : Int32, d : Int32, width : Int32) -> Int32 {
  match d {
    0 => cell - width
    1 => cell + 1
    2 => cell + width
    _ => cell - 1
  }
}

///|
fn connect(edges : Array[Int32], a : Int32, d : Int32, w : Int32) -> Unit {
  let b = neighbor(a, d, w)
  edges[a] = edges[a] | (1 << d)
  edges[b] = edges[b] | (1 << ((d + 2) % 4))
}

///|
/// Split the final approach with a short, irregular staircase. Each successive
/// diagonal grows one of the two sides by one cell, so every cell on either
/// side has an outward neighbor. The two routes cannot differ by just one turn.
fn available(w : Int32, h : Int32, rng : @random.Rand) -> Array[Int32] {
  let radius = h / 4 + 2
  let split = [0, 1]
  for i = 2; i <= radius; i = i + 1 {
    split.push(split[i - 1] + rng.int(limit=2))
  }
  let goal = w * h - 1
  let side = Array::makei(goal, fn(i) {
    let dx = w - 1 - i % w
    let distance = dx + h - 1 - i / w
    if distance > radius {
      0
    } else if dx < split[distance] {
      1
    } else {
      2
    }
  })
  let allowed = Array::make(w * h, 0)
  for a = 0; a < goal; a = a + 1 {
    for d = 1; d <= 2; d = d + 1 {
      let b = neighbor(a, d, w)
      // Keep one guaranteed dead end at the opposite top corner. This
      // guarantees a possible key detour even after adding random loops.
      if b >= goal || (d == 1 && b % w == 0) || (a == w - 1 && d == 2) {
        continue
      }
      if side[a] == 0 || side[b] == 0 || side[a] == side[b] {
        connect(allowed, a, d, w)
      }
    }
  }
  allowed
}

///|
/// Growing tree. Mixing new tips with random active cells gives both winding
/// corridors and many simultaneous branches. Build the tree without the exit
/// so both entrances remain reachable when the first arrival stops.
fn carve(w : Int32, h : Int32, rng : @random.Rand) -> Array[Int32] {
  let allowed = available(w, h, rng)
  let edges = Array::make(w * h, 0)
  connect(edges, 0, 1, w)
  connect(edges, 0, 2, w)
  connect(edges, 1, 1, w)
  connect(edges, w, 2, w)
  let active = [1, w, 2, 2 * w]
  let choices : Array[Int32] = []
  while !active.is_empty() {
    let n = active.length()
    let idx = if rng.int(limit=100) < 64 { n - 1 } else { rng.int(limit=n) }
    let cell = active[idx]
    choices.clear()
    for d = 0; d < 4; d = d + 1 {
      if (allowed[cell] & (1 << d)) != 0 && edges[neighbor(cell, d, w)] == 0 {
        choices.push(d)
      }
    }
    if choices.is_empty() {
      active[idx] = active[n - 1]
      ignore(active.pop())
    } else {
      let d = choices[rng.int(limit=choices.length())]
      connect(edges, cell, d, w)
      active.push(neighbor(cell, d, w))
    }
  }
  // A few extra links create merges. Leave most dead ends intact, and let
  // the wave spread faster near the start while the viewport is still empty.
  for cell = 0; cell < w * h; cell = cell + 1 {
    for d = 1; d <= 2; d = d + 1 {
      let bit = 1 << d
      if (allowed[cell] & bit) == 0 || (edges[cell] & bit) != 0 {
        continue
      }
      let other = neighbor(cell, d, w)
      let distance = cell % w + cell / w
      let boost = if distance < 24 { 2 * (24 - distance) } else { 0 }
      let chance = if edges[cell].popcnt() == 1 || edges[other].popcnt() == 1 {
        4
      } else {
        13
      }
      if rng.int(limit=100) < chance + boost {
        connect(edges, cell, d, w)
      }
    }
  }
  connect(edges, w * h - 1, 0, w)
  connect(edges, w * h - 1, 3, w)
  edges
}

///|
/// Geometry only, for positioning the key and calibrating the default deadline.
/// The actual wave, arrival times and outcomes come from live engine actions.
fn distances(edges : Array[Int32], w : Int32, source : Int32) -> Array[Int32] {
  let dist = Array::make(edges.length(), -1)
  let queue = [source]
  dist[source] = 0
  for head = 0; head < queue.length(); head = head + 1 {
    let a = queue[head]
    if a == edges.length() - 1 && a != source {
      continue
    }
    for d = 0; d < 4; d = d + 1 {
      if (edges[a] & (1 << d)) == 0 {
        continue
      }
      let b = neighbor(a, d, w)
      if dist[b] < 0 {
        dist[b] = dist[a] + 1
        queue.push(b)
      }
    }
  }
  dist
}

///|
/// Pick a dead end near halfway through the wave, with a noticeable detour.
/// Removing that leaf leaves both locked approaches reachable without a key.
fn place_key(edges : Array[Int32], w : Int32, start : Array[Int32]) -> Int32 {
  let exit = edges.length() - 1
  let finish = distances(edges, w, exit)
  let shortest = start[exit]
  let mut best = -1
  let mut score = 0
  for i = 1; i < exit; i = i + 1 {
    let extra = start[i] + finish[i] - shortest
    if edges[i].popcnt() != 1 || extra <= 0 {
      continue
    }
    let value = (extra - shortest / 3).abs() + (start[i] - shortest / 2).abs()
    if best < 0 || value < score {
      best = i
      score = value
    }
  }
  best
}

///|
/// `generate(size, seed, mode, deadline~)` takes the size first, then the seed.
/// Sizes 0, 1 and 2 select 41 × 25, 65 × 39 and 101 × 61 cells respectively.
/// Pass a seed in 1..999999 and a mode of Plain, Key or Timed.
/// The optional deadline is in minutes (0..30000). In Timed mode, omitting
/// it or passing zero closes the gate one minute after the earliest arrival.
/// For example, `generate(1, 2130, Timed, deadline=119)` uses the large map.
/// Invalid input returns None.
pub fn generate(
  size : Int32,
  seed : Int32,
  mode : Mode,
  deadline~ : Int32 = 0,
) -> Maze? {
  if seed < 1 || seed > 999999 || deadline < 0 || deadline > 30000 {
    return None
  }
  let (width, height) = match size {
    0 => (41, 25)
    1 => (65, 39)
    2 => (101, 61)
    _ => return None
  }
  let rng = @random.Rand::pcg(seed.to_uint64(), width.to_uint64())
  let edges = carve(width, height, rng)
  let (key_cell, cutoff) = match mode {
    Plain => (-1, 0)
    Key => {
      let key = place_key(edges, width, distances(edges, width, 0))
      if key < 0 {
        return None
      }
      (key, 0)
    }
    Timed if deadline > 0 => (-1, deadline)
    Timed => (-1, distances(edges, width, 0)[edges.length() - 1] + 1)
  }
  Some({ width, height, seed, mode, key_cell, deadline: cutoff, edges, })
}
