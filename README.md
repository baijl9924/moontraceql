# MoonTraceQL (`baijl9924/moontraceql`, v0.3.1)

Pure-MoonBit TraceQL query engine aligned with Grafana Tempo `v2.9.5` language semantics for OpenTelemetry OTLP, Jaeger JSON, and Zipkin v2 traces. Bundles a static semantic validator and linter (`--strict-tempo`), canonical formatter, reusable `CompiledQuery` API, bounded Go RE2-compatible Thompson NFA regex engine, configurable `EvalLimits`, cross-trace `span.links` lookup, critical-path analyzer, trace latency diff tool, cross-target CLI, and browser playground. Zero external dependencies beyond `moonbitlang/core`, zero C FFI, compiling cleanly to `wasm-gc`, `wasm`, `js`, and `native`.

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

MoonTraceQL `v0.3.1` delivers complete language compatibility with Grafana Tempo `v2.9.5` TraceQL across lexing, grammar, precedence, static validation, spanset and structural execution (including both spanset-level `{ A } && { B }` and filter-level boolean `&&` with zero caveats), OTLP `arrayValue` matching, two-stage TraceQL Metrics, and query hints. All 11 grammar, lexing, runtime, and metrics differences open in `v0.2.0` are resolved and verified via external black-box differential runs under `strict_tempo=true` (full ledger and separate upstream-defect quarantine table in [CONFORMANCE.md](./CONFORMANCE.md)):

- Valid search, parse, and validation parity (`strict_tempo=true`, bug-free conformance corpus): `5,189 / 5,189` (`100.00%`, 0 status diffs, 0 span-match diffs).
- Canonical formatter semantic invariance and idempotence (`strict_tempo=true`): `5,189 / 5,189` (`100.00%`, exact 1:1 coverage of all valid queries).
- Negative and invalid rejection parity (`strict_tempo=true`): `258 / 260` (`99.23%`; the only 2 differences are `childCount` inside metrics clauses, which Tempo `v2.9.5` rejects in search yet forgets to reject in metrics while MoonTraceQL `strict_tempo=true` rejects consistently with `E007`).
- TraceQL Metrics numeric parity (`strict_tempo=true`, `< 1e-9` tolerance): `260 / 260` (`100.00%`) across `count_over_time`, `avg_over_time`, `min_over_time`, `max_over_time`, `sum_over_time`, single and multi-quantile `quantile_over_time` (including non-adjacent power-of-2 bucket gaps), `histogram_over_time`, `by(...)`, `topk`, `bottomk`, and structural+metrics.
- Go `regexp` (RE2) differential parity: `520 / 520` (`100.00%`) across flags `(?imsU)`, `(?-s)`, `(?i:...)`, `(?P<name>...)`, `\p{...}`/`\P{...}`, POSIX classes, `\b`/`\B`/`\A`/`\z`, `\Q...\E`, `\x{...}`, and invalid syntax / PCRE backreference (`\1`) / lookaround rejections.

