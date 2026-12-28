# MoonTraceQL Benchmarks

All measurements below were collected with `moon bench --release` on `moonc v1.0.0-rc3+59b6157b9` (Linux x86_64) against `bench_test.mbt`.

## Reproduce Locally

```bash
moon bench --release --target native --package baijl9924/moontraceql -f bench_test.mbt
moon bench --release --target js --package baijl9924/moontraceql -f bench_test.mbt
```

## Measured Results (Release Mode)

| Benchmark | Workload | Native Mean | JS Mean |
| :--- | :--- | ---: | ---: |
| OTLP NDJSON parse + Euler-tour index | 5 traces / 21 spans (4 NDJSON batches) | 330.62 us | 1.10 ms |
| Structural descendant query (`>>`) | 10 traces / 1,020 spans (depth 4) | 462.96 us | 1.25 ms |
| TraceQL Metrics `quantile_over_time(duration, 0.95)` | 1,020 spans grouped by `resource.service.name` | 3.16 ms | 5.59 ms |
| Critical-path bottleneck analysis | 102-span hierarchical trace | 32.88 us | 78.39 us |
| Thompson NFA ReDoS torture `(a?){25}a{25}` on `a^25` | Pathological backtracking input | 21.43 us | 32.70 us |

## Optimization Impact (Round 2)

Profiling `quantile_over_time` on 1,020 spans exposed an `O(N^2 log N)` pairwise spanset merge loop in `engine/eval.mbt` and redundant `SelectedRow` allocation during terminal metrics queries. Replacing the pairwise loop with a single-pass `flatten_spansets` and skipping row projection on metrics queries delivered:

- Native release `quantile_over_time` (1,020 spans): 9.70 ms -> 3.16 ms (3.07x faster, -67.4% latency)
- JS release `quantile_over_time` (1,020 spans): 26.24 ms -> 5.59 ms (4.69x faster, -78.7% latency)
- JS release structural `>>` query (1,020 spans): 1.48 ms -> 1.25 ms (-15.5% latency)
