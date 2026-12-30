# Independent simulation checks

These two executable packages adapt tests written by DeepSeek for separate
reviews of the engine. They import the public engine and simulation APIs.
Neither package is a dependency of the library or browser bridge.

From a checkout or an extracted source archive, run the following with Node.js
and the MoonBit toolchain on your path.

```sh
node scripts/check-review.mjs
```

The runner builds each suite in release mode for JS and Wasm GC in a fresh
temporary directory. It compares every output line across backends and against
the expected records, then prints each suite's counters once. A missing line,
a changed count or a failed assertion causes a nonzero exit. The totals are
per backend. Running both backends repeats the same cases.

- **R1** enumerates legal alternatives for short transcripts and compares the
  best rewrite with the search result. It also checks budget boundaries,
  replay, history retention and ranking. A deliberately incomplete state key
  demonstrates how merging different memories can lose a valid branch.
- **R2** computes reachability by transitive closure on small graphs, compares
  closed loops and replays their witnesses. It compares paused and restored
  searches with uninterrupted runs, including tied arrivals and rewinds, and
  checks rejection of malformed checkpoints. Cumulative node counts include
  the same nodes at successive pause positions.

The enumerator uses the engine to replay each candidate. The checks exercise
the search and reporting logic under these fixtures. They do not establish
that a game's state key preserves every future choice.
