# Resource Limits and Safety Bounds

MoonTraceQL enforces deterministic upper bounds across parsing, regex compilation, tree indexing, and query evaluation so untrusted queries or large trace captures cannot cause stack overflows, exponential backtracking, or unbounded memory growth.

## Compile-Time and Parser Bounds

| Component | Limit | Default Value | Error Raised When Exceeded |
| :--- | :--- | ---: | :--- |
| TraceQL parser (`parser`) | `MAX_PARSE_DEPTH` (nested parentheses, unary chains, exponent chains) | `128` | `@parser.SyntaxError` |
| Thompson NFA regex (`regex`) | `MAX_PATTERN_LEN` (pattern character count) | `4,096` | `@regex.InvalidPattern` |
| Thompson NFA regex (`regex`) | `MAX_GROUP_DEPTH` (nested regex groups) | `64` | `@regex.InvalidPattern` |
| Thompson NFA regex (`regex`) | `MAX_NFA_INSTRUCTIONS` (compiled VM bytecode cap) | `8,192` | `@regex.PatternTooLarge` |
| Thompson NFA regex (`regex`) | `MAX_EMIT_STEPS` (compiler emit iteration cap) | `16,384` | `@regex.PatternTooLarge` |
| Euler-tour indexer (`model`) | Iterative explicit-stack DFS (no call-stack recursion) | Unlimited depth (cyclic `parentSpanId` graphs handled safely as orphans) | None |

## Runtime Evaluation Bounds (`@engine.EvalLimits`)

Pass a custom `@engine.EvalLimits` struct via `limits~` to `execute`, `execute_compiled`, `execute_range`, `execute_range_compiled`, `@engine.eval`, `@engine.eval_prepared`, `@engine.eval_range_metrics`, or `@engine.eval_range_prepared`. Setting any field to `0` (or negative) disables that individual cap (except `max_range_buckets`, which falls back to `1,024`).

| Field | Default Value | Purpose | Error Raised When Exceeded |
| :--- | ---: | :--- | :--- |
| `max_traces` | `100,000` | Caps trace count inspected per evaluation | `@engine.RuntimeError` (wrapped as `EvalFailure`) |
| `max_spans_per_trace` | `100,000` | Caps spans in any single trace during evaluation | `@engine.RuntimeError` (wrapped as `EvalFailure`) |
| `max_metric_series` | `10,000` | Caps output series cardinality on grouped metrics | `@engine.RuntimeError` (wrapped as `EvalFailure`) |
| `max_range_buckets` | `1,024` | Caps bucket allocation for time-bucketed range metrics | `@engine.InvalidQuery` (wrapped as `EvalFailure`) |

## Example

```moonbit nocheck
let strict_limits : @engine.EvalLimits = {
  max_traces: 500,
  max_spans_per_trace: 2_000,
  max_metric_series: 256,
  max_range_buckets: 128,
}
let out = @moontraceql.execute_range(
  store,
  "{} | count_over_time() by (resource.service.name)",
  step_ns=1_000_000_000L,
  strict_tempo=true,
  limits=strict_limits,
)
```
