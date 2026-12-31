///|
/// Upper bounds for one evaluation, for programs that run queries or load
/// traces they do not control. A value of 0 or less switches a bound off.
#derive(Eq, Debug)
pub(all) struct EvalLimits {
  /// Traces in the store
  max_traces : Int32
  /// Spans in any one trace
  max_spans_per_trace : Int32
  /// Series that a metrics query may return
  max_metric_series : Int32
  /// Steps of a range query
  max_range_buckets : Int32
}

///|
/// The store is as large as the caller made it; what a query derives from it is
/// bounded to 10,000 series and 1,024 steps.
pub fn EvalLimits::default() -> EvalLimits {
  {
    max_traces: 0,
    max_spans_per_trace: 0,
    max_metric_series: 10_000,
    max_range_buckets: 1024,
  }
}

///|
fn exceeds(count : Int64, limit : Int32) -> Bool {
  limit > 0 && count > limit.to_int64()
}

///|
fn EvalLimits::check_store(
  self : EvalLimits,
  store : @model.TraceStore,
) -> Unit raise EvalError {
  if exceeds(store.traces.length().to_int64(), self.max_traces) {
    raise LimitExceeded(
      "the store holds \{store.traces.length()} traces (max \{self.max_traces})",
    )
  }
  for trace in store.traces {
    if exceeds(trace.spans.length().to_int64(), self.max_spans_per_trace) {
      raise LimitExceeded(
        "trace \{trace.trace_id} has \{trace.spans.length()} spans (max \{self.max_spans_per_trace})",
      )
    }
  }
}

///|
fn EvalLimits::check_series(
  self : EvalLimits,
  count : Int32,
) -> Unit raise EvalError {
  if exceeds(count.to_int64(), self.max_metric_series) {
    raise LimitExceeded(
      "the query returns more than \{self.max_metric_series} series; group by fewer attributes",
    )
  }
}

///|
fn EvalLimits::check_buckets(
  self : EvalLimits,
  count : Int64,
) -> Unit raise EvalError {
  if exceeds(count, self.max_range_buckets) {
    raise LimitExceeded(
      "the range has \{count} steps (max \{self.max_range_buckets}); choose a larger step",
    )
  }
}