| Area | Implemented Behavior | Operational Notes |
| :--- | :--- | :--- |
| Spanset model and structural operators | First-class grouped spanset pipeline model (`Array[EvalSpanset]`). Both spanset-level (`{ A } && { B }`, `{ A } \|\| { B }`) and filter-level (`{ .a && .b }`) logical operators share equal precedence and associate left-to-right; spanset `&&` and `\|\|` merge deduplicated spans per spanset with zero remaining differences vs Tempo `v2.9.5`. All 15 structural operators (`>>`, `>`, `<<`, `<`, `~`, negated `!`, bilateral `&`) execute in `O(N)` per trace via Euler-tour order, `parent_index`, and sibling buckets, requiring `coalesce()` before joining multi-spanset groups. | Verified in CI via 450 randomized structural cross-checks (30 random multi-root/orphan trees x 15 operators) against an independent brute-force parent-walk reference oracle. Orphan and cyclic-parent spans receive `(0, 0, 0)` for `(nestedSetLeft, nestedSetRight, nestedSetParent)` and do not participate in positive rooted structural edges. |
| Intrinsics, scopes, lexing, and precedence | All 20 Tempo `v2.9.5` intrinsics, 6 attribute scopes, unquoted contiguous attribute identifiers with `/`, `-`, `+`, `*`, `%`, `:`, and scope-prefixed digits (`resource.app.kubernetes.io/name`, `.a+1`, `span.1abc`), Prometheus duration units (`ns` to `y`), leading- and trailing-dot floats (`.5`, `.95`, `1.`), exponentiation binding tighter than unary `-` (`-2 ^ 2 = -4`, `2 ^ -1 = 0.5`), chained comparisons after `nil !=` (`nil != .a = true`), and forward/symmetric OTLP `arrayValue` and multi-event/link existential matching. | Unset `statusMessage`, `instrumentation:name`, and `instrumentation:version` resolve to `""`. Missing attributes and type mismatches evaluate to `false` under `!=`/`=~`/`!~`. `!` on `nil` yields `nil`, and `&&`/`\|\|` return `false` if either operand is `nil` or non-boolean. `{ .attr = nil }` and non-numeric scalar filter literals (`count() > "many"`) fail at parse time. |
| TraceQL Metrics and query hints | Two-stage metrics pipeline in snapshot and time-bucketed range (`execute_range`, `--step`, `--empty-buckets <auto\|null\|zero>`) modes: all 9 first-stage functions (`rate`, `count_over_time`, `avg_over_time`, `min_over_time`, `max_over_time`, `sum_over_time`, multi-quantile `quantile_over_time`, `histogram_over_time`, `compare`), second-stage `topk(N)` and `bottomk(N)`, and trailing `with (...)` hints (`sample`, `trace_sample`, `span_sample`, `exemplars`, `most_recent`). | Duration metrics report values in seconds; `histogram_over_time` uses power-of-2 logarithmic bucketing (`2^ceil(log2(v))` for `v >= 2`, scaled by `1e-9` for durations); `quantile_over_time` interpolates exponentially between consecutive non-empty bucket bounds matching Tempo `v2.9.5`. Sampling hints apply only to metrics queries. |
| Regex (`=~`, `!~`) | Full-string anchored matching (`^...$`) with single-line mode `(?s)` enabled by default (matching Tempo/PromQL; use `(?-s)` to keep `.` from crossing newlines). Bounded linear-time Thompson NFA matching Go RE2 regular semantics (rejecting PCRE backreferences and lookaround just as Go RE2 does). | Enforces `MAX_PATTERN_LEN=4096`, `MAX_GROUP_DEPTH=64`, `MAX_NFA_INSTRUCTIONS=8192`, `MAX_EMIT_STEPS=16384`. Verified `520/520` against Go stdlib `regexp`. |
| Strict mode, compiled queries, and limits | `strict_tempo=true` (CLI `--strict-tempo`, Playground toggle) rejects optional extensions (`parent`, `parent.*`, `childCount`, scalar-to-scalar arithmetic/pipelines, `by(...)` > 7 attributes) with `E007`. `compile_query` + `execute_compiled` / `execute_range_compiled` cache the pipeline plan and compiled Thompson NFA regexes across stores. Configurable `@engine.EvalLimits` caps traces, spans per trace, metric series, and range buckets (see [RESOURCE_LIMITS.md](./RESOURCE_LIMITS.md)). | Parser enforces `MAX_PARSE_DEPTH = 128`. Unified `execute()` runs `parse -> lint -> compile -> eval`, rejecting `E001-E007`. Both CLIs reject unknown `--flags` with exit code 1. |
| Trace importers and diagnostics | Auto-detects OpenTelemetry OTLP/JSON (`ExportTraceServiceRequest`, batch arrays, flat `spans`), Collector NDJSON, Jaeger JSON (`data[]` + `processes` + `CHILD_OF`/`FOLLOWS_FROM`), and Zipkin v2 span arrays (flat and nested `/api/v2/traces`) via `parse_traces_auto` / `parse_otlp_auto`. Preserves exact 64-bit integers and structured `AnyValue`, resolves cross-trace `span.links` (`resolve_trace_links`, CLI `links`), and provides `O(k log k)` critical-path analysis, ASCII/JSON waterfalls, two-trace latency diffing, and shareable Playground URLs. | Pass `strict=true` or `--strict` to enforce W3C/OTLP 32-hex `traceId` and 16-hex `spanId` validation (verified against `examples/otel_collector_strict.json`, `examples/jaeger_trace.json`, and `examples/zipkin_v2_spans.json`). |

