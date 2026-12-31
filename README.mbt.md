# MoonTraceQL

MoonTraceQL runs TraceQL on trace files and gives the answers Grafana Tempo v2.9.5
would give, without a Tempo server. It reads OTLP/JSON, Collector NDJSON, Jaeger and
Zipkin v2, explains why Tempo finds nothing, and works on Wasm GC, Wasm, JavaScript and
native without dependencies.

- [Playground](https://baijl9924.github.io/moontraceql/)
- [Source and documentation](https://github.com/baijl9924/moontraceql)
- [How the answers are compared with Tempo](https://github.com/baijl9924/moontraceql/blob/main/conformance/README.md)

```bash
moon add baijl9924/moontraceql
```

The examples below are tests: `moon test` runs them.

## Search

`parse_traces_auto` detects the format. `execute` returns the matching traces with
their spansets and the attributes named in `select`.

```mbt check
///|
test "find the failing database call below the gateway" {
  let store = @moontraceql.parse_traces_auto(@moontraceql.sample_otlp_dataset())
  let answer = @moontraceql.execute(
    store, "{ resource.service.name = \"api-gateway\" } >> { span.db.system = \"postgresql\" && span:status = error } | select(name)",
  )
  guard answer is TraceResults([found]) else { fail("Expected one trace") }
  assert_eq(found.trace_id, "tr-checkout-502")
  assert_eq(found.matched_span_ids, ["db-01"])
  assert_eq(found.rows[0].fields, [("name", Str("SELECT ledger FOR UPDATE"))])
}
```

## Metrics

`execute_range` returns time series, as Tempo's `query_range` does.

```mbt check
///|
test "count spans per status every two seconds" {
  let store = @moontraceql.parse_traces_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )
  let result = @moontraceql.execute_range(
    store,
    "{} | count_over_time() by (span:status)",
    step_ns=@moontraceql.parse_duration_ns("2s"),
  )
  assert_eq(result.series.map(s => s.labels), [
    [("status", Str("error"))],
    [("status", Str("ok"))],
  ])
  assert_eq(result.series[1].points.map(p => p.value), [
    Some(0.0),
    Some(2.0),
    Some(2.0),
    Some(3.0),
    Some(1.0),
    Some(3.0),
    Some(5.0),
    Some(0.0),
  ])
}
```

## Why is the answer empty?

`lint_query` reports what Tempo rejects and what it reads differently than it looks.
`explain` compares the two readings on your data.

```mbt check
///|
test "explain an empty answer" {
  let store = @moontraceql.parse_traces_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )
  guard @moontraceql.explain(store, "{ !(span:status = ok) }")
    is Some(explanation) else {
    fail("Expected an explanation")
  }
  assert_eq(explanation.tempo_spans, 0)
  assert_eq(explanation.literal_spans, 5)
  assert_eq(explanation.reasons[0].suggestion, Some("Write `status != ok`"))
}
```

## Dialects

The extended dialect evaluates every span as the query is written and adds `parent.*`,
`childCount` and arithmetic between aggregates.

```mbt check
///|
test "ask about the parent span" {
  let store = @moontraceql.parse_traces_auto(@moontraceql.sample_otlp_dataset())
  let query = "{ parent.resource.service.name = \"api-gateway\" }"
  guard @moontraceql.execute(store, query, dialect=Extended)
    is TraceResults([found, ..]) else {
    fail("Expected traces")
  }
  assert_eq(found.matched_span_ids, ["auth-01", "pay-01"])
  // Tempo v2.9.5 rejects the query, and so does the default dialect
  let rejected = @moontraceql.lint_query(query)
  assert_eq(rejected[0].code, "E007")
}
```

## Many stores, untrusted queries

A compiled query is checked once. Limits keep one evaluation within bounds.

```mbt check
///|
test "compile a query and limit its answer" {
  let query = @moontraceql.compile_query(
    "{} | count_over_time() by (span:name)",
  )
  let store = @moontraceql.parse_traces_auto(@moontraceql.sample_otlp_dataset())
  let limits = { ..@engine.EvalLimits::default(), max_metric_series: 3, }
  let refused = try {
    ignore(@moontraceql.execute_compiled(store, query, limits~))
    false
  } catch {
    EvalFailure(LimitExceeded(_)) => true
    _ => false
  }
  assert_true(refused)
}
```

## Compare and connect traces

```mbt check
///|
test "critical path, trace diff and span links" {
  let store = @moontraceql.parse_traces_auto(
    @moontraceql.extended_otlp_ndjson_dataset(),
  )
  let slow = store.get_trace("tr-checkout-502").unwrap()
  let path = @moontraceql.critical_path(slow)
  assert_eq(path.service_breakdown[0].service_name, "postgres-ledger")

  let fast = store.get_trace("tr-checkout-200").unwrap()
  let diff = @moontraceql.diff_traces(fast, slow)
  assert_eq(diff.delta_duration_ns, 510_000_000L)

  let jaeger = @moontraceql.parse_traces_auto(
    @moontraceql.sample_jaeger_dataset(),
    strict=true,
  )
  let links = @moontraceql.resolve_trace_links(
    jaeger, "7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d",
  ).unwrap()
  assert_eq(links.resolved_outgoing_count, 1)
}
```

## License

Apache-2.0. MoonTraceQL is an independent implementation and contains no code or tests
from Grafana Tempo, which is licensed under AGPL-3.0-only.
