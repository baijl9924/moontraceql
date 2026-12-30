# MoonTraceQL (`baijl9924/moontraceql`, v0.3.0)

Pure-MoonBit OpenTelemetry TraceQL v2 query engine aligned with Grafana Tempo `v2.9.5` language semantics, bundled with a static semantic validator and linter, canonical formatter, reusable `CompiledQuery` API, bounded RE2-compatible Thompson NFA regex engine, OTLP/Jaeger/Zipkin trace importers, cross-trace `span.links` lookup, critical-path analyzer, trace latency diff tool, cross-target CLI, and browser playground. Zero external dependencies beyond `moonbitlang/core`, compiling cleanly to `wasm-gc`, `wasm`, `js`, and `native`.

Live interactive browser playground (compiled from MoonBit `web/` to client-side ESM JS):
https://baijl9924.github.io/moontraceql/

## Try It in One Command

Given an OpenTelemetry Collector NDJSON export containing checkout failures and AI Agent MCP tool calls (`examples/collector_export.ndjson`), isolate the single failing PostgreSQL leaf span beneath `api-gateway` and enforce strict Grafana Tempo `v2.9.5` syntax validation:

```bash
moon run --target native cmd/cli -- query --strict-tempo --file examples/collector_export.ndjson \
  '{ resource.service.name = "api-gateway" } >> { span.db.system = "postgresql" && span:status = error } | count() = 1 | select(resource.service.name, name, span:duration)'
```

Output:

```text
Matched 1 trace(s):
  [1] trace=tr-checkout-502 root=api-gateway:POST /api/v2/checkout total=620ms matched_spans=1
      - span=db-01 (postgres-ledger:SELECT ledger FOR UPDATE) dur=440ms status=error | resource.service.name=postgres-ledger, name=SELECT ledger FOR UPDATE, duration=440ms
```

To also return the ancestor context span (`gw-01`), use the bilateral union operator `&>>` (`{ ... } &>> { ... } | count() = 2`).

## Grafana Tempo v2.9.5 Compatibility

MoonTraceQL `v0.3.0` reaches full language compatibility with Grafana Tempo `v2.9.5` TraceQL v2 across lexing, grammar, precedence, validation, spanset execution, structural joins, OTLP `arrayValue` matching, two-stage TraceQL Metrics, and query hints. All 11 grammar, lexing, runtime, and metrics differences previously open in `v0.2.0` have been resolved and verified against real Grafana Tempo `v2.9.5` black-box runs (full clause-by-clause ledger in [CONFORMANCE.md](./CONFORMANCE.md)):

- 5,200 / 5,200 (100.00%) differential agreement on randomized and edge-case search, parse, and validation queries against real Grafana Tempo `v2.9.5` (0 status diffs, 0 span-match diffs).
- 5,189 / 5,189 (100.00%) canonical formatter semantic invariance and idempotence across all valid queries in the corpus.
- 60 / 60 (100.00%) TraceQL Metrics numeric agreement within `< 1e-9` against Tempo `v2.9.5` (`count_over_time`, `avg_over_time`, `min_over_time`, `max_over_time`, `sum_over_time`, single and multi-quantile `quantile_over_time`, `histogram_over_time`, `by(...)`, `topk`, `bottomk`).

