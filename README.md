# MoonTraceQL (`baijl9924/moontraceql`, v0.2.0)

Pure-MoonBit OpenTelemetry TraceQL v2 query engine targeting Grafana Tempo 2.9.x (`v2.9.5`) semantics, with a static semantic validator/linter, lossless canonical formatter, bounded RE2-compatible Thompson NFA regex engine, OTLP JSON/NDJSON store, critical-path analyzer, trace latency diff tool, CLI, and browser playground. Zero external dependencies beyond `moonbitlang/core`, compiling to `wasm-gc`, `wasm`, `js`, and `native`.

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

To also return the ancestor context span (`gw-01`), use the bilateral union operator `&>>` (`{ ... } &>> { ... } | count() = 2`).

## Tempo 2.9.x (`v2.9.5`) Compatibility Matrix

MoonTraceQL is an independent MoonBit implementation of the TraceQL v2 language targeting Grafana Tempo 2.9.x (`v2.9.5`) grammar, spanset execution semantics, two-stage metrics pipeline, query hints, and OpenTelemetry OTLP/JSON ingestion. Original specification and differential regression suites live in [traceql_v2_spec_test.mbt](./traceql_v2_spec_test.mbt), [tempo_conformance_test.mbt](./tempo_conformance_test.mbt), [conformance_test.mbt](./conformance_test.mbt), and [scripts/verify_conformance.mjs](./scripts/verify_conformance.mjs).

| Area | Implemented Behavior | Operational Notes |
| :--- | :--- | :--- |
| Spanset model & structural operators | First-class grouped spanset pipeline model (`Array[EvalSpanset]`). Logical `&&` and `||` share equal precedence and associate left-to-right in both field and spanset expressions; spanset `&&` and `||` evaluate per input spanset and merge deduplicated spans into one spanset. All 15 structural operators (`>>`, `>`, `<<`, `<`, `~`; negated `!>>`, `!>`, `!<<`, `!<`, `!~`; bilateral union `&>>`, `&>`, `&<<`, `&<`, `&~`) run in `O(N)` per trace via precomputed Euler-tour order, `parent_index`, and sibling buckets, and require `coalesce()` before joining multi-spanset groups. | Supports mid-pipeline `{ ... }` filters, parenthesized spanset pipelines (`({ ... } \| ...) >> ({ ... })`), multi-level `by(fieldExpr)` sub-grouping, `coalesce()`, `select(...)`, expression arguments in `avg/min/max/sum(fieldExpr)`, and scalar filters. |
| Intrinsics, scopes & OTLP types | All 22 TraceQL v2 intrinsics (`span:duration`, `span:name`, `span:status`, `span:statusMessage`, `span:kind`, `span:id`, `span:parentID`, `trace:id`, `trace:duration`, `trace:rootName`, `trace:rootService`, `nestedSetLeft`, `nestedSetRight`, `nestedSetParent`, `childCount`, `parent`, `event:name`, `event:timeSinceStart`, `link:traceID`, `link:spanID`, `instrumentation:name`, `instrumentation:version`), 6 attribute scopes, `parent.*` / `parent..attr`, Prometheus/Tempo duration units (`ns`, `us`/`µs`, `ms`, `s`, `m`, `h`, `d`, `w`, `y`), trailing-dot floats (`1.`), untyped attribute arithmetic (`{ .a + .b }`), and forward/symmetric OTLP `arrayValue` element matching (`{ .tags = "a" }`, `{ "a.*" =~ .tags }`, `{ 2 < .nums }`). | Missing attributes (`nil`) evaluate to `false` under `=`, `!=`, `<`, `<=`, `>`, `>=`, `=~`, and `!~`. Explicit `!= nil` checks existence; `nil = nil` and `nil != nil` evaluate to `false`; `{ .attr = nil }` is rejected by the parser (use `{ !(.attr != nil) }`). Status and kind intrinsics are strictly typed enums (`error`, `ok`, `unset`; `server`, `client`, etc.). |
| TraceQL Metrics & query hints | Two-stage metrics pipeline in both snapshot (`mode: "snapshot"`) and time-bucketed range (`mode: "range"`, `execute_range` / `--step <dur>` / `--empty-buckets <auto\|null\|zero>`) modes: all 9 first-stage functions (`rate`, `count_over_time`, `avg_over_time`, `min_over_time`, `max_over_time`, `sum_over_time`, multi-quantile `quantile_over_time(attr, p1, p2, ...)`, `histogram_over_time`, and `compare({ ... }[, topN[, start, end]])`), second-stage `topk(N)` and `bottomk(N)`, and trailing `with (...)` hints (`sample`, `trace_sample`, `span_sample`, `exemplars`, `most_recent`). | Distinguishes `sample_count` from `matched_span_count`, returns `null` / `N/A` on missing attributes, uses length-prefixed group-by keys, and attaches span exemplars when `with (exemplars = true)` is set. In-memory range queries enforce a 1,024-bucket cap and bucket spans by `start_time_unix_nano`. |
| Regex (`=~`, `!~`) | Full-string anchored match (`^...$`) matching TraceQL/PromQL defaults; use `.*foo.*` for substring matching. Bounded linear-time Thompson NFA (`MAX_PATTERN_LEN=4096`, `MAX_GROUP_DEPTH=64`, `MAX_NFA_INSTRUCTIONS=8192`, `MAX_EMIT_STEPS=16384`) without exponential backtracking. | Supports Go/RE2 syntax commonly used in TraceQL: inline and scoped flags `(?imsU)` / `(?-imsU)` / `(?flags:...)`, named groups `(?P<name>...)`, `\A`/`\z`/`\b`/`\B`, `\Q...\E`, `\xHH`/`\x{...}`, POSIX classes `[[:alpha:]]`, Unicode properties `\p{...}`/`\P{...}`, and Unicode case folding. |
| Formatter & validator | Lossless exact integer duration formatting (`619999us` stays `619999us`), right-associative `^` and equal-precedence left-associative `&&`/`||` parenthesization, and idempotent formatting for nested pipelines, scalar filters, `compare`, `topk`/`bottomk`, and `with (...)` hints. Unified `execute()` runs `parse -> lint -> eval`, rejecting `E001-E006`. CLI `lint` exits 1 on Error diagnostics. | Explicit `execute_unchecked()` skips lint warnings while still enforcing engine runtime invariants (post-metrics stages, quantile bounds, `compare()` + second-stage exclusion, and multi-spanset structural join checks). |
| OTLP/JSON & NDJSON | Parses `ExportTraceServiceRequest`, batch arrays, flat `spans`, and Collector NDJSON (`parse_otlp_auto`). Normalizes IDs to lowercase, rejects all-zero `traceId`/`spanId`, preserves exact `int64` via `@json.parse(..., preserve_number_repr=true)`, preserves `arrayValue`, `kvlistValue`, and `bytesValue`, reports field paths on malformed known fields, and ignores unknown forward-compatible fields. JSON export serializes `int64` outside IEEE-754 safe range (`[-2^53+1, 2^53-1]`) as decimal strings. | Lenient mode (default) allows readable short demo IDs; pass `strict=true` or `--strict` to enforce W3C/OTLP 32-hex `traceId` and 16-hex `spanId` validation (verified against `examples/otel_collector_strict.json`). |
| Critical path | Inferred from parent-child wall-clock interval overlap via `O(k log k)` sorted-child backward sweep. Reports `root_count`, `orphan_count`, `clock_skew_count`, `attributed_duration_ns`, `unattributed_duration_ns`, and data quality notes. | Wall-clock overlap inference cannot prove causal blocking across asynchronous queues or uninstrumented work. |

