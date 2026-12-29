# MoonTraceQL (`baijl9924/moontraceql`, v0.2.0)

Pure-MoonBit OpenTelemetry TraceQL v2 query engine (Tempo 2.9.x reference subset), static semantic validator/linter, lossless canonical formatter, bounded Thompson NFA regex engine, OTLP JSON/NDJSON store, critical-path analyzer, trace latency diff tool, CLI, and browser playground. Zero external dependencies beyond `moonbitlang/core`, compiling to `wasm-gc`, `wasm`, `js`, and `native`.

Live interactive browser playground (compiled from MoonBit `web/` to client-side ESM JS):
https://baijl9924.github.io/moontraceql/

## Try It in One Command

Problem: Given an OpenTelemetry Collector NDJSON export containing checkout failures and AI Agent MCP tool calls (`examples/collector_export.ndjson`), isolate the single failing PostgreSQL leaf span beneath `api-gateway` and verify there is exactly 1 matching span per trace.

```bash
moon run --target native cmd/cli -- query --file examples/collector_export.ndjson \
  '{ resource.service.name = "api-gateway" } >> { span.db.system = "postgresql" && span:status = error } | count() = 1 | select(resource.service.name, name, span:duration)'
```

Verifiable output:

```text
Matched 1 trace(s):
  [1] trace=tr-checkout-502 root=api-gateway:POST /api/v2/checkout total=620ms matched_spans=1
      - span=db-01 (postgres-ledger:SELECT ledger FOR UPDATE) dur=440ms status=error | resource.service.name=postgres-ledger, name=SELECT ledger FOR UPDATE, duration=440ms
```

To also return the ancestor context span (`gw-01`), use the Tempo 2.9.x bilateral union operator `&>>` (`{ ... } &>> { ... } | count() = 2`).

## Tempo 2.9.x Compatibility & Limitations

MoonTraceQL implements a clean-room subset of Grafana Tempo 2.9.x TraceQL and OpenTelemetry OTLP/JSON. Known boundaries are listed explicitly below:

| Area | Implemented Behavior | Current Limitation / Difference |
| :--- | :--- | :--- |
| Structural operators | Standard (`>>`, `>`, `<<`, `<`, `~`) and negated (`!>>`, `!>`, `!<<`, `!<`, `!~`) filter and return RHS spans only; bilateral union (`&>>`, `&>`, `&<<`, `&<`, `&~`) returns participating spans from both sides. All 15 run in `O(N)` per trace via precomputed Euler-tour order, `parent_index`, and sibling parent buckets. | Logical `&&` combines matched spansets across a trace rather than performing multi-tuple joins. |
| Regex (`=~`, `!~`) | Full-string anchored match (`^...$`) matching Tempo/PromQL defaults; use `.*foo.*` for substring matching. Bounded Thompson NFA (`MAX_PATTERN_LEN=4096`, `MAX_GROUP_DEPTH=64`, `MAX_NFA_INSTRUCTIONS=8192`, `MAX_EMIT_STEPS=16384`) without exponential backtracking. | Practical RE2 subset: ASCII-only `(?i)` case folding, no backreferences or lookaround assertions, linear-scan character ranges. |
| Intrinsics & scopes | 20 intrinsics including `span:*` (`span:status`, `span:duration`, `span:name`, `span:kind`, `span:id`, `span:statusMessage`, `span:nestedSetLeft`, `span:nestedSetRight`, `span:childCount`, `span:parent`), `trace:*` (`trace:id`, `trace:duration`, `trace:rootName`, `trace:rootService`), `event:*`, `link:*`, `instrumentation:*`, 6 attribute scopes, and `parent.*` / `parent..attr`. | Status and kind intrinsics are strictly typed enums (`error`, `ok`, `unset`; `server`, `client`, etc.); comparing `status = "ERROR"` is rejected by static lint `E003`. |
| Metrics pipeline | Both snapshot aggregation (`mode: "snapshot"`) and time-bucketed range queries (`mode: "range"`, `execute_range` / `--step <dur>` / `--empty-buckets <auto\|null\|zero>`) for `rate`, `count_over_time`, `avg_over_time`, `min_over_time`, `max_over_time`, `sum_over_time`, multi-quantile `quantile_over_time(attr, p1, p2, ...)`, and `histogram_over_time`. Distinguishes `sample_count` (valid numeric samples) from `matched_span_count`, returns `null` / `N/A` instead of `0` on missing attributes, and uses length-prefixed group-by keys. | Range queries enforce a 1,024-bucket safety cap and bucket spans by `start_time_unix_nano`; PromQL-style subqueries and arbitrary `with (exemplars=true)` modifiers are not yet implemented. |
| Formatter & validator | Lossless exact integer duration formatting (`619999us` stays `619999us`) and right-associative `^` parenthesization (`(2 ^ 3) ^ 2`). Unified `execute()` runs `parse -> lint -> eval`, rejecting `E001-E006`. CLI `lint` exits 1 on Error diagnostics. | Explicit `execute_unchecked()` skips lint warnings/type checks while still enforcing engine pipeline invariants. |
| OTLP/JSON & NDJSON | Parses `ExportTraceServiceRequest`, batch arrays, flat `spans`, and Collector NDJSON (`parse_otlp_auto`). Normalizes IDs to lowercase, rejects all-zero `traceId`/`spanId`, preserves exact `int64` via `@json.parse(..., preserve_number_repr=true)`, preserves `arrayValue`, `kvlistValue`, and `bytesValue`, reports field paths on malformed known fields, and ignores unknown forward-compatible fields. JSON export serializes `int64` outside IEEE-754 safe range (`[-2^53+1, 2^53-1]`) as decimal strings. | Lenient mode (default) allows readable short demo IDs; pass `strict=true` or `--strict` to enforce W3C/OTLP 32-hex `traceId` and 16-hex `spanId` validation (verified against `examples/otel_collector_strict.json`). |
| Critical path | Inferred from parent-child wall-clock interval overlap via `O(k log k)` sorted-child backward sweep. Reports `root_count`, `orphan_count`, `clock_skew_count`, `attributed_duration_ns`, `unattributed_duration_ns`, and data quality notes. | Wall-clock overlap inference cannot prove causal blocking across asynchronous queues or uninstrumented work. |

