# Grafana Tempo v2.9.5 Conformance Report

MoonTraceQL (`v0.3.0`) targets full language compatibility with Grafana Tempo `v2.9.5` TraceQL v2 across lexing, grammar, operator precedence, static validation, spanset and structural evaluation, OTLP attribute matching, two-stage TraceQL Metrics, and query hints.

This document records the exact compatibility scope, every difference resolved between `v0.2.0` and `v0.3.0`, black-box differential verification counts against real Grafana Tempo `v2.9.5`, strict mode enforcement (`E007`), and architectural boundaries.

## Compatibility Endpoint

The compatibility target for MoonTraceQL is the complete Grafana Tempo `v2.9.5` TraceQL v2 query language running against in-memory OpenTelemetry OTLP/JSON and Collector NDJSON trace stores.

- Default mode executes all valid Grafana Tempo `v2.9.5` TraceQL queries identically to Tempo `v2.9.5` while also allowing optional MoonTraceQL extensions (`parent`, `parent.*`, `childCount`, scalar-to-scalar arithmetic/pipelines, hex literals, and `by(...)` with more than 7 attributes).
- Strict Tempo mode (`strict_tempo=true`, CLI `--strict-tempo`, or the Playground checkbox) rejects every optional extension with static diagnostic `E007`, restricting accepted queries strictly to the Grafana Tempo `v2.9.5` language surface.

## Clause-by-Clause Conformance Matrix

