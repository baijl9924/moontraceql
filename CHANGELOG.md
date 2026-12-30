# Changelog

All notable changes to MoonTraceQL (`baijl9924/moontraceql`) are documented here.

## 0.3.1

- Aligned non-adjacent power-of-2 bucket interpolation in `quantile_over_time` with Grafana Tempo `v2.9.5` (`lower * (upper / lower)^frac` using the previous non-empty bucket bound), achieving `260/260 (100.00%)` metrics parity (`< 1e-9`) under `strict_tempo=true`.
- Added Go RE2 escape validation in `regex/regex.mbt` rejecting PCRE backreferences (`\1`..`\9`) and invalid letter escapes, achieving `520/520 (100.00%)` Go `regexp` (RE2) differential parity.
- Added configurable `@engine.EvalLimits` (`max_traces`, `max_spans_per_trace`, `max_metric_series`, `max_range_buckets`) across all evaluation entry points and documented bounds in [RESOURCE_LIMITS.md](./RESOURCE_LIMITS.md).
- Added in-repo randomized structural property tests (30 random multi-root/orphan trees x all 15 structural operators against an independent brute-force parent-walk oracle) and 40 formatter round-trip invariants in `property_and_edge_test.mbt`.
- Expanded push/PR GitHub Actions CI (`ci.yml`) to `ubuntu-latest` and `windows-latest` across all 4 targets with an explicit `moon info` `.mbti` interface freshness gate, and mirrored the `.mbti` gate in the optional macOS workflow (`ci-macos.yml`).
- Clarified conformance accounting, Go RE2 regex parity, Jaeger/Zipkin spec notices, and quarantined upstream Tempo `v2.9.5` defects across [CONFORMANCE.md](./CONFORMANCE.md), [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md), and [README.md](./README.md).

## 0.3.0

- Closed all 11 remaining Grafana Tempo `v2.9.5` syntax, validation, runtime, and metrics discrepancies (unquoted attribute paths with `/`, `+`, `-`, `*`, `%`, `:`, and scope-prefixed digits; unary `-` vs `^` precedence; chained `nil !=`; parse-time rejection of non-numeric scalar filters; default `(?s)` regex mode; empty string intrinsics `""`; existential multi-event/link matching and empty intrinsic array `nil` semantics; strict `nil`/non-boolean `!`, `&&`, `||`; orphan span `(0, 0, 0)` nested-set coordinates; duration metrics in seconds; power-of-2 logarithmic histogram and quantile bucketing).
- Added Jaeger JSON (`data[]` + `processes` + `CHILD_OF`/`FOLLOWS_FROM`) and Zipkin v2 span array importers (`parse_traces_auto`, `parse_jaeger_json`, `parse_zipkin_v2_json`), cross-trace `span.links` lookup (`resolve_trace_links`, CLI `links`), and shareable Playground URL hash state.
- Added `strict_tempo` validation mode (`E007`) across the library API, both CLIs (`--strict-tempo`), and the browser Playground.
- Added `CompiledQuery` (`compile_query`, `execute_compiled`, `execute_range_compiled`) and `@engine.PreparedQuery` (`@engine.compile`, `@engine.eval_prepared`, `@engine.eval_range_prepared`) to reuse parsed ASTs, pipeline plans, and pre-compiled Thompson NFA regexes across trace stores.
- Added parser recursion depth limit (`MAX_PARSE_DEPTH = 128`) and strict unknown-flag rejection in both `cmd/cli` and `cmd/main`.

## 0.2.0

- Published `baijl9924/moontraceql@0.2.0` to `mooncakes.io`.
- Added grouped spanset pipelines (`&&`, `||`, `by(...)`, `coalesce()`), bilateral structural operators (`&>>`, `&>`, `&<<`, `&<`, `&~`), `O(N)` Euler-sweep structural joins, OTLP `arrayValue` element matching, two-stage metrics (`topk`, `bottomk`, `compare`), `with(...)` query hints, and time-bucketed range metrics.
- Fixed float formatting preservation, dynamic type mismatch comparisons, strict booleans, leading-dot floats, and plain-search sample hint handling.

## 0.1.0

- Initial pure-MoonBit TraceQL lexer, parser, canonical formatter, static linter, Thompson NFA regex engine, OTLP/JSON decoder, critical-path analyzer, trace latency diff tool, CLI, and browser playground.