### Known Differences & Intentional Extensions vs. Grafana Tempo 2.9.5

- Intentional extensions accepted by the TraceQL v2 grammar and executable in MoonTraceQL (whereas Tempo 2.9.5 rejects them as not yet supported during validation): `parent`, `parent.*` / `parent..attr`, `childCount`, and general scalar-to-scalar arithmetic or scalar pipeline comparisons (such as `count() + count() = 2`, `min(.a) < max(duration)`, and `({ ... } | count()) + ({ ... } | count()) = 2`).
- In-memory evaluation differences: MoonTraceQL evaluates queries over loaded OTLP JSON/NDJSON trace stores rather than Tempo's distributed Parquet backend (range queries cap bucket count at 1,024).
- Aggregate and bilateral-join accuracy: `avg(expr)` computes the mean over spans where `expr` resolves to a numeric value, and bilateral structural unions (`&>>`, `&<<`) emit every participating ancestor and descendant span according to the trace's exact Euler-tour tree.
- Additional tooling beyond TraceQL execution: static performance linter (`W001-W006`, `H001`), lossless query formatter, critical-path analyzer, ASCII/JSON waterfall renderer, and two-trace latency diffing.

## Architecture

| Package | Responsibility |
| :--- | :--- |
| `model` | OpenTelemetry `Span`/`Trace`/`TraceStore` model, iterative Euler-tour index (`dfs_order`, `nestedSetLeft`/`Right`/`Parent`), strict/lenient OTLP JSON & Collector NDJSON decoder |
| `regex` | Bounded RE2-compatible Thompson NFA regex engine (explicit-stack epsilon closure, flags `(?imsU)`, boundaries, POSIX/Unicode classes, instruction/depth/length limits) |
| `lexer` | Source-spanned TraceQL v2 lexer (compound & Prometheus durations, trailing-dot floats, `&>>`/`&>`/`&<<`/`&<`/`&~`, `span:`/`trace:` identifiers, raw backtick strings) |
| `ast` | TraceQL v2 AST (`SpansetExpr`, `ScalarExpr`, `PipelineStage`, `MetricFunc`, `MetricsSecondStageOp`, `QueryHint`) and lossless canonical formatter (`format_query`, `format_duration_exact`) |
| `parser` | Recursive-descent + Pratt parser covering TraceQL v2 grammar with `^~~~` caret error diagnostics |
| `linter` | Static type checking, regex pre-validation, and query lints (`E001-E006`, `W001-W006`, `H001`) |
| `engine` | Grouped spanset pipeline executor, `O(N)` structural joins, OTLP `arrayValue` matching, scalar pipelines, two-stage TraceQL Metrics (`compare`, `topk`/`bottomk`, `with(...)` hints), critical-path analyzer, ASCII waterfall, and trace diff |
| `cmd/main` | Cross-target CLI (`demo`, `stats`, `query`, `diff`, `lint`, `fmt`, `waterfall`, `--strict`, `--json`, `--file` on JS) |
| `cmd/cli` | Native/Wasm file CLI using stdlib `moonbitlang/core/async/fs` (zero C FFI) |
| `web` | MoonBit `foreign_library` (`#export_name`) with cached `TraceStore`, single-pass AST reuse, and on-demand waterfall JSON powering `docs/` |