## Architecture

| Package | Responsibility |
| :--- | :--- |
| `model` | OpenTelemetry `Span`/`Trace`/`TraceStore` model, iterative Euler-tour index (`dfs_order`, `nestedSetLeft`/`Right`), strict/lenient OTLP JSON & Collector NDJSON decoder |
| `regex` | Bounded Thompson NFA regex engine (explicit-stack epsilon closure, instruction/depth/length limits) |
| `lexer` | Source-spanned TraceQL v2 lexer (compound durations, `&>>`/`&>`/`&<<`/`&<`/`&~`, `span:`/`trace:` identifiers) |
| `ast` | TraceQL v2 AST and lossless canonical formatter (`format_query`, `format_duration_exact`) |
| `parser` | Recursive-descent + Pratt parser with `^~~~` caret error diagnostics |
| `linter` | Static type checking, regex pre-validation, and Tempo-style lints (`E001-E006`, `W001-W006`, `H001`) |
| `engine` | Linear `O(N)` structural joins, aggregates, snapshot TraceQL Metrics, critical-path analyzer, ASCII waterfall, and trace diff |
| `cmd/main` | Cross-target CLI (`demo`, `stats`, `query`, `diff`, `lint`, `fmt`, `waterfall`, `--strict`, `--json`, `--file` on JS) |
| `cmd/cli` | Native/Wasm file CLI using stdlib `moonbitlang/core/async/fs` (zero C FFI) |
| `web` | MoonBit `foreign_library` (`#export_name`) with cached `TraceStore`, single-pass AST reuse, and on-demand waterfall JSON powering `docs/` |

## Installation & Local Verification

Requires the MoonBit toolchain (`moon` / `moonc v1.0.0-rc3+`). Clone and verify locally:

```bash
git clone https://github.com/baijl9924/moontraceql.git
cd moontraceql

# Format check, static check, and full test suite across all 4 targets
moon fmt --check
moon check --deny-warn --target wasm-gc
moon test --deny-warn --target wasm-gc
moon test --deny-warn --target wasm
moon test --deny-warn --target js
moon test --deny-warn --target native

# Build client-side browser ESM engine and run Node conformance suite
moon build --deny-warn --target js --release --strip web
cp _build/js/release/build/web/web.js _build/js/release/build/web/web.mjs
node scripts/verify_conformance.mjs ./_build/js/release/build/web/web.mjs

# Run strict OTLP Collector fixture, range metrics, and built-in 8-scenario demo
moon run --target native cmd/cli -- stats --strict --file examples/otel_collector_strict.json --json
moon run --target native cmd/cli -- query --file examples/collector_export.ndjson --step 2s '{} | count_over_time() by (span:status)'
moon run cmd/main -- demo
moon package --list
```