| Area | Tempo v2.9.5 Behavior | Status in v0.3.0 | Verification Suite |
| :--- | :--- | :--- | :--- |
| Unquoted attribute identifiers | Contiguous keys after `.` or `<scope>.` accept `/`, `-`, `+`, `*`, `%`, `:`, `_`, `.`, and leading digits after a scope prefix (e.g. `resource.app.kubernetes.io/name`, `.a+1`, `span.1abc`), while whitespace separates arithmetic (`.a + 1`). | Aligned | `tempo_v295_conformance_test.mbt`, `verify_conformance.mjs` (#18), 5,200-query differential run |
| Precedence (`-` vs `^`, `&&` vs `\|\|`) | Exponentiation binds tighter than unary `-` (`-2 ^ 2 = -4`, `(-2) ^ 2 = 4`, `2 ^ -1 = 0.5`, right-associative `2 ^ 3 ^ 2 = 512`). Logical `&&` and `\|\|` share equal precedence and associate left-to-right in both field and spanset expressions. | Aligned | `tempo_v295_conformance_test.mbt`, `traceql_v2_spec_test.mbt`, 5,200-query differential run |
| `nil` grammar and chained comparisons | `{ .attr = nil }` is rejected at parse time; `nil = nil` and `nil != nil` evaluate to `false`; `x != nil` and `nil != x` test existence; chained comparisons after `nil !=` (`nil != .a = true`, `nil != (.a + .b)`) are accepted and evaluated left-to-right. | Aligned | `tempo_v295_conformance_test.mbt`, `traceql_v2_spec_test.mbt`, 5,200-query differential run |
| Scalar filter literal grammar | Scalar filters (`count()`, `avg()`, `min()`, `max()`, `sum()`) accept only numeric or duration literals; string and boolean literals such as `max(name) = "foo"` or `count() > "many"` fail at parse time. | Aligned | `tempo_v295_conformance_test.mbt`, `linter/linter_test.mbt`, 5,200-query differential run |
| Regex (`=~`, `!~`) | Full-string anchored matching (`^...$`) with single-line mode `(?s)` enabled by default (`.` matches newlines unless `(?-s)` is specified), Go/RE2 inline flags `(?imsU)` / `(?-imsU)` / `(?flags:...)`, named groups, POSIX and Unicode classes, bounded linear-time Thompson NFA. | Aligned | `tempo_v295_conformance_test.mbt`, `regex/regex_edge_test.mbt`, `regex/redos_test.mbt` |
| Empty string intrinsics | Unset `statusMessage`, `instrumentation:name`, and `instrumentation:version` resolve to `""` (empty string) rather than `nil`. | Aligned | `tempo_v295_conformance_test.mbt`, 5,200-query differential run |
| Boolean logic with `nil` / non-bool | Non-boolean filter expressions evaluate to falsy; `!` on `nil` yields `nil` (non-matching); `&&` and `\|\|` evaluate both operands and return `false` when either side is `nil` or non-boolean (`Nil \|\| true` is `false`, `(Nil \|\| Nil) \|\| true` is `true`, `!(Nil \|\| true)` is `true`). | Aligned | `tempo_v295_conformance_test.mbt`, 5,200-query differential run |
| Multi-event, multi-link, and `arrayValue` | Existential ANY matching across all comparison operators (`=`, `!=`, `=~`, `!~`, `<`, `<=`, `>`, `>=`) in forward and symmetric directions. Empty `event:name`, `link:traceID`, and `link:spanID` arrays return `nil` on comparison, matching Tempo's empty `TypeStringArray` behavior. | Aligned | `tempo_v295_conformance_test.mbt`, `stress_test.mbt`, 5,200-query differential run |
| Structural operators and orphan spans | All 15 structural operators (`>>`, `>`, `<<`, `<`, `~`, negated `!` forms, bilateral `&` forms) plus spanset `&&` / `\|\|`, `by(...)`, `coalesce()`, `select(...)`, and parenthesized spanset pipelines. Orphan spans whose `parentSpanId` is missing from the trace receive `(0, 0, 0)` for `(nestedSetLeft, nestedSetRight, nestedSetParent)` and do not participate in positive rooted structural edges. | Aligned | `tempo_v295_conformance_test.mbt`, `tempo_conformance_test.mbt`, 5,200-query differential run |
| TraceQL Metrics and Log2 bucketing | All 9 first-stage functions (`rate`, `count_over_time`, `avg_over_time`, `min_over_time`, `max_over_time`, `sum_over_time`, multi-quantile `quantile_over_time`, `histogram_over_time`, `compare`) plus second-stage `topk`/`bottomk` and `with(...)` hints (`sample`, `trace_sample`, `span_sample`, `exemplars`, `most_recent`). Duration metrics report values in seconds; `histogram_over_time` uses Tempo's `Log2Bucketize` (`2^ceil(log2(v))` for `v >= 2`, scaled by `1e-9` for durations); `quantile_over_time` uses Tempo's Log2 exponential-bucket interpolation `(upper / 2) * 2^((max(1, ceil(p * N)) - cum) / count)`. | Aligned | `tempo_v295_conformance_test.mbt`, `conformance_test.mbt`, 60-query metrics differential run |
| Resource and safety guards | Parser recursion depth cap (`MAX_PARSE_DEPTH = 128`), bounded Thompson NFA (`MAX_PATTERN_LEN = 4096`, `MAX_GROUP_DEPTH = 64`, `MAX_NFA_INSTRUCTIONS = 8192`, `MAX_EMIT_STEPS = 16384`), range bucket cap (`MAX_RANGE_BUCKETS = 1024`), iterative Euler-tour indexing, strict OTLP 32/16-hex ID mode, lossless 64-bit integer parsing. | Enforced | `tempo_v295_conformance_test.mbt`, `regex/redos_test.mbt`, `verify_conformance.mjs` |

## Previously Open v0.2.0 Differences Now Closed in v0.3.0

All 11 syntax, validation, runtime, and metrics discrepancies documented under `Known Differences` in `v0.2.0` have been resolved:

1. Unary negation vs exponentiation precedence (`-2 ^ 2 = -4`, `2 ^ -1 = 0.5`).
2. Unquoted contiguous attribute keys containing `/`, `+`, `-`, `*`, `%`, `:`, and leading digits after scope prefixes (`resource.app.kubernetes.io/name`, `.a+1`, `span.1abc`).
3. Chained comparisons after `nil !=` (`nil != .a = true`, `nil != (.a + .b)`).
4. Parse-time rejection of non-numeric scalar filter literals (`max(name) = "foo"`, `count() > "many"`).
5. Default single-line regex mode `(?s)` with `.` matching newlines unless `(?-s)` is active.
6. Empty `statusMessage`, `instrumentation:name`, and `instrumentation:version` resolving to `""` rather than `nil`.
7. Multi-event and multi-link `!=` / `!~` existential matching and empty intrinsic array `nil` semantics.
8. Strict boolean `&&` / `||` / `!` evaluation with `nil` and non-boolean operands.
9. Orphan span `(0, 0, 0)` nested-set coordinates and exclusion from positive structural joins.
10. Duration metrics reported in seconds instead of nanoseconds.
11. `histogram_over_time` and `quantile_over_time` aligned to Tempo `v2.9.5` power-of-2 Log2 bucketing and exponential-bucket quantile interpolation.

## Black-Box Differential Audit Ledger (vs. Real Grafana Tempo v2.9.5)

Verification was executed against a locally compiled Grafana Tempo `v2.9.5` Go black-box oracle (kept strictly outside this repository; zero Tempo source or test code is copied into this repository).

| Audit Suite | Reference Oracle | Total Cases | Agreement | Notes |
| :--- | :--- | ---: | ---: | :--- |
| Search, parse, validate, precedence, regex, structural, orphan, and spanset pipeline queries | `tempo v2.9.5` `traceql.Parse` + `traceql.Validate` + `traceql.Compile` | 5,200 | 5,200 / 5,200 (100.00%) | 0 parse/validate status diffs, 0 span-match diffs across valid and invalid queries |
| Canonical formatter semantic invariance and idempotence | `eval(format(q)) == eval(q)` and `format(format(q)) == format(q)` | 5,189 | 5,189 / 5,189 (100.00%) | Run across every valid query from the 5,200-query corpus |
| TraceQL Metrics differential parity | `tempo v2.9.5` `vparquet5` WAL + `CompileMetricsQueryRange` + `AggregateModeFinal` | 60 | 60 / 60 (100.00%) | Exact numeric agreement within `< 1e-9` across `count`, `avg`, `min`, `max`, `sum`, single/multi `quantile_over_time`, `histogram_over_time`, `by(...)`, `topk`, `bottomk`, and structural+metrics |
| Native / WasmGC / Wasm / JS unit and conformance suites | Original MoonBit tests + `scripts/verify_conformance.mjs` | 142 (144 on JS) + 21 ESM checks | 100.00% | Executed with `--deny-warn` on all four compilation targets in CI |

## Strict Tempo Mode vs. Optional Extensions

| Feature | Default Mode | Strict Tempo Mode (`strict_tempo=true` / `--strict-tempo`) |
| :--- | :--- | :--- |
| All Grafana Tempo `v2.9.5` TraceQL v2 queries | Allowed | Allowed |
| `parent`, `parent.<intrinsic>`, `parent.<scope>.<attr>` | Allowed (extension) | Rejected (`E007`) |
| `childCount` intrinsic | Allowed (extension) | Rejected (`E007`) |
| Scalar-to-scalar arithmetic (`count() + 1 > 1`, `min(.a) < max(duration)`) | Allowed (extension) | Rejected (`E007`) |
| Scalar pipeline expressions (`({ ... } \| count()) = 1`) | Allowed (extension) | Rejected (`E007`) |
| Metrics `by(...)` with more than 7 attributes | Allowed (extension) | Rejected (`E007`) |

## Architectural Boundaries and Un-replicated Upstream Tempo Bugs

These items are deliberate system boundaries rather than missing language features:

- In-memory OTLP store vs. distributed Parquet storage: MoonTraceQL evaluates over loaded OTLP JSON and Collector NDJSON stores in memory (with a 1,024-bucket cap on range queries) rather than Tempo's distributed Go backend and `vparquet5` block pre-filter. Queries such as `{ !(.attr != nil) }` or `{ !(status = ok) }` evaluate cleanly per span without storage-layer block skipping.
- Upstream Tempo `v2.9.5` bugs intentionally not replicated: integer exponentiation operand reversal (`2 ^ 3` evaluates to `9` in Tempo `v2.9.5`; MoonTraceQL returns `8`), integer division-by-zero panic (MoonTraceQL returns `nil`), `select()` before an aggregate returning empty, negative integer `avg()` anomalies, `Static.Add(nil, nil)` returning a non-nil sentinel in `nil != (.a + .b)`, whole-trace `got TypeNil` aborts on `!nullable_bool`, and bilateral `&>>`/`&<<` omitting participating spans.
- Regex engine scope: bounded Thompson NFA covers Go/RE2 constructs used in TraceQL without exponential backtracking, and intentionally omits non-regular PCRE backreferences and lookaround assertions.
- Input wire formats: supports OpenTelemetry OTLP/JSON, Collector NDJSON, Jaeger JSON (`data[]` + `processes`), and Zipkin v2 span arrays (flat and nested `/api/v2/traces`) via `parse_traces_auto`.