## Installation & Local Verification

Requires the MoonBit toolchain (`moon` / `moonc v1.0.0-rc3+`).

Add as a library dependency via `mooncakes.io`:

```bash
moon add baijl9924/moontraceql
```

Or clone and verify locally:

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

# Run strict OTLP Collector fixture, range metrics, two-stage topk, and built-in 8-scenario demo
moon run --target native cmd/cli -- stats --strict --file examples/otel_collector_strict.json --json
moon run --target native cmd/cli -- query --file examples/collector_export.ndjson --step 2s '{} | count_over_time() by (span:status)'
moon run --target native cmd/cli -- query --file examples/collector_export.ndjson '{} | count_over_time() by (resource.service.name) | topk(3) with (exemplars = true)'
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
- [traceql_v2_spec_test.mbt](./traceql_v2_spec_test.mbt) (original MoonTraceQL TraceQL v2 specification test suite covering grammar, operator precedence, `nil` semantics, spanset pipelines, `arrayValue` matching, two-stage metrics, query hints, and RE2 regex compliance)
- [tempo_conformance_test.mbt](./tempo_conformance_test.mbt), [conformance_test.mbt](./conformance_test.mbt), [coverage_audit_test.mbt](./coverage_audit_test.mbt), and [scripts/verify_conformance.mjs](./scripts/verify_conformance.mjs)

## Development & Verification Notes

This repository was developed iteratively with AI coding assistance and independent differential testing against real OpenTelemetry and Grafana Tempo 2.9.5 executions:

- Architecture choices (zero external dependencies, pure stdlib `async/fs` file CLI without C FFI, iterative Euler-tour indexing, grouped spanset pipeline execution, linear-time Euler-sweep/parent-index structural joins, bounded RE2-compatible Thompson NFA, and gitignored browser ESM build artifact to keep MoonBit source primary) were selected to maintain deterministic multi-target compilation across `wasm-gc`, `wasm`, `js`, and `native`.
- Review and differential-testing findings (structural RHS projection, negated direction, bilateral `&>>`, wide star-tree quadratic blowup, grouped spanset `&&`/`||`/`by`/`coalesce` semantics, missing-attribute `!=` behavior, equal-precedence left-associative `&&`/`||`, `nil` comparison grammar, trailing-dot floats, untyped attribute arithmetic validation, OTLP `arrayValue` element matching, `compare`/`topk`/`bottomk`/`with(...)` hints, full-string RE2 regex anchoring and flags, lossless formatter duration/precedence, OTLP `int64`/strict IDs/`AnyValue`, unified lint enforcement, and Playground hidden-badge and stale-result UI behavior) are locked into the original test suites and GitHub Actions CI.

## License & References

Licensed under the Apache License 2.0 ([LICENSE](./LICENSE)).

MoonTraceQL is independently implemented in MoonBit with original source code and original test cases. No source code or test files are copied from Grafana Tempo. External specifications and projects referenced for behavioral alignment:

- OpenTelemetry Protocol (OTLP) Specification: https://opentelemetry.io/docs/specs/otlp/ (Apache-2.0), referenced for OTLP/JSON span, resource, event, link, and `AnyValue` data representation.
- Grafana Tempo 2.9 TraceQL Documentation & Reference Semantics: https://grafana.com/docs/tempo/v2.9.x/traceql/ (upstream project: https://github.com/grafana/tempo, licensed under AGPL-3.0-only), referenced for public TraceQL v2 query grammar, operator precedence, intrinsic names, metrics functions, query hints, and differential black-box behavioral validation.
