# Grafana Tempo v2.9.5 Conformance Report

MoonTraceQL (`v0.3.1`) targets complete language compatibility with Grafana Tempo `v2.9.5` TraceQL across lexing, grammar, operator precedence, static validation, spanset and structural evaluation, OTLP attribute matching, two-stage TraceQL Metrics, and query hints.

This report documents the compatibility endpoint, every `v0.2.0` item closed in `v0.3.x`, black-box differential verification counts under `strict_tempo=true`, Go RE2 regex parity, strict mode vs optional extensions, execution-model boundaries, and upstream Tempo `v2.9.5` implementation notes.

## Compatibility Endpoint

The compatibility target is the complete Grafana Tempo `v2.9.5` TraceQL language surface running against in-memory OpenTelemetry OTLP, Jaeger JSON, and Zipkin v2 trace stores.

- Strict Tempo mode (`strict_tempo=true`, CLI `--strict-tempo`, or the Playground checkbox) rejects every optional MoonTraceQL extension with static diagnostic `E007`, restricting accepted queries strictly to the Grafana Tempo `v2.9.5` language surface.
- Default mode executes all valid Grafana Tempo `v2.9.5` TraceQL queries with identical semantics (none of the optional extensions collide with valid Tempo `v2.9.5` syntax or intrinsics) while also permitting opt-out extensions (`parent`, `parent.*`, `childCount`, scalar-to-scalar arithmetic/pipelines, hex literals, and `by(...)` with more than 7 attributes).

## Clause-by-Clause Conformance Matrix

