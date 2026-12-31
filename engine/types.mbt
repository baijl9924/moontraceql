///|
/// Errors raised while executing a TraceQL query against a `TraceStore`.
#derive(Eq, Debug)
pub(all) suberror EvalError {
  InvalidRegex(String)
  InvalidQuery(String)
  RuntimeError(String)
  /// The query is fine, but answering it would take more than `EvalLimits` allow
  LimitExceeded(String)
}

///|
fn lift_semantic_error(err : @semantics.SemanticError) -> EvalError {
  match err {
    InvalidPattern(msg) => InvalidRegex(msg)
    DivisionByZero | UnsupportedOperand(_) => RuntimeError(Show::to_string(err))
  }
}

///|
pub impl Show for EvalError with fn output(self, logger) {
  match self {
    InvalidRegex(msg) => logger.write_string("Eval regex error: \{msg}")
    InvalidQuery(msg) => logger.write_string("Eval query error: \{msg}")
    RuntimeError(msg) => logger.write_string("Eval runtime error: \{msg}")
    LimitExceeded(msg) => logger.write_string("Eval limit exceeded: \{msg}")
  }
}

///|
/// A single projected span row (populated for every matched span, enriched by `select(...)`).
#derive(Eq, Debug)
pub(all) struct SelectedRow {
  trace_id : String
  span_id : String
  span_name : String
  service_name : String
  duration_ns : Int64
  status : @model.SpanStatus
  fields : Array[(String, @model.AttrValue)]
}

///|
/// Matched trace summary including matched span sets and projected rows.
#derive(Eq, Debug)
pub(all) struct MatchedTrace {
  trace_id : String
  root_name : String
  root_service_name : String
  trace_duration_ns : Int64
  matched_span_ids : Array[String]
  matched_span_indices : Array[Int32]
  spansets : Array[Array[Int32]]
  /// Per spanset, the group keys and aggregates it carries, under the names
  /// Tempo reports (`by(name)`, `count()`, `avg(duration)`)
  spanset_attrs : Array[Array[(String, @model.AttrValue)]]
  rows : Array[SelectedRow]
}

///|
/// A representative span exemplar attached when `with (exemplars = true)` is active.
#derive(Eq, Debug)
pub(all) struct MetricExemplar {
  trace_id : String
  span_id : String
  timestamp_ns : Int64
  value : Double?
}

///|
/// One series of a metrics query evaluated over a single window.
#derive(Eq, Debug)
pub(all) struct MetricSeries {
  /// Label names and typed values: `10` and `"10"` are different series
  labels : Array[(String, @model.AttrValue)]
  /// `None` when no span of the group had a numeric value to aggregate
  value : Double?
  /// Spans that contributed a value
  sample_count : Int32
  /// Spans of the group, with or without a value
  matched_span_count : Int32
  formatted_value : String
  exemplars : Array[MetricExemplar]
}

///|
/// Output of a metrics query over one window.
#derive(Eq, Debug)
pub(all) struct MetricsResult {
  metric_name : String
  /// Values are durations in seconds (the metric reads the `duration` intrinsic)
  is_duration : Bool
  window_secs : Double
  series : Array[MetricSeries]
}

///|
/// How range metrics represent steps without observations.
#derive(Eq, Debug)
pub(all) enum EmptyBucketPolicy {
  /// As Tempo: counting functions and quantiles give `0.0`, while `avg`, `min`,
  /// `max` and `sum` leave a gap (`None`)
  Auto
  /// Every empty step is a gap
  Null
  /// Every empty step is `0.0`
  Zero
}

///|
pub fn EmptyBucketPolicy::to_string(self : EmptyBucketPolicy) -> String {
  match self {
    Auto => "auto"
    Null => "null"
    Zero => "zero"
  }
}

///|
pub fn EmptyBucketPolicy::from_str(raw : String) -> EmptyBucketPolicy? {
  match raw.trim().to_owned().to_lower() {
    "auto" | "" => Some(Auto)
    "null" | "gap" => Some(Null)
    "zero" | "0" => Some(Zero)
    _ => None
  }
}

///|
/// One step of a range series. It covers `start_ns < t <= timestamp_ns`.
#derive(Eq, Debug)
pub(all) struct RangeBucketPoint {
  timestamp_ns : Int64
  start_ns : Int64
  value : Double?
  sample_count : Int32
  matched_span_count : Int32
  formatted_value : String
}

///|
/// A labeled time series over evenly spaced steps.
#derive(Eq, Debug)
pub(all) struct RangeMetricSeries {
  labels : Array[(String, @model.AttrValue)]
  points : Array[RangeBucketPoint]
}

///|
/// Output of a range metrics query.
#derive(Eq, Debug)
pub(all) struct RangeMetricsResult {
  metric_name : String
  is_duration : Bool
  /// Timestamps of the first and last point
  start_ns : Int64
  end_ns : Int64
  step_ns : Int64
  empty_policy : EmptyBucketPolicy
  bucket_count : Int32
  series : Array[RangeMetricSeries]
}

///|
/// Unified evaluation output: either matched traces or grouped TraceQL metrics.
#derive(Eq, Debug)
pub(all) enum EvalOutput {
  TraceResults(Array[MatchedTrace])
  MetricResults(MetricsResult)
}
