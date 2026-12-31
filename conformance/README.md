# Comparing with Tempo

MoonTraceQL claims to answer queries as Grafana Tempo v2.9.5 does. The scripts in
this directory check that claim against the official release binary.

```bash
moon build --target js --release --strip web
node conformance/check.mjs                          # the fixed queries
node conformance/check.mjs --random 20000 --seed 7  # and 30,000 generated ones
node conformance/check.mjs --random 20000 --traces 7  # the same on random traces
node conformance/check.mjs --joins                  # and 43,245 structural joins
```

`check.mjs` downloads `tempo_2.9.5_linux_amd64.tar.gz`, verifies its SHA-256, starts
it on free local ports, loads the traces over OTLP/HTTP, waits for Tempo to finish its
blocks and asks both engines every query. It exits with 1 if an answer differs. Set
`TEMPO_BINARY` to use a binary you already have. Linux x86-64 and Node.js 22 are
required.

| File | Purpose |
| :--- | :--- |
| `dataset.mjs` | 13 traces with 57 spans: missing and mixed types, arrays, orphans, several roots, events, links, clock skew, empty strings. Also builds random traces from a seed |
| `queries/search.txt`, `queries/metrics.txt` | Fixed queries that cover the language |
| `generate.mjs` | Seeded generator of searches and metrics queries |
| `compare.mjs` | What counts as the same answer |
| `check.mjs` | Runs the comparison |
| `record.mjs` | Writes Tempo's answers to `golden/answers_test.mbt`, which `moon test` replays on every target |

Everything here is original work. Tempo is only run, as a separate program; none of
its code, tests or fixtures are used.

`--joins` runs all 15 structural operators between every pair of non-empty span
subsets of three traces with five spans each. Tempo drops some members of `&>>` and
`&<<` in a way that depends on the shape of the tree, and this is how we know that
MoonTraceQL drops the same ones.

## What is compared

- Whether a query is accepted.
- Searches (`/api/search`): the traces, how their spans are divided into spansets,
  and the attributes of each spanset, such as `by(name)` or `count()`.
- Metrics (`/api/metrics/query_range`): the series, the order, names and types of
  their labels, every timestamp, and every value to one part in 10⁹ (next to zero, to 10⁻¹²).

Not compared: error texts, exemplars, `durationMs`, and the per-span attributes in a
search response, where Tempo lists whatever its query happened to load.

## Where Tempo does not repeat itself

For these, two runs of the same query on the same data can differ, so the comparison
is looser:

| Query | Compared instead |
| :--- | :--- |
| `topk` / `bottomk` with equal values | The kept values at each timestamp |
| `compare()` with equally frequent values at the cut | The counts, and that every kept value has the right count |
| A structural join after `by()` without `coalesce()` | The spans of each trace, not their groups |
| `by()` before `coalesce()` and `sum()` / `avg()` on mixed types | Per-trace agreement with Tempo's observed runs, since Tempo varies per trace |
| `with (sample = …)` on metrics | Not compared; MoonTraceQL samples deterministically |

After some queries on `trace:id` or `span:id`, Tempo leaves these IDs out of its
response and merges the traces concerned. The traces that remain are compared.

Tempo also reads spans from its write-ahead log slightly differently than from
finished blocks. MoonTraceQL follows the finished blocks, where data spends all but
its first minutes.

## Queries that stop Tempo

Three inputs end the Tempo v2.9.5 process, so the generator avoids them. MoonTraceQL
reports an error or returns a result:

- integer division or modulo by a span value that is zero;
- an integer power with a huge operand;
- `avg_over_time(…) by (…)` where the attribute holds arrays.
