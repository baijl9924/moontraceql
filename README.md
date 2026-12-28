# MoonTraceQL (`baijl9924/moontraceql`)

Pure-MoonBit OpenTelemetry TraceQL v2 query engine, static linter, formatter, linear-time Thompson NFA regex engine, OTLP JSON/NDJSON store, critical-path analyzer, trace latency diff tool, CLI, and browser playground. Zero external dependencies, compiling cleanly to WasmGC, Wasm, JavaScript, and Native.

Live interactive browser playground (compiled directly from MoonBit source to client-side ESM JS):
https://baijl9924.github.io/moontraceql/

## Why MoonTraceQL

In OpenTelemetry observability and AI Agent (OpenTelemetry GenAI / MCP) debugging, Grafana Tempo TraceQL is the standard language for querying distributed call trees. MoonTraceQL fills the Traces/TraceQL gap in the MoonBit observability ecosystem without requiring a backend cluster or any external dependency beyond `moonbitlang/core`:

- Zero external dependencies and zero C FFI, targeting `wasm-gc`, `wasm`, `js`, and `native`.
- Full TraceQL v2 query coverage: 18 intrinsics, 6 attribute scopes (`.`, `span.`, `resource.`, `event.`, `link.`, `instrumentation.`), `parent.*` (both `parent.attr` and `parent..attr`), 12 structural operators (`>>`, `>`, `<<`, `<`, `~`, their negated forms, `&&`, `||`), pipeline aggregates (`count`, `avg`, `min`, `max`, `sum`, `by`, `coalesce`, `select`), and 8 TraceQL Metrics operators (`rate`, `count_over_time`, `avg_over_time`, `min_over_time`, `max_over_time`, `sum_over_time`, `quantile_over_time`, `histogram_over_time`).
- O(1) Euler-tour tree index (`nestedSetLeft`, `nestedSetRight`) for fast ancestor/descendant joins.
- Linear-time Thompson NFA regex VM (`O(n*m)`) with compile-time instruction limit to prevent ReDoS and quantifier bombs.
- OTLP/JSON, JSON batch array, and OpenTelemetry Collector NDJSON ingestion (`parse_otlp_auto`, `parse_otlp_ndjson`) with `spanId` deduplication across merged batches.
- Distributed trace latency diff (`diff_traces`) highlighting critical-path service shifts, operation regressions, and N+1 call amplification.
- Static semantic validator and Grafana Tempo style performance linter (`E001-E006`, `W001-W006`, `H001`).
- Interactive browser playground (`web/` + `docs/`) running the real MoonBit-compiled JS engine offline with zero CDN dependencies.

## Architecture

| Package | Responsibility |
| :--- | :--- |
| `model` | OpenTelemetry `Span`/`Trace`/`TraceStore` model, Euler-tour index, OTLP/JSON and Collector NDJSON decoder with `spanId` dedup |
| `regex` | Linear-time Thompson NFA regex engine (`O(n*m)`, ReDoS-proof, instruction-bounded, UTF-8, `(?i)`) |
| `lexer` | Source-spanned TraceQL v2 lexer with compound durations (`1m30s`, `250us`) and diagnostics |
| `ast` | TraceQL v2 AST and lossless canonical formatter (`format_query`) |
| `parser` | Recursive-descent + Pratt parser with `^~~~` caret error diagnostics |
| `linter` | Static type checking, regex pre-validation, and Tempo-style performance lints (`E001-E006`, `W001-W006`, `H001`) |
| `engine` | Spanset evaluator, structural joins, aggregates, TraceQL Metrics, critical-path analyzer, ASCII waterfall, and trace diff |
| `cmd/main` | Cross-target CLI (`demo`, `stats`, `query`, `diff`, `lint`, `fmt`, `waterfall`, `--json`, plus `--file` on JS) |
| `cmd/cli` | Native/Wasm file CLI using stdlib `moonbitlang/core/async/fs` for local OTLP JSON and NDJSON files |
| `web` | MoonBit `foreign_library` (`#export_name`) compiled to ESM JS powering the `docs/` interactive browser playground |

## Quick Start

Run the built-in showcase (microservices checkout regression + AI Agent MCP guardrail and N+1 detection):

```bash
moon run cmd/main -- demo
```

Query or diff local OTLP JSON / Collector NDJSON files using the native async/fs CLI (or `--target js cmd/main`):

```bash
moon run --target native cmd/cli -- stats --file examples/collector_export.ndjson
moon run --target native cmd/cli -- diff --file examples/collector_export.ndjson tr-agent-fast tr-agent-n-plus-one
moon run --target native cmd/cli -- query --file examples/collector_export.ndjson --json '{ resource.service.name = "mcp-search-server" } | count() >= 3'
```

Run static linting, formatting, and critical-path waterfalls:

```bash
moon run cmd/main -- lint '{ .service.name =~ ".*" } >> {} >> { duration > "slow" }'
moon run cmd/main -- fmt '{resource.service.name="api"&&duration>100ms}>>{status=error}|count()>=1'
moon run cmd/main -- waterfall tr-checkout-502
```

Build the browser playground engine locally:

```bash
moon build --deny-warn --target js --release --strip web
cp _build/js/release/build/web/web.js docs/moontraceql_engine.js
```

Run all tests across all 4 targets and release benchmarks:

```bash
moon check --deny-warn
moon test --deny-warn --target wasm-gc
moon test --deny-warn --target wasm
moon test --deny-warn --target js
moon test --deny-warn --target native
moon bench --release --target native --package baijl9924/moontraceql -f bench_test.mbt
```

## Benchmarks

Measured with `moon bench --release` on `moonc v1.0.0-rc3` (see [BENCHMARKS.md](./BENCHMARKS.md) for full details and Round 2 optimization deltas):

| Workload | Native Release | JS Release |
| :--- | ---: | ---: |
| Parse 5-trace OTLP NDJSON + Euler-tour index | 330.62 us | 1.10 ms |
| Structural `>>` query on 1,020 spans | 462.96 us | 1.25 ms |
| `quantile_over_time(duration, 0.95)` on 1,020 spans | 3.16 ms | 5.59 ms |
| Critical-path bottleneck analysis (102-span trace) | 32.88 us | 78.39 us |
| Thompson NFA ReDoS torture `(a?){25}a{25}` on `a^25` | 21.43 us | 32.70 us |

## Library Usage

Executable doc-tests live in [README.mbt.md](./README.mbt.md) and are verified automatically by `moon test`.

```moonbit
let store = @moontraceql.parse_otlp_auto(@moontraceql.extended_otlp_ndjson_dataset())
let res = @moontraceql.execute(
  store,
  "{ resource.service.name = \"agent-orchestrator\" && span.gen_ai.usage.output_tokens > 800 } >> { span.gen_ai.tool.name =~ \"^sql_.*\" && status = error }",
)
let diff = @moontraceql.diff_traces(
  store.get_trace("tr-agent-fast").unwrap(),
  store.get_trace("tr-agent-n-plus-one").unwrap(),
)
```

## Examples

- [examples/microservices_and_agent_otlp.json](./examples/microservices_and_agent_otlp.json)
- [examples/collector_export.ndjson](./examples/collector_export.ndjson)
- [examples/queries.traceql](./examples/queries.traceql)

## License

Licensed under the Apache License 2.0 ([LICENSE](./LICENSE)). Clean-room MoonBit implementation based on the public OpenTelemetry OTLP and Grafana Tempo TraceQL specifications.
