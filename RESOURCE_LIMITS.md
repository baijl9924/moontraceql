# Limits

Queries and patterns run in time that is bounded by their size and by the data. What
could still grow without need has a limit, for programs that take queries or traces from
others.

## Per evaluation

`EvalLimits` applies to one call. A value of 0 or less switches a limit off.

| Field | Default | Bounds |
| :--- | ---: | :--- |
| `max_traces` | off | Traces in the store |
| `max_spans_per_trace` | off | Spans in any one trace |
| `max_metric_series` | 10,000 | Series that a metrics query returns |
| `max_range_buckets` | 1,024 | Steps of a range query |

```moonbit nocheck
let limits : @engine.EvalLimits = {
  ..@engine.EvalLimits::default(),
  max_spans_per_trace: 20_000,
  max_metric_series: 500,
}
let answer = @moontraceql.execute(store, query, limits~)
```

A call that hits a limit raises `EvalFailure(LimitExceeded(message))`; it never returns a
partial answer.

## Fixed

| Where | Limit |
| :--- | :--- |
| Nested brackets in a query | 256 |
| Operators in a query | 1,000 |
| Length of a regular expression | 65,536 characters |
| Nested groups in one | 200 |
| Compiled instructions | 65,536 |
| Copies made by nested repetitions such as `(a{10}){10}` | 1,000, as in RE2 |

Matching never backtracks: its time grows with the pattern times the text. The trees of
spans are walked with explicit stacks, so deep traces cannot overflow the call stack, and
parents that form a cycle are treated as missing.
