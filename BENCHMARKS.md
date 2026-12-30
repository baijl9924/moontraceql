# MoonTraceQL Benchmarks

All measurements below were collected with `moon bench --release` against [bench_test.mbt](./bench_test.mbt) on a single host without concurrent workloads.

## Test Environment

- OS / Architecture: Linux `6.1.0-10-amd64` x86_64
- CPU: 8 vCPU (`Intel(R) Xeon(R) CPU E5-2696 v4 @ 2.20GHz`)
- MoonBit Toolchain: `moon 0.1.20261218 (6ec65ea)`, `moonc v1.0.0-rc3+59b6157b9`
- Node.js (JS target): `v22.23.5`
- Version / Schema: `v0.3.0` (lossless OTLP `int64` parsing, unified `parse -> lint -> eval`, `CompiledQuery` plan and regex reuse, linear `O(N)` structural joins, and Tempo `v2.9.5` Log2 quantile bucketing)

## Reproduce Locally

```bash
moon bench --release --target native --package baijl9924/moontraceql -f bench_test.mbt
moon bench --release --target js --package baijl9924/moontraceql -f bench_test.mbt
```

## Measured Results (Release Mode, Mean +/- Sigma and Min..Max Range)

| Benchmark | Dataset Shape | Native Mean (Range) | JS Mean (Range) |
| :--- | :--- | ---: | ---: |
| OTLP NDJSON parse + iterative Euler-tour index | 5 traces / 21 spans (4 NDJSON lines, lossless int64) | 634.01 us +/- 145.01 us (486.01 us..907.68 us) | 1.36 ms +/- 188.05 us (1.19 ms..1.71 ms) |
| Structural `>>` descendant query | 10 traces / 1,020 spans (depth 4, 4 error leaves) | 517.74 us +/- 43.42 us (464.02 us..586.13 us) | 1.28 ms +/- 203.21 us (1.02 ms..1.65 ms) |
| Wide structural `>>` (`{name="leaf"} >> {name="leaf"}`) | 1 star tree / 4,097 spans (4,096 leaves, 0 matches) | 1.21 ms +/- 156.69 us (1.04 ms..1.42 ms) | 2.00 ms +/- 138.34 us (1.85 ms..2.22 ms) |
| Snapshot `quantile_over_time(duration, 0.95)` by service | 10 traces / 1,020 spans (4 service groups, Tempo Log2 quantile) | 2.65 ms +/- 194.10 us (2.35 ms..2.96 ms) | 5.94 ms +/- 604.38 us (5.19 ms..6.80 ms) |
| `CompiledQuery` reuse (pre-compiled regex + plan) | 10 traces / 1,020 spans (2 regex filters + `>>` join) | 3.59 ms +/- 40.20 us (3.53 ms..3.65 ms) | 6.57 ms +/- 1.46 ms (5.32 ms..9.53 ms) |
| Critical-path bottleneck analysis (`O(k log k)` sweep) | 1 trace / 102 spans (depth 4) | 60.94 us +/- 8.44 us (51.31 us..77.64 us) | 119.50 us +/- 5.28 us (111.86 us..127.18 us) |
| Thompson NFA `(a?){25}a{25}` on `a^25` | 25-char pathological backtracking pattern | 60.89 us +/- 2.56 us (57.05 us..64.49 us) | 76.39 us +/- 7.41 us (68.06 us..88.54 us) |

## Optimization Notes

### Linear `O(N)` Structural Joins (`v0.2.0` -> `v0.3.0`)

Before `v0.2.0`, structural joins (`>>`, `>`, `<<`, `<`, `~` and negated forms) checked candidate `(lhs, rhs)` pairs in nested loops. On a 4,096-leaf star tree running `{ name = "leaf" } >> { name = "leaf" }` (16.7M leaf pairs, empty result), JS evaluation took ~210 ms quadratically.

Replacing pairwise loops with precomputed `dfs_order` Euler sweeps (`compute_has_ancestor` / `compute_has_descendant`), `parent_index` direct lookups (`>` / `<`), and parent-bucket counters (`~`) brought the 4,096-leaf star-tree workload down to `1.21 ms` (Native) and `2.00 ms` (JS) in `moon bench --release`, and `10.14 ms` median end-to-end JSON bridge evaluation in `scripts/verify_conformance.mjs`.

### Tempo Log2 Bucket Quantiles and `CompiledQuery` Plan Reuse (`v0.3.0`)

Switching `quantile_over_time` to Tempo `v2.9.5` power-of-2 Log2 bucketing reduced 1,020-span P95 latency from `4.28 ms` to `2.65 ms` on Native and `9.96 ms` to `5.94 ms` on JS. For workloads executing the same regex-heavy query across many batches or stores, `compile_query` + `execute_compiled` parses the query, validates it, builds the pipeline plan, and compiles all literal Thompson NFA regexes once up front.
