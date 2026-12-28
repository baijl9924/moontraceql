# MoonTraceQL Benchmarks

All measurements below were collected with `moon bench --release` against `bench_test.mbt` on a single host without concurrent workloads.

## Test Environment

- OS / Architecture: Linux `6.1.0-10-amd64` x86_64
- CPU: 8 vCPU (`Intel(R) Xeon(R) CPU E5-2696 v4 @ 2.20GHz`)
- MoonBit Toolchain: `moon 0.1.20261218 (6ec65ea)`, `moonc v1.0.0-rc3+59b6157b9`
- Node.js (JS target): `v22.23.5`
- Version / Schema: `v0.2.0` (includes `preserve_number_repr=true` lossless OTLP `int64` parsing, unified `parse -> lint -> eval` execution, and linear `O(N)` structural joins)

## Reproduce Locally

```bash
moon bench --release --target native --package baijl9924/moontraceql -f bench_test.mbt
moon bench --release --target js --package baijl9924/moontraceql -f bench_test.mbt
```

## Measured Results (Release Mode, Mean +/- Sigma and Min..Max Range)

| Benchmark | Dataset Shape | Native Mean (Range) | JS Mean (Range) |
| :--- | :--- | ---: | ---: |
| OTLP NDJSON parse + iterative Euler-tour index | 5 traces / 21 spans (4 NDJSON lines, lossless int64) | 784.30 us +/- 213.71 us (561.74 us..1.13 ms) | 1.93 ms +/- 606.86 us (1.37 ms..2.87 ms) |
| Structural `>>` descendant query | 10 traces / 1,020 spans (depth 4, 4 error leaves) | 461.72 us +/- 24.99 us (438.61 us..517.34 us) | 1.27 ms +/- 162.56 us (1.05 ms..1.54 ms) |
| Wide structural `>>` (`{name="leaf"} >> {name="leaf"}`) | 1 star tree / 4,097 spans (4,096 leaves, 0 matches) | 1.78 ms +/- 93.08 us (1.64 ms..1.93 ms) | 4.06 ms +/- 634.77 us (3.48 ms..5.73 ms) |
| Snapshot `quantile_over_time(duration, 0.95)` by service | 10 traces / 1,020 spans (4 service groups, unified lint+eval) | 4.28 ms +/- 433.50 us (3.59 ms..4.76 ms) | 9.96 ms +/- 2.72 ms (7.03 ms..15.94 ms) |
| Critical-path bottleneck analysis (`O(k log k)` sweep) | 1 trace / 102 spans (depth 4) | 53.30 us +/- 4.08 us (47.87 us..58.76 us) | 144.98 us +/- 18.19 us (122.73 us..180.32 us) |
| Thompson NFA `(a?){25}a{25}` on `a^25` | 25-char pathological backtracking pattern | 60.58 us +/- 3.85 us (57.13 us..69.15 us) | 78.48 us +/- 9.12 us (69.57 us..104.49 us) |

## Optimization Notes

### Linear `O(N)` Structural Joins (v0.2.0)

Prior to v0.2.0, structural joins (`>>`, `>`, `<<`, `<`, `~` and negated forms) checked candidate `(lhs, rhs)` pairs in nested loops. On a 4,096-leaf star tree running `{ name = "leaf" } >> { name = "leaf" }` (16.7M leaf pairs, empty result), JS evaluation took ~210 ms quadratically.

Replacing pairwise loops with precomputed `dfs_order` Euler sweeps (`compute_has_ancestor` / `compute_has_descendant`), `parent_index` direct lookups (`>` / `<`), and parent-bucket counters (`~`) brought the 4,096-leaf star-tree workload down to `1.78 ms` (Native) and `4.06 ms` (JS) in `moon bench --release`, and `12.29 ms` median end-to-end JSON bridge eval in `scripts/verify_conformance.mjs`.

### Single-Pass Spanset Flattening (Round 2, `18dede0f` -> `de365d6e`)

Profiling `quantile_over_time` on 1,020 spans exposed an `O(N^2 log N)` pairwise spanset merge loop in `engine/eval.mbt` and redundant `SelectedRow` projection on terminal metrics queries. Replacing pairwise merges with `flatten_spansets` and skipping row projection reduced `quantile_over_time` latency by ~3.1x on Native and ~3.4x to 4.7x on JS (verified independently on both Linux Xeon and Windows Ryzen hosts). Note that v0.2.0's `execute()` now runs static semantic linting before evaluation (`parse -> lint -> eval`), which adds a small fixed overhead compared to unchecked execution.