| Area | Implemented Behavior | Operational Notes |
| :--- | :--- | :--- |
| Spanset model and structural operators | First-class grouped spanset pipeline model (`Array[EvalSpanset]`). Logical `&&` and `||` share equal precedence and associate left-to-right in both field and spanset expressions; spanset `&&` and `||` evaluate per input spanset and merge deduplicated spans into one spanset. All 15 structural operators (`>>`, `>`, `<<`, `<`, `~`, negated `!` forms, bilateral `&` forms) run in `O(N)` per trace via precomputed Euler-tour order, `parent_index`, and sibling buckets, requiring `coalesce()` before joining multi-spanset groups. | Orphan spans whose `parentSpanId` is absent from the trace receive `(0, 0, 0)` for `(nestedSetLeft, nestedSetRight, nestedSetParent)` and do not participate in positive rooted structural edges, matching Tempo `v2.9.5`. |
| Intrinsics, scopes, lexing, and precedence | All 20 Tempo `v2.9.5` intrinsics, 6 attribute scopes, unquoted contiguous attribute identifiers with `/`, `-`, `+`, `*`, `%`, `:`, and scope-prefixed digits (`resource.app.kubernetes.io/name`, `.a+1`, `span.1abc`), Prometheus duration units (`ns` to `y`), leading- and trailing-dot floats (`.5`, `.95`, `1.`), exponentiation binding tighter than unary `-` (`-2 ^ 2 = -4`, `2 ^ -1 = 0.5`), chained comparisons after `nil !=` (`nil != .a = true`), and forward/symmetric OTLP `arrayValue` and multi-event/link existential matching. | Unset `statusMessage`, `instrumentation:name`, and `instrumentation:version` resolve to `""`. Missing attributes and type mismatches evaluate to `false` under `!=`/`=~`/`!~`. `!` on `nil` yields `nil`, and `&&`/`||` return `false` if either operand is `nil` or non-boolean. `{ .attr = nil }` and non-numeric scalar filter literals (`count() > "many"`) fail at parse time. |
| TraceQL Metrics and query hints | Two-stage metrics pipeline in snapshot and time-bucketed range (`execute_range`, `--step`, `--empty-buckets <auto\|null\|zero>`) modes: all 9 first-stage functions (`rate`, `count_over_time`, `avg_over_time`, `min_over_time`, `max_over_time`, `sum_over_time`, multi-quantile `quantile_over_time`, `histogram_over_time`, `compare`), second-stage `topk(N)` and `bottomk(N)`, and trailing `with (...)` hints (`sample`, `trace_sample`, `span_sample`, `exemplars`, `most_recent`). | Duration metrics report values in seconds, `histogram_over_time` uses Tempo `v2.9.5` power-of-2 `Log2Bucketize` buckets, and `quantile_over_time` uses Tempo `v2.9.5` Log2 exponential-bucket interpolation. Sampling hints apply only to metrics queries. |
| Regex (`=~`, `!~`) | Full-string anchored matching (`^...$`) with single-line mode `(?s)` enabled by default (matching Tempo/PromQL; use `(?-s)` to keep `.` from crossing newlines). Bounded linear-time Thompson NFA (`MAX_PATTERN_LEN=4096`, `MAX_GROUP_DEPTH=64`, `MAX_NFA_INSTRUCTIONS=8192`, `MAX_EMIT_STEPS=16384`) with no exponential backtracking. | Supports Go/RE2 syntax used in TraceQL: inline and scoped flags `(?imsU)` / `(?-imsU)` / `(?flags:...)`, named groups `(?P<name>...)`, `\A`/`\z`/`\b`/`\B`, `\Q...\E`, `\xHH`/`\x{...}`, POSIX classes `[[:alpha:]]`, Unicode properties `\p{...}`/`\P{...}`, and Unicode case folding. |
| Strict mode, compiled queries, and safety | `strict_tempo=true` (CLI `--strict-tempo`, Playground toggle) rejects optional MoonTraceQL extensions (`parent`, `parent.*`, `childCount`, scalar-to-scalar arithmetic/pipelines, `by(...)` > 7 attributes) with diagnostic `E007`. `compile_query` + `execute_compiled` / `execute_range_compiled` pre-builds the pipeline plan and compiles all static Thompson NFA regexes once for repeated execution across stores. | Parser enforces `MAX_PARSE_DEPTH = 128`. Unified `execute()` runs `parse -> lint -> compile -> eval`, rejecting `E001-E007`. Both CLIs reject unknown `--flags` with exit code 1. |
| Trace importers and diagnostics | Auto-detects OpenTelemetry OTLP/JSON (`ExportTraceServiceRequest`, batch arrays, flat `spans`), Collector NDJSON, Jaeger JSON (`data[]` + `processes` + `CHILD_OF`/`FOLLOWS_FROM`), and Zipkin v2 span arrays (flat and nested `/api/v2/traces`) via `parse_traces_auto` / `parse_otlp_auto`. Preserves exact 64-bit integers and structured `AnyValue`, resolves cross-trace `span.links` (`resolve_trace_links`, CLI `links`), and provides `O(k log k)` critical-path analysis, ASCII/JSON waterfalls, two-trace latency diffing, and shareable Playground URLs. | Pass `strict=true` or `--strict` to enforce W3C/OTLP 32-hex `traceId` and 16-hex `spanId` validation (tested against `examples/otel_collector_strict.json`, `examples/jaeger_trace.json`, and `examples/zipkin_v2_spans.json`). |

### Boundaries and Non-Replicated Upstream Bugs

Architectural boundaries and upstream Tempo `v2.9.5` bugs that are intentionally excluded are documented in [CONFORMANCE.md](./CONFORMANCE.md):

