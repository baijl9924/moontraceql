# MoonTraceQL

[![CI](https://github.com/baijl9924/moontraceql/actions/workflows/ci.yml/badge.svg)](https://github.com/baijl9924/moontraceql/actions/workflows/ci.yml)

[中文说明](./README.zh.md) · [Playground](https://baijl9924.github.io/moontraceql/) · [mooncakes.io](https://mooncakes.io/docs/baijl9924/moontraceql)

MoonTraceQL runs [TraceQL](https://grafana.com/docs/tempo/v2.9.x/traceql/) on trace
files and gives the answers Grafana Tempo v2.9.5 would give, without a Tempo server.
It is written in MoonBit, has no dependencies beyond the standard library, and builds
for Wasm GC, Wasm, JavaScript and native.

Use it to

- check in CI that the traces exported by a test run contain the spans you expect;
- find out why a Grafana panel or alert that uses TraceQL stays empty;
- analyze an OTLP, Jaeger or Zipkin export on a laptop or in a browser, where the
  data must not leave the machine;
- embed trace search in a MoonBit program.

## Example

A checkout failed. Which database call below the gateway caused it?

```bash
moon run --target native cmd/cli -- query --file examples/collector_export.ndjson \
  '{ resource.service.name = "api-gateway" } >> { span.db.system = "postgresql" && span:status = error } | select(name, span:duration)'
```

```text
Matched 1 trace(s):
  [1] trace=tr-checkout-502 root=api-gateway:POST /api/v2/checkout total=620ms matched_spans=1
      - span=db-01 (postgres-ledger:SELECT ledger FOR UPDATE) dur=440ms status=error | name=SELECT ledger FOR UPDATE, duration=440ms
```

Add `--expect 1` and the command fails unless exactly one trace matches, which makes it
a check for CI; `--expect none` and `--expect some` work too.

The next query looks reasonable, and the file has a failed request with status code
502. Why does Tempo find nothing?

```bash
moon run --target native cmd/cli -- query --file examples/collector_export.ndjson \
  '{ !(span:status = ok) && 400 <= span.http.status_code }'
```

```text
Matched 0 trace(s):

Read literally, this query matches 1 span(s); Tempo v2.9.5 returns 0:
  [warning W009] line 1, col 1: Tempo v2.9.5 looks up only spans where `status = ok` holds, and the negation then drops them (suggestion: Write `status != ok`)
  [warning W008] line 1, col 1: Tempo v2.9.5 looks up spans for `400 <= span.http.status_code` as `span.http.status_code <= 400`, so most matches are lost (suggestion: Write `span.http.status_code >= 400`)
```

## The same answers as Tempo v2.9.5

Compatibility covers the whole TraceQL language of that release: a query that Tempo
accepts is accepted, one that it rejects is rejected, and the answer is the same.
That includes behavior you would not guess from the documentation, because Tempo
first fetches spans with conditions taken from the query and evaluates the query on
what it fetched. MoonTraceQL models both steps.

We check this by running the official release binary next to MoonTraceQL:

- [CI](.github/workflows/ci.yml) downloads Tempo v2.9.5, loads purpose-made and random
  traces into it, and compares over 1,600 fixed queries, 43,245 structural joins and
  4,500 generated queries. One difference fails the build.
- `moon test` replays Tempo's recorded answers on all four targets, without a server.
- You can run as many new queries on as many new traces as you like:
  `node conformance/check.mjs --random 20000 --seed 7 --traces 7`

[CONFORMANCE.md](./CONFORMANCE.md) goes through the language clause by clause.
[conformance/README.md](./conformance/README.md) describes the method, what counts
as the same answer, and the few queries that Tempo itself answers differently each time.

| Area | Covered |
| :--- | :--- |
| Selectors | All six attribute scopes and unscoped names, all intrinsics in both spellings, quoted names, arrays, `nil`, arithmetic, RE2 regular expressions |
| Structure | `>>` `>` `<<` `<` `~`, their `!` and `&` forms, `&&` and `\|\|`, nested pipelines |
| Pipeline | `by`, `coalesce`, `select`, `count` `avg` `min` `max` `sum` with scalar filters |
| Metrics | `rate`, `count_over_time`, `min` `max` `avg` `sum` `quantile` `histogram_over_time`, `compare`, `topk`, `bottomk`, up to five `by` labels |
| Hints | `most_recent`, `exemplars`, `sample`, `span_sample`, `trace_sample` |

Not part of the project: Tempo's HTTP API, storage and ingestion. Queries run over all
traces that you load, each taken as complete. The size of queries, patterns and results
is bounded, see [RESOURCE_LIMITS.md](./RESOURCE_LIMITS.md).

Without a step, metrics functions summarize the whole file in one value per series.
Tempo has no such mode.

### Extended dialect

`--dialect extended`, or `dialect=Extended` in the library, evaluates every span as the
query is written. It drops the effects of Tempo's fetching, computes exact quantiles
and `2 ^ 3 = 8`, and adds `parent`, `parent.*`, `childCount` and arithmetic between
aggregates: `({ … } | count()) + ({ … } | count()) >= 2`.

## Diagnostics

`lint` reports errors, which are Tempo's rejections, and warnings. These warnings are
about queries that Tempo accepts and then answers in an unexpected way:

| Code | Query | What Tempo v2.9.5 does |
| :--- | :--- | :--- |
| W008 | `{ 400 <= span.code }` | Looks for `span.code <= 400`, then applies the filter |
| W009 | `{ !(status = ok) }` | Looks for `status = ok`, so nothing is left |
| W010 | `{ 2 ^ 3 = 9 }` | Swaps the operands of an integer power: this is true |
| W011 | `{} \| by(kind) \| {} > {}` | May give another answer on every run |
| W012 | `{} \| rate() by (parent.name)` | Finds no value; `parent.x` reads `.x` of the span itself |
| H002 | `{ span.price > 1.5 }` | Skips values that were stored as integers |

Others point out slow or redundant queries (`W001`-`W007`, `H001`). `lint` exits with 1
on errors.

## Command line

`cmd/cli` reads files on native and Wasm, `cmd/main` runs on every target and reads files
on JavaScript. Without `--file` both use built-in traces.

```bash
moon run cmd/main -- demo                    # a tour on built-in traces
moon run cmd/main -- fmt '{resource.service.name="api"}>>{status=error}'
moon run cmd/main -- lint '{ .service.name =~ ".*" }'
moon run cmd/main -- waterfall tr-checkout-502

CLI="moon run --target native cmd/cli --"
$CLI stats --file examples/collector_export.ndjson
$CLI query --file examples/collector_export.ndjson --step 2s '{} | rate() by (span:status)'
$CLI diff  --file examples/collector_export.ndjson tr-agent-fast tr-agent-n-plus-one
$CLI links --file examples/jaeger_trace.json --strict
```

`--json` prints JSON, `--strict` insists on 32- and 16-digit hexadecimal IDs. The format
is detected: OTLP/JSON, NDJSON from the Collector's file exporter, Jaeger and Zipkin v2.

Besides queries there are three analyses: `waterfall` shows a trace with its critical
path, `diff` compares two traces service by service, and `links` follows span links
between traces. The critical path is inferred from overlapping times; it cannot prove
that one span waited for another.

## Library

```bash
moon add baijl9924/moontraceql
```

```moonbit
let store = @moontraceql.parse_traces_auto(text)
match @moontraceql.execute(store, "{ span:status = error } | count() > 1") {
  TraceResults(traces) => for t in traces { println(t.trace_id) }
  MetricResults(_) => ()
}
```

`compile_query` checks a query once and `execute_compiled` runs it on many stores;
`EvalLimits` bounds what an untrusted query may use.

[README.mbt.md](./README.mbt.md) has more examples; `moon test` runs them.
[examples/otel_sdk_workflow.md](./examples/otel_sdk_workflow.md) goes from an
instrumented MoonBit program through the OpenTelemetry Collector to a query.

## How it is built

| Package | Role |
| :--- | :--- |
| `lexer`, `parser`, `ast` | Grammar, syntax errors with a caret, canonical formatting |
| `semantics` | Types, operators and constant folding, shared by linter and engine; the two dialects |
| `linter` | Diagnostics |
| `engine` | `fetch` and `read` decide which spans and values Tempo would load, `structural` joins, `metrics` and `compare` aggregate; also critical path, diff and links |
| `regex` | RE2 syntax on a Thompson NFA, linear in the input |
| `model` | Spans, traces, tree positions, importers |
| `cmd/command` | The command line without its input and output |
| `web`, `docs` | JavaScript bundle and the Playground |
| `conformance` | Comparison with Tempo |

Structural joins, wide or deep, take time linear in the trace apart from sorting. On a
2.3 GHz Xeon a `>>` query over 1,020 spans takes 0.9 ms on Wasm GC and 1.6 ms on
Node.js; see [BENCHMARKS.md](./BENCHMARKS.md).

## Development

```bash
moon check --deny-warn --target native
moon test --target wasm-gc                   # also: wasm, js, native
moon build --target js --release --strip web
cp _build/js/release/build/web/web.js _build/js/release/build/web/web.mjs
node scripts/test_web_bundle.mjs _build/js/release/build/web/web.mjs
cp _build/js/release/build/web/web.js docs/moontraceql_engine.js
python3 -m http.server 8080 --directory docs  # the Playground
```

The project is developed with AI assistance. What the assistant writes has to pass the
comparison with a real Tempo and the tests on all targets.

## License

Apache-2.0, see [LICENSE](./LICENSE). `regex/unicode_tables.mbt` is generated by
[scripts/gen_unicode_tables.go](./scripts/gen_unicode_tables.go) from the Unicode
Character Database ([Unicode License](https://www.unicode.org/license.txt)).

[Grafana Tempo](https://github.com/grafana/tempo) is licensed under AGPL-3.0-only.
MoonTraceQL is an independent implementation, based on the public documentation and on
the observable behavior of the released binary. It contains no Tempo source code and no
Tempo tests, and it is not affiliated with Grafana Labs. See
[THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md).

Historical note: commits `db9ab32` and `941f6c3` contained a test file ported from
Tempo v2.9.5. It was deleted in `7133233` and is in neither the current tree nor any
published package. In those two commits it remains under AGPL-3.0-only.
