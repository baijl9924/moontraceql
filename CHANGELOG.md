# Changelog

All notable changes to MoonTraceQL (`baijl9924/moontraceql`) are documented here.

## 0.3.0

- Closed all 11 remaining Grafana Tempo `v2.9.5` syntax, validation, runtime, and metrics discrepancies:
  - Unquoted attribute paths now accept `/`, `+`, `-`, `*`, `%`, `:`, and scope-prefixed leading digits (`resource.app.kubernetes.io/name`, `.a+1`, `span.1abc`), while whitespace continues to separate arithmetic expressions.
  - Fixed unary `-` vs `^` precedence (`-2 ^ 2 = -4`, `2 ^ -1 = 0.5`, `(-2) ^ 2 = 4`) and canonical formatter round-tripping.
  - Added support for chained comparisons after `nil !=` (`nil != .a = true`, `nil != (.a + .b)`).
  - Restricted scalar filter literals to numeric and duration values during parsing, matching Tempo `v2.9.5`.
  - Enabled `(?s)` single-line dot-newline regex matching by default (`dot_matches_nl=true`), with `(?-s)` opt-out.
  - Represented unset `statusMessage`, `instrumentation:name`, and `instrumentation:version` as `""` instead of `nil`.
  - Aligned multi-event and multi-link comparisons to existential ANY semantics across all operators, with empty `event:name`/`link:traceID`/`link:spanID` arrays yielding `nil` on comparison.
  - Aligned `!`, `&&`, and `||` with Tempo `v2.9.5` strict `nil`/non-boolean semantics.
  - Assigned orphan spans `(0, 0, 0)` for `(nestedSetLeft, nestedSetRight, nestedSetParent)` and excluded them from positive rooted structural edges.
  - Aligned duration metrics to seconds and implemented Tempo `v2.9.5` power-of-2 `Log2Bucketize` histograms and Log2 exponential-bucket `quantile_over_time` interpolation.
- Added Jaeger JSON (`data[]` + `processes` + `CHILD_OF`/`FOLLOWS_FROM`) and Zipkin v2 span array importers (`parse_traces_auto`, `parse_jaeger_json`, `parse_zipkin_v2_json`), cross-trace `span.links` lookup (`resolve_trace_links`, CLI `links`), and shareable Playground URL hash state.
- Added `strict_tempo` validation mode (`E007`) across the library API (`lint_query`, `compile_query`, `execute`, `execute_range`, `query_otlp`), both CLIs (`--strict-tempo`), and the browser Playground.
- Added `CompiledQuery` (`compile_query`, `execute_compiled`, `execute_range_compiled`) and `@engine.PreparedQuery` (`@engine.compile`, `@engine.eval_prepared`, `@engine.eval_range_prepared`) to reuse parsed ASTs, pipeline plans, and pre-compiled Thompson NFA regexes across trace stores.
- Added parser recursion depth limit (`MAX_PARSE_DEPTH = 128`) and strict unknown-flag rejection in both `cmd/cli` and `cmd/main`.
- Added [CONFORMANCE.md](./CONFORMANCE.md), [CHANGELOG.md](./CHANGELOG.md), [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md), and refreshed [BENCHMARKS.md](./BENCHMARKS.md).

## 0.2.0

- Published `baijl9924/moontraceql@0.2.0` to `mooncakes.io`.
- Added full TraceQL v2 spanset pipelines (`&&`, `||`, `by(...)`, `coalesce()`), bilateral structural operators (`&>>`, `&>`, `&<<`, `&<`, `&~`), `O(N)` Euler-sweep structural joins, OTLP `arrayValue` element matching, two-stage metrics (`topk`, `bottomk`, `compare`), `with(...)` query hints, and time-bucketed range metrics.
- Fixed float formatting preservation, dynamic type mismatch comparisons, strict booleans, leading-dot floats, and plain-search sample hint handling.

## 0.1.0

- Initial pure-MoonBit TraceQL v2 lexer, parser, canonical formatter, static linter, Thompson NFA regex engine, OTLP/JSON decoder, critical-path analyzer, trace latency diff tool, CLI, and browser playground.