- MoonTraceQL targets single-node in-memory trace stores (1,024-bucket cap on range queries) rather than Grafana Tempo's distributed Go backend and `vparquet5` block storage pre-filter.
- Known upstream Tempo `v2.9.5` defects such as integer exponentiation operand reversal (`2 ^ 3 = 9`), integer division-by-zero panics, `select()` before an aggregate returning empty, negative integer `avg()` anomalies, and `&>>`/`&<<` omitting participating spans are not replicated.
- The bounded Thompson NFA omits non-regular PCRE backreferences and lookaround assertions.

## Architecture

| Package | Responsibility |
| :--- | :--- |
| `model` | OpenTelemetry `Span`/`Trace`/`TraceStore` model, iterative Euler-tour index (`dfs_order`, `nestedSetLeft`/`Right`/`Parent` with `(0,0,0)` orphan semantics), and strict/lenient OTLP JSON, Collector NDJSON, Jaeger JSON, and Zipkin v2 importers |
| `regex` | Bounded RE2-compatible Thompson NFA regex engine (`dot_matches_nl`, flags `(?imsU)`, boundaries, POSIX/Unicode classes, instruction/depth/length limits) |
| `lexer` | Source-spanned TraceQL v2 lexer (compound and Prometheus durations, leading/trailing-dot floats, bilateral structural operators, scoped intrinsics, raw backtick strings) |
| `ast` | TraceQL v2 AST (`SpansetExpr`, `ScalarExpr`, `PipelineStage`, `MetricFunc`, `MetricsSecondStageOp`, `QueryHint`) and canonical formatter (`format_query`, `format_duration_exact`) |
| `parser` | Depth-guarded recursive-descent and Pratt parser covering Tempo `v2.9.5` TraceQL v2 grammar with `^~~~` caret error diagnostics |
| `linter` | Static type checking, regex pre-validation, strict Tempo `v2.9.5` enforcement (`E001-E007`), and query lints (`W001-W006`, `H001`) |
| `engine` | Grouped spanset pipeline executor, `PreparedQuery` plan/regex caching, `O(N)` structural joins, OTLP `arrayValue` matching, Tempo `v2.9.5` Log2 two-stage metrics (`compare`, `topk`/`bottomk`, `with(...)` hints), cross-trace `span.links` resolution, critical-path analyzer, ASCII waterfall, and trace diff |
| `cmd/main` | Cross-target CLI (`demo`, `stats`, `query`, `links`, `diff`, `lint`, `fmt`, `waterfall`, `--strict`, `--strict-tempo`, `--json`, `--file` on JS) |
| `cmd/cli` | Native/Wasm file CLI using stdlib `moonbitlang/core/async/fs` (zero C FFI) |
| `web` | MoonBit `foreign_library` (`#export_name`) with cached `TraceStore`, single-pass AST reuse, strict Tempo options, cross-trace link resolution, and on-demand waterfall JSON powering `docs/` |

## Installation and Local Verification

Requires the MoonBit toolchain (`moon` / `moonc v1.0.0-rc3+`).

Add as a library dependency via `mooncakes.io`:

```bash
moon add baijl9924/moontraceql
```

Or clone and run the full local verification gate:

```bash
git clone https://github.com/baijl9924/moontraceql.git
cd moontraceql

# Format check, static check, and full test suite across all 4 targets
moon fmt --check
moon check --deny-warn --target wasm-gc
moon check --deny-warn --target wasm
moon check --deny-warn --target js
moon check --deny-warn --target native
moon test --deny-warn --target wasm-gc
moon test --deny-warn --target wasm
moon test --deny-warn --target js
moon test --deny-warn --target native

# Build client-side browser ESM engine and run 21-check Node conformance suite
moon build --deny-warn --target js --release --strip web
cp _build/js/release/build/web/web.js _build/js/release/build/web/web.mjs
node scripts/verify_conformance.mjs ./_build/js/release/build/web/web.mjs

# Run strict Tempo mode, strict OTLP/Jaeger/Zipkin fixtures, cross-trace links, range metrics, and demo
moon run --target native cmd/cli -- lint --strict-tempo '{ resource.app.kubernetes.io/name = "gw" }'
moon run --target native cmd/cli -- stats --strict --file examples/otel_collector_strict.json --json
moon run --target native cmd/cli -- links --strict --file examples/jaeger_trace.json
moon run --target native cmd/cli -- query --strict --file examples/zipkin_v2_spans.json '{ span.peer.service = "redis-cache" && span:status = error }'
moon run --target native cmd/cli -- query --strict-tempo --file examples/collector_export.ndjson --step 2s '{} | count_over_time() by (span:status)'
moon run --target native cmd/cli -- query --file examples/collector_export.ndjson '{} | count_over_time() by (resource.service.name) | topk(3) with (exemplars = true)'
moon run cmd/main -- demo
moon package --list
```