### Quarantined Upstream Tempo v2.9.5 Defects and Architecture Boundaries

Full tables are documented in [CONFORMANCE.md](./CONFORMANCE.md) and [RESOURCE_LIMITS.md](./RESOURCE_LIMITS.md):

- Quarantined upstream Tempo `v2.9.5` implementation defects (verified separately from the 5,189-query conformance corpus and intentionally not replicated): integer exponentiation operand reversal (`2 ^ 3 = 9`), integer division-by-zero panic, `select()` before an aggregate returning empty, negative integer `avg()` anomalies, and bilateral `&>>`/`&<<` omitting participating spans.
- Storage and wire-format boundaries: single-node in-memory engine with configurable `@engine.EvalLimits` (default `1,024` range buckets) rather than Tempo's distributed Go backend and `vparquet5` block pre-filter; supports text trace formats (OTLP JSON/NDJSON, Jaeger JSON, Zipkin v2) rather than binary OTLP/Protobuf.

## Architecture

| Package | Responsibility |
| :--- | :--- |
| `model` | OpenTelemetry `Span`/`Trace`/`TraceStore` model, iterative Euler-tour index (`dfs_order`, `nestedSetLeft`/`Right`/`Parent` with `(0,0,0)` orphan/cyclic semantics), and strict/lenient OTLP JSON, Collector NDJSON, Jaeger JSON, and Zipkin v2 importers |
| `regex` | Bounded Go RE2-compatible Thompson NFA regex engine (`dot_matches_nl`, flags `(?imsU)`, boundaries, POSIX/Unicode classes, backreference rejection, instruction/depth/length limits) |
| `lexer` | Source-spanned TraceQL lexer (compound and Prometheus durations, leading/trailing-dot floats, bilateral structural operators, scoped intrinsics, raw backtick strings) |
| `ast` | TraceQL AST (`SpansetExpr`, `ScalarExpr`, `PipelineStage`, `MetricFunc`, `MetricsSecondStageOp`, `QueryHint`) and canonical formatter (`format_query`, `format_duration_exact`) |
| `parser` | Depth-guarded recursive-descent and Pratt parser covering Tempo `v2.9.5` TraceQL grammar with `^~~~` caret error diagnostics |
| `linter` | Static type checking, regex pre-validation, strict Tempo `v2.9.5` enforcement (`E001-E007`), and query lints (`W001-W006`, `H001`) |
| `engine` | Grouped spanset pipeline executor, `PreparedQuery` plan/regex caching, `EvalLimits`, `O(N)` structural joins, OTLP `arrayValue` matching, Tempo `v2.9.5` logarithmic two-stage metrics (`compare`, `topk`/`bottomk`, `with(...)` hints), cross-trace `span.links` resolution, critical-path analyzer, ASCII waterfall, and trace diff |
| `cmd/main` | Cross-target CLI (`demo`, `stats`, `query`, `links`, `diff`, `lint`, `fmt`, `waterfall`, `--strict`, `--strict-tempo`, `--json`, `--file` on JS) |
| `cmd/cli` | Native/Wasm file CLI using stdlib `moonbitlang/core/async/fs` (zero C FFI) |
| `web` | MoonBit `foreign_library` (`#export_name`) with cached `TraceStore`, single-pass AST reuse, strict Tempo options, cross-trace link resolution, and on-demand waterfall JSON powering `docs/` |