| Area | Tempo v2.9.5 Behavior | Status in v0.3.1 | Verification Suite |
| :--- | :--- | :--- | :--- |
| Spanset logical `&&` / `\|\|` and structural operators | First-class grouped spanset pipeline model (`Array[EvalSpanset]`). Both spanset-level (`{ A } && { B }`, `{ A } \|\| { B }`) and filter-level (`{ .a && .b }`) logical operators share equal precedence and associate left-to-right; spanset `&&` and `\|\|` merge deduplicated spans per spanset with zero caveats. All 15 structural operators (`>>`, `>`, `<<`, `<`, `~`, negated `!` forms, bilateral `&` forms) execute in `O(N)` per trace via precomputed Euler-tour order, `parent_index`, and sibling buckets, requiring `coalesce()` before joining multi-spanset groups. | Aligned | `tempo_conformance_test.mbt`, `property_and_edge_test.mbt` (450 random-tree brute-force oracle checks), 5,189-query differential suite |
| Unquoted attribute identifiers | Contiguous keys after `.` or `<scope>.` accept `/`, `-`, `+`, `*`, `%`, `:`, `_`, `.`, and leading digits after a scope prefix (`resource.app.kubernetes.io/name`, `.a+1`, `span.1abc`), while whitespace separates arithmetic (`.a + 1`). | Aligned | `tempo_v295_conformance_test.mbt`, `verify_conformance.mjs` (#21), 5,189-query differential suite |
| Precedence (`-` vs `^`, `&&` vs `\|\|`) | Exponentiation binds tighter than unary `-` (`-2 ^ 2 = -4`, `(-2) ^ 2 = 4`, `2 ^ -1 = 0.5`, right-associative `2 ^ 3 ^ 2 = 512`). | Aligned | `tempo_v295_conformance_test.mbt`, `traceql_v2_spec_test.mbt`, 5,189-query differential suite |
| `nil` grammar and chained comparisons | `{ .attr = nil }` is rejected at parse time; `nil = nil` and `nil != nil` evaluate to `false`; `x != nil` and `nil != x` test existence; chained comparisons after `nil !=` (`nil != .a = true`, `nil != (.a + .b)`) evaluate left-to-right. | Aligned | `tempo_v295_conformance_test.mbt`, 5,189-query differential suite, 260-query negative suite |
| Scalar filter literal grammar | Scalar filters (`count()`, `avg()`, `min()`, `max()`, `sum()`) accept only numeric or duration literals; string and boolean literals (`max(name) = "foo"`, `count() > "many"`) fail at parse time. | Aligned | `tempo_v295_conformance_test.mbt`, `linter/linter_test.mbt`, 260-query negative suite |
| Regex (`=~`, `!~`) vs Go `regexp` (RE2) | Full-string anchored matching (`^...$`) with single-line mode `(?s)` enabled by default (matching Tempo/PromQL; use `(?-s)` to keep `.` from crossing newlines). Matches Go RE2 linear-time regular semantics: inline/scoped flags `(?imsU)`/`(?-imsU)`/`(?flags:...)`, named groups `(?P<name>...)`, `\A`/`\z`/`\b`/`\B`, `\Q...\E`, `\xHH`/`\x{...}`, POSIX classes `[[:alpha:]]`..`[[:xdigit:]]`, Unicode classes `\p{...}`/`\P{...}`, and rejects non-regular PCRE backreferences (`\1`) and lookaround (`(?=...)`) just as Go RE2 does. | Aligned | `regex/regex_edge_test.mbt`, `regex/redos_test.mbt`, 520-case Go RE2 differential suite |
| Empty string intrinsics | Unset `statusMessage`, `instrumentation:name`, and `instrumentation:version` resolve to `""` rather than `nil`. | Aligned | `tempo_v295_conformance_test.mbt`, 5,189-query differential suite |
| Boolean logic with `nil` / non-bool | Non-boolean filter expressions evaluate to falsy; `!` on `nil` yields `nil` (non-matching); `&&` and `\|\|` evaluate both operands and return `false` when either side is `nil` or non-boolean (`Nil \|\| true` is `false`, `(Nil \|\| Nil) \|\| true` is `true`, `!(Nil \|\| true)` is `true`). | Aligned | `tempo_v295_conformance_test.mbt`, 5,189-query differential suite |
| Multi-event, multi-link, and `arrayValue` | Existential ANY matching across all comparison operators (`=`, `!=`, `=~`, `!~`, `<`, `<=`, `>`, `>=`) in forward and symmetric directions. Empty `event:name`, `link:traceID`, and `link:spanID` arrays return `nil` on comparison. | Aligned | `tempo_v295_conformance_test.mbt`, `stress_test.mbt`, 5,189-query differential suite |
| Orphan spans and nested-set intrinsics | All 20 documented Tempo `v2.9.5` intrinsics (`span:*`, `trace:*`, `event:*`, `link:*`, `instrumentation:*`, `nestedSetLeft`, `nestedSetRight`, `nestedSetParent`). Orphan spans (missing or cyclic `parentSpanId`) receive `(0, 0, 0)` for `(nestedSetLeft, nestedSetRight, nestedSetParent)` and do not participate in positive rooted structural edges. | Aligned | `tempo_v295_conformance_test.mbt`, `property_and_edge_test.mbt`, 5,189-query differential suite |
| Two-stage TraceQL Metrics and query hints | All 9 first-stage functions (`rate`, `count_over_time`, `avg_over_time`, `min_over_time`, `max_over_time`, `sum_over_time`, single/multi `quantile_over_time`, `histogram_over_time`, `compare`), second-stage `topk`/`bottomk`, and `with(...)` hints (`sample`, `trace_sample`, `span_sample`, `exemplars`, `most_recent`). Duration metrics report in seconds; `histogram_over_time` uses power-of-2 logarithmic bucketing (`2^ceil(log2(v))` for `v >= 2`, scaled by `1e-9` for durations); `quantile_over_time` interpolates exponentially between consecutive non-empty bucket bounds (`lower * (upper / lower)^((max(1, ceil(p * N)) - cum) / count)`, with `lower = upper / 2` for the first bucket). | Aligned | `tempo_v295_conformance_test.mbt`, `conformance_test.mbt`, 260-query metrics differential suite |
| Resource limits and safety bounds | Parser depth cap (`MAX_PARSE_DEPTH = 128`), bounded Thompson NFA (`MAX_PATTERN_LEN = 4096`, `MAX_GROUP_DEPTH = 64`, `MAX_NFA_INSTRUCTIONS = 8192`, `MAX_EMIT_STEPS = 16384`), configurable `@engine.EvalLimits` (`max_traces`, `max_spans_per_trace`, `max_metric_series`, `max_range_buckets` default 1,024), iterative Euler-tour indexing. See [RESOURCE_LIMITS.md](./RESOURCE_LIMITS.md). | Enforced | `property_and_edge_test.mbt`, `regex/redos_test.mbt` |

## Black-Box Differential Audit Ledger (Executed Under `strict_tempo=true`)

All differential checks below were executed externally against a locally compiled Grafana Tempo `v2.9.5` binary and Go's standard library `regexp` (RE2) engine (kept strictly outside this repository; zero Tempo source or test files exist in this repository). The conformance corpus covers spec-compliant TraceQL behavior and excludes the 4 confirmed upstream Tempo `v2.9.5` implementation bugs noted below, which are verified separately.

| Audit Suite | Reference Oracle | Total Cases | Agreement | Exact Accounting Notes |
| :--- | :--- | ---: | ---: | :--- |
| Valid search, parse, validate, precedence, structural, orphan, and spanset pipeline queries | Tempo `v2.9.5` (`traceql.Parse` + `Validate` + `Compile`) under `strict_tempo=true` | 5,189 | 5,189 / 5,189 (100.00%) | 0 status diffs, 0 span-match diffs across valid spec conformance corpus |
| Canonical formatter semantic invariance and idempotence | `eval(format(q)) == eval(q)` and `format(format(q)) == format(q)` under `strict_tempo=true` | 5,189 | 5,189 / 5,189 (100.00%) | Exact 1:1 match with all 5,189 valid queries above (0 dropped queries) |
| Negative and invalid query rejection parity | Tempo `v2.9.5` parse/validate/metrics rejection vs MoonTraceQL `strict_tempo=true` | 260 | 258 / 260 (99.23%) | Covers syntax errors, `= nil`, non-numeric scalar filters, invalid RE2, type errors, `by(...) > 7`, and all `E007` extensions. The only 2 diffs are `{} \| count_over_time() by (childCount)` and `{} \| avg_over_time(childCount)`, where Tempo rejects `childCount` in search yet omits validation in metrics (returning empty), while MoonTraceQL `strict_tempo=true` rejects `childCount` consistently with `E007`. |
| TraceQL Metrics numeric parity | Tempo `v2.9.5` (`vparquet5` WAL + `CompileMetricsQueryRange` + `AggregateModeFinal`) under `strict_tempo=true` | 260 | 260 / 260 (100.00%) | Exact numeric agreement within `< 1e-9` across all metric functions, single/multi quantiles (including non-adjacent power-of-2 bucket gaps), Log2 histograms, multi-label `by(...)`, `topk`/`bottomk`, and structural+metrics |
| Go RE2 regex parity | Go stdlib `regexp.Compile("^(?s:" + pat + ")$")` vs MoonTraceQL Thompson NFA | 520 | 520 / 520 (100.00%) | Covers flags `(?imsU)`, `(?-s)`, `(?i:...)`, `(?P<name>...)`, `\p{L}`/`\p{Han}`/`\P{N}`, POSIX classes, `\b`/`\B`/`\A`/`\z`, `\Q...\E`, `\x{...}`, and invalid syntax / PCRE backreference (`\1`) / lookaround rejections |
| In-repo CI unit, conformance, and randomized property tests | `moon test --deny-warn` on 4 targets x Linux/Windows push CI (`ci.yml`, plus optional `ci-macos.yml`) + `scripts/verify_conformance.mjs` | 146 (148 JS) + 21 ESM | 100.00% | Includes 2 JS-only `web/bridge_test.mbt` tests (146 + 2 = 148 on JS), 450 randomized structural operator oracle checks (30 random multi-root/orphan trees x 15 operators), and 40 formatter round-trip invariants |

## Strict Tempo Mode vs. Optional Extensions

| Feature | Default Mode | Strict Tempo Mode (`strict_tempo=true` / `--strict-tempo`) |
| :--- | :--- | :--- |
| All Grafana Tempo `v2.9.5` TraceQL queries | Allowed | Allowed |
| `parent`, `parent.<intrinsic>`, `parent.<scope>.<attr>` | Allowed (extension) | Rejected (`E007`) |
| `childCount` intrinsic | Allowed (extension) | Rejected (`E007`) |
| Scalar-to-scalar arithmetic (`count() + 1 > 1`, `min(.a) < max(duration)`) | Allowed (extension) | Rejected (`E007`) |
| Scalar pipeline expressions (`({ ... } \| count()) = 1`) | Allowed (extension) | Rejected (`E007`) |
| Metrics `by(...)` with more than 7 attributes | Allowed (extension) | Rejected (`E007`) |

## Upstream Tempo v2.9.5 Implementation Notes

On these 4 confirmed implementation bugs in Grafana Tempo `v2.9.5`, MoonTraceQL follows the TraceQL specification (tested separately from the 5,189-query corpus):

| Pattern | Observed Tempo v2.9.5 Behavior (Upstream Reference) | MoonTraceQL Behavior (Spec-Intended) |
| :--- | :--- | :--- |
| Integer exponentiation (`2 ^ 3`, `(-2) ^ 2`) | Swaps operands in integer pow (`2 ^ 3` evaluates to `9`, `(-2) ^ 2` evaluates to `1`), while float `2.0 ^ 3.0` evaluates to `8.0` (fixed upstream in Grafana Tempo PR `#8241`) | Evaluates `2 ^ 3 = 8`, `(-2) ^ 2 = 4`, `2 ^ -1 = 0.5` consistently for integer and float operands |
| Integer division or modulo by zero (`1 / 0`) | Triggers Go integer divide-by-zero runtime panic (fixed upstream in Grafana Tempo issue `#6579`) | Evaluates safely to `nil` (non-matching) without crashing |
| Negative integer `avg()` | Converts negative signed sums as unsigned `uint64` before dividing, yielding `~1.8e19` (tracked upstream in Grafana Tempo issue `#8621` / PR `#8683`) | Computes exact signed floating-point mean across all integer and float samples |
| Bilateral `&>>` / `&<<` union operators | Omits participating spans on certain branching trees or when disconnected/orphan spans precede matches | Returns all participating LHS and RHS spans (verified against brute-force parent-walk oracle on 30 random trees) |

## Storage and Execution Architecture Boundaries

These are non-language system boundaries inherent to a portable single-node library and browser engine:

- In-memory trace store vs. distributed cluster storage: MoonTraceQL evaluates over loaded in-memory trace stores with configurable `@engine.EvalLimits` (default `1,024` range buckets, `100,000` traces/spans, `10,000` series) rather than Tempo's distributed Go backend and `vparquet5` columnar block pre-filter. Per-span negation such as `{ !(.attr != nil) }` or `{ !(status = ok) }` evaluates cleanly without storage-layer block skipping.
- Text wire formats vs. binary OTLP/Protobuf: imports OpenTelemetry OTLP/JSON, Collector NDJSON, Jaeger JSON (`data[]` + `processes`), and Zipkin v2 span arrays (flat and nested `/api/v2/traces`). Binary OTLP/Protobuf wire decoding is out of scope for `v0.3.x`.
- Structured `AnyValue` mapping: preserves `arrayValue`, `kvlistValue`, `bytesValue`, and exact 64-bit `intValue` on import and projection; TraceQL predicates match scalar and `arrayValue` elements, while `kvlistValue` and `bytesValue` support exact equality, `!= nil` existence checks, and JSON projection.
- Bounded Thompson NFA resource caps: matches Go RE2 regular syntax within explicit caps (`MAX_PATTERN_LEN=4096`, `MAX_NFA_INSTRUCTIONS=8192`, `MAX_GROUP_DEPTH=64`) to guarantee linear-time execution without exponential backtracking.