The browser ESM functions `trace_waterfall_json` and `diff_traces_json` use lenient OTLP IDs on every call. For strict IDs, call `trace_waterfall_with_mode_json(payload, traceId, matchedIdsJson, true)` or `diff_traces_with_mode_json(payload, baselineId, candidateId, true)`. The store cache is keyed by both the payload and the validation mode.

To run the Playground locally:

```bash
cp _build/js/release/build/web/web.js docs/moontraceql_engine.js
python3 -m http.server 8080 --directory docs
```

## Benchmarks

Release benchmarks (`moon bench --release -f bench_test.mbt`) run on Linux x86_64 (`Intel Xeon E5-2696 v4`, `moonc v1.0.0-rc3+59b6157b9`, Node `v22.23.5`). Full mean +/- sigma tables, dataset shapes, and optimization history are documented in [BENCHMARKS.md](./BENCHMARKS.md):

- Parse 5-trace OTLP NDJSON + iterative Euler-tour index: `784.30 us` Native / `1.93 ms` JS
- Structural `>>` query on 1,020 spans (10 traces, depth 4): `461.72 us` Native / `1.27 ms` JS
- Wide structural `>>` on 4,096-leaf star tree (`{name="leaf"} >> {name="leaf"}`, `O(N)` Euler sweep): `1.78 ms` Native / `4.06 ms` JS
- `quantile_over_time(duration, 0.95)` on 1,020 spans (unified lint + eval): `4.28 ms` Native / `9.96 ms` JS
- Critical-path bottleneck analysis on 102-span trace: `53.30 us` Native / `144.98 us` JS
- Thompson NFA `(a?){25}a{25}` on `a^25`: `60.58 us` Native / `78.48 us` JS

## Library Usage

Executable doc-tests live in [README.mbt.md](./README.mbt.md) and are executed automatically by `moon test`.

## Examples & Conformance Assets

- [examples/microservices_and_agent_otlp.json](./examples/microservices_and_agent_otlp.json)
- [examples/collector_export.ndjson](./examples/collector_export.ndjson)
- [examples/otel_collector_strict.json](./examples/otel_collector_strict.json) (strict 32/16-hex OTLP export with `int64 > 2^53`, `arrayValue`, `kvlistValue`, `bytesValue`)
- [examples/otel_sdk_workflow.md](./examples/otel_sdk_workflow.md) (external `moon.work` consumer & `moonbit-community/opentelemetry.mbt` -> Collector workflow)
- [examples/queries.traceql](./examples/queries.traceql)
- [tempo_conformance_test.mbt](./tempo_conformance_test.mbt), [coverage_audit_test.mbt](./coverage_audit_test.mbt), and [scripts/verify_conformance.mjs](./scripts/verify_conformance.mjs)

## Development & Verification Notes

This repository was developed iteratively with AI coding assistance and independent differential code reviews:

- Architecture choices (zero external dependencies, pure stdlib `async/fs` file CLI without C FFI, iterative Euler-tour indexing, linear-time Euler-sweep/parent-index structural joins, bounded Thompson NFA, and gitignored browser ESM build artifact to keep MoonBit source primary) were selected to maintain deterministic multi-target compilation across `wasm-gc`, `wasm`, `js`, and `native`.
- Every review-discovered bug (structural RHS projection, negated direction, bilateral `&>>`, wide star-tree quadratic blowup, full-string regex anchoring, lossless formatter duration/precedence, OTLP `int64`/strict IDs/`AnyValue`, unified lint enforcement, and Playground stale-result clearing) was reproduced with failing test cases before fixing and locked into `tempo_conformance_test.mbt`, `scripts/verify_conformance.mjs`, and GitHub Actions CI.

## License

Licensed under the Apache License 2.0 ([LICENSE](./LICENSE)). Clean-room MoonBit implementation based on the public OpenTelemetry OTLP and Grafana Tempo TraceQL specifications.
