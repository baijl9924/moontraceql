# Changelog

## 0.4.0

The default dialect answers as Grafana Tempo v2.9.5 does, for the whole language, defects
included. [CONFORMANCE.md](./CONFORMANCE.md) goes through it clause by clause.

### Added

- `conformance/`: runs the official Tempo v2.9.5 binary next to MoonTraceQL and compares
  fixed, exhaustive and generated queries, on fixed and on random traces. CI runs it on
  every push, and `moon test` replays recorded answers on all targets.
- The two steps of Tempo's evaluation: which spans and values it fetches for a query, and
  what the query makes of them. This decides, for example, that `{ !(status = ok) }`
  finds nothing.
- `explain`, and an explanation after `query`: why Tempo returns fewer spans than the
  query seems to ask for. New warnings `W008`-`W012` and hint `H002`.
- The extended dialect, `--dialect extended`, for the literal reading of a query and for
  our extensions.
- `query --expect <some|none|n>` to use a query as a check in CI.
- The whole RE2 syntax, with Unicode classes.
- Queries of more than 1,000 operators or 256 nested brackets are refused with an error.

### Changed

- `dialect` replaces `strict_tempo` in the library, and `--dialect` replaces
  `--strict-tempo`. What `strict_tempo=true` did is part of the default; for `parent`,
  `parent.*`, `childCount` and arithmetic between aggregates choose `dialect=Extended`.
- `EvalLimits` no longer limits traces and spans by default, and hitting a limit raises
  `LimitExceeded`.
- Labels and spanset attributes are arrays of `{ "key", "value" }` in JSON, and pairs of
  a name and a typed value in the library, because their order matters.
- A histogram is one series per bucket, as in Tempo; `buckets` is gone.
- `nestedSet*` positions number siblings in the order they were received, and a trace with
  several roots is named after the last one.
- Metrics by at most five labels. Hexadecimal integers and the aliases `traceID`,
  `spanID`, `link:traceId` and `span:nestedSetLeft` are gone; Tempo has none of them.

### Fixed

- Traces thousands of spans deep no longer overflow the stack in the critical path.

## 0.3.1

Quantiles across gaps between buckets, RE2's rejection of backreferences, `EvalLimits`,
property tests, and CI on Windows and macOS.

## 0.3.0

Attribute names with `/ + - * % :`, precedence of the minus sign, `nil` comparisons,
empty intrinsics, conditions on several events, orphans, metrics in seconds with buckets
by powers of two, `strict_tempo`, and compiled queries.

## 0.2.0

Jaeger and Zipkin importers, span links between traces, range metrics, `compare`, `topk`
and `bottomk`, structural joins in linear time, and the Playground.
