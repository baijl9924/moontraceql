# Benchmarks

`bench_test.mbt` measures complete calls of the public API: `execute` parses, checks
and evaluates the query.

```bash
moon bench --release --target wasm-gc -p baijl9924/moontraceql -f bench_test.mbt
moon bench --release --target js -p baijl9924/moontraceql -f bench_test.mbt
moon bench --release --target native -p baijl9924/moontraceql -f bench_test.mbt
```

Version 0.3.0, mean ± standard deviation, one run without other load:

| Benchmark | Input | Wasm GC (moonrun) | JavaScript (Node.js) |
| :--- | :--- | ---: | ---: |
| Parse and index | 21 spans as Collector NDJSON | 231 ± 42 µs | 235 ± 6 µs |
| `>>` between two services | 10 traces, 1,020 spans | 0.94 ± 0.05 ms | 1.58 ± 0.07 ms |
| `>>` in a star | 1 trace, 4,096 siblings, no match | 1.03 ± 0.02 ms | 1.80 ± 0.19 ms |
| `quantile_over_time … by (…)` | 10 traces, 1,020 spans | 1.17 ± 0.26 ms | 1.19 ± 0.08 ms |
| Critical path | 1 trace, 102 spans | 20.8 ± 1.6 µs | 27.9 ± 0.4 µs |
| Regular expression `(a?){25}a{25}` | 25 characters | 13.3 ± 2.8 µs | 20.6 ± 0.3 µs |

Host: Linux x86-64, 2 vCPU Intel Xeon at 2.30 GHz, moonc `v1.0.0-rc3+59b6157b9`,
Node.js 22.24. Native was not measured on this host. The figures published with 0.2.0
came from another machine and an engine that did not model Tempo's fetching, so they
are not comparable.

## Growth

The star and the chain are the shapes that make a naive join quadratic. Time for a
query through the JavaScript bundle, including the JSON answer, median of three:

| Query | 4,096 spans | 16,384 spans |
| :--- | ---: | ---: |
| Star, `{ name = "leaf" } >> { name = "leaf" }` | 9 ms | 19 ms |
| Star, `{ name = "leaf" } ~ { name = "leaf" }` | 204 ms | 716 ms |
| Chain, `{ name = "n0" } >> { name = "n1" }` | 122 ms | 531 ms |
| Chain, `{} &>> {}` | 105 ms | 550 ms |

The lower rows match thousands of spans, and most of their time goes into writing
those as JSON.