## Installation and Local Verification

Requires the MoonBit toolchain (`moon` / `moonc v1.0.0-rc3+`).

Add as a library dependency via `mooncakes.io`:

```bash
moon add baijl9924/moontraceql
```

Or clone and run the full local verification gate (mirrored across `ubuntu-latest` and `windows-latest` on every push in `ci.yml`, plus scheduled/manual macOS verification in `ci-macos.yml`):

```bash
git clone https://github.com/baijl9924/moontraceql.git
cd moontraceql

# Format check, .mbti freshness check, static check, and full test suite across all 4 targets
moon fmt --check
moon info && git diff --exit-code -- '**/*.mbti'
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
- `quantile_over_time(duration, 0.95)` on 1,020 spans (Tempo power-of-2 bucket quantile): `2.65 ms` Native / `5.94 ms` JS
- `CompiledQuery` reuse (pre-compiled regex + plan, 1,020 spans): `3.59 ms` Native / `6.57 ms` JS
- Critical-path bottleneck analysis on 102-span trace: `60.94 us` Native / `119.50 us` JS
- Thompson NFA `(a?){25}a{25}` on `a^25`: `60.89 us` Native / `76.39 us` JS

## Documentation and Examples

- Executable library doc-tests: [README.mbt.md](./README.mbt.md) (executed by `moon test`)
- Grafana Tempo `v2.9.5` conformance ledger: [CONFORMANCE.md](./CONFORMANCE.md)
- Resource limits and safety bounds: [RESOURCE_LIMITS.md](./RESOURCE_LIMITS.md)
- Release benchmarks: [BENCHMARKS.md](./BENCHMARKS.md)
- Release history: [CHANGELOG.md](./CHANGELOG.md)
- Provenance and third-party notices: [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md)
- Sample datasets and workflows: [examples/microservices_and_agent_otlp.json](./examples/microservices_and_agent_otlp.json), [examples/collector_export.ndjson](./examples/collector_export.ndjson), [examples/otel_collector_strict.json](./examples/otel_collector_strict.json), [examples/jaeger_trace.json](./examples/jaeger_trace.json), [examples/zipkin_v2_spans.json](./examples/zipkin_v2_spans.json), [examples/otel_sdk_workflow.md](./examples/otel_sdk_workflow.md), [examples/queries.traceql](./examples/queries.traceql)
- Specification, property, and regression tests: [tempo_v295_conformance_test.mbt](./tempo_v295_conformance_test.mbt), [property_and_edge_test.mbt](./property_and_edge_test.mbt), [traceql_v2_spec_test.mbt](./traceql_v2_spec_test.mbt), [tempo_conformance_test.mbt](./tempo_conformance_test.mbt), [conformance_test.mbt](./conformance_test.mbt), [coverage_audit_test.mbt](./coverage_audit_test.mbt), [scripts/verify_conformance.mjs](./scripts/verify_conformance.mjs)

## License and Provenance

Licensed under the Apache License 2.0 ([LICENSE](./LICENSE)).

All source files and test suites in the current repository tree and published packages are original MoonBit code written under Apache-2.0, with no source code or test files copied or translated from Grafana Tempo. See [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md) for the clean-room authorship statement and external specification notices (OTLP, Tempo TraceQL, Jaeger, Zipkin v2, Go RE2).

Historical note: commits `db9ab32` and `941f6c3` previously contained a test file ported from Grafana Tempo `v2.9.5` (`AGPL-3.0-only`). That file was deleted in `7133233` and is not part of the current source tree or any published package; it remains under its original `AGPL-3.0-only` license in those historical revisions.