The browser ESM functions `trace_waterfall_json`, `trace_links_json`, and `diff_traces_json` use lenient trace IDs on every call. For strict 32/16-hex IDs, call `trace_waterfall_with_mode_json`, `trace_links_with_mode_json`, or `diff_traces_with_mode_json` with `true`. For strict Tempo `v2.9.5` validation, call `analyze_query_options_json` or `analyze_range_query_options_json` with `strictTempo = true`.

To run the Playground locally:

```bash
cp _build/js/release/build/web/web.js docs/moontraceql_engine.js
python3 -m http.server 8080 --directory docs
```

## Benchmarks

Release benchmarks (`moon bench --release -f bench_test.mbt`) run on Linux x86_64 (`Intel Xeon E5-2696 v4`, `moonc v1.0.0-rc3+59b6157b9`, Node `v22.23.5`). Full mean +/- sigma tables and optimization notes are in [BENCHMARKS.md](./BENCHMARKS.md):

- Parse 5-trace OTLP NDJSON + iterative Euler-tour index: `634.01 us` Native / `1.36 ms` JS
- Structural `>>` query on 1,020 spans (10 traces, depth 4): `517.74 us` Native / `1.28 ms` JS
- Wide structural `>>` on 4,096-leaf star tree (`O(N)` Euler sweep): `1.21 ms` Native / `2.00 ms` JS
- `quantile_over_time(duration, 0.95)` on 1,020 spans (Tempo Log2 quantile): `2.65 ms` Native / `5.94 ms` JS
- `CompiledQuery` reuse (pre-compiled regex + plan, 1,020 spans): `3.59 ms` Native / `6.57 ms` JS
- Critical-path bottleneck analysis on 102-span trace: `60.94 us` Native / `119.50 us` JS
- Thompson NFA `(a?){25}a{25}` on `a^25`: `60.89 us` Native / `76.39 us` JS

## Documentation and Examples

- Executable library doc-tests: [README.mbt.md](./README.mbt.md) (executed by `moon test`)
- Grafana Tempo `v2.9.5` conformance ledger: [CONFORMANCE.md](./CONFORMANCE.md)
- Release benchmarks: [BENCHMARKS.md](./BENCHMARKS.md)
- Release history: [CHANGELOG.md](./CHANGELOG.md)
- Provenance and third-party notices: [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md)
- Sample datasets and workflows: [examples/microservices_and_agent_otlp.json](./examples/microservices_and_agent_otlp.json), [examples/collector_export.ndjson](./examples/collector_export.ndjson), [examples/otel_collector_strict.json](./examples/otel_collector_strict.json), [examples/jaeger_trace.json](./examples/jaeger_trace.json), [examples/zipkin_v2_spans.json](./examples/zipkin_v2_spans.json), [examples/otel_sdk_workflow.md](./examples/otel_sdk_workflow.md), [examples/queries.traceql](./examples/queries.traceql)
- Specification and regression tests: [tempo_v295_conformance_test.mbt](./tempo_v295_conformance_test.mbt), [traceql_v2_spec_test.mbt](./traceql_v2_spec_test.mbt), [tempo_conformance_test.mbt](./tempo_conformance_test.mbt), [conformance_test.mbt](./conformance_test.mbt), [coverage_audit_test.mbt](./coverage_audit_test.mbt), [scripts/verify_conformance.mjs](./scripts/verify_conformance.mjs)

## License and Provenance

Licensed under the Apache License 2.0 ([LICENSE](./LICENSE)).

All source files and test suites in the current repository tree and published packages are original MoonBit code written under Apache-2.0, with no source code or test files copied from Grafana Tempo. See [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md) for full specification references.

Historical note: commits `db9ab32` and `941f6c3` previously contained a test file ported from Grafana Tempo `v2.9.5` (`AGPL-3.0-only`). That file was deleted in `7133233` and is not part of the current source tree or any published package; it remains under its original `AGPL-3.0-only` license in those historical revisions.
