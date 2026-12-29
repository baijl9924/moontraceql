///|
/// Policy controlling how time-bucketed range metrics represent buckets with
/// zero matching spans (or zero numeric observations).
#derive(Eq, Debug)
pub(all) enum EmptyBucketPolicy {
  /// `rate()` and `count_over_time()` emit 0.0; value metrics (`avg`, `min`,
  /// `max`, `sum`, `quantile`) emit `None` (`null` gap).
  Auto
  /// Every empty bucket emits `None` (`null` gap).
  Null
  /// Every empty bucket emits `0.0`.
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
/// A single time-bucketed data point in a range metric series.
#derive(Eq, Debug)
pub(all) struct RangeBucketPoint {
  timestamp_ns : Int64
  end_ns : Int64
  value : Double?
  sample_count : Int32
  matched_span_count : Int32
  formatted_value : String
}

///|
/// A labeled time series across evenly stepped time buckets.
#derive(Eq, Debug)
pub(all) struct RangeMetricSeries {
  labels : Array[(String, String)]
  points : Array[RangeBucketPoint]
}

///|
/// Output of a time-bucketed TraceQL range metrics query (distinct from snapshot
/// store aggregation `MetricsResult`).
#derive(Eq, Debug)
pub(all) struct RangeMetricsResult {
  metric_name : String
  is_duration : Bool
  start_ns : Int64
  end_ns : Int64
  step_ns : Int64
  empty_policy : EmptyBucketPolicy
  bucket_count : Int32
  series : Array[RangeMetricSeries]
}

///|
const MAX_RANGE_BUCKETS : Int32 = 1024

///|
fn compute_store_time_bounds(store : @model.TraceStore) -> (Int64, Int64) {
  if store.traces.length() == 0 {
    return (0L, 0L)
  }
  let mut min_t = store.traces[0].start_time_unix_nano
  let mut max_t = store.traces[0].end_time_unix_nano
  for i = 1; i < store.traces.length(); i = i + 1 {
    if store.traces[i].start_time_unix_nano < min_t {
      min_t = store.traces[i].start_time_unix_nano
    }
    if store.traces[i].end_time_unix_nano > max_t {
      max_t = store.traces[i].end_time_unix_nano
    }
  }
  (min_t, max_t)
}

///|
fn empty_bucket_value(
  func : @ast.MetricFunc,
  policy : EmptyBucketPolicy,
) -> Double? {
  match policy {
    Null => None
    Zero => Some(0.0)
    Auto =>
      match func {
        Rate | CountOverTime | HistogramOverTime => Some(0.0)
        _ => None
      }
  }
}

///|
fn format_range_point_value(
  value_opt : Double?,
  is_duration : Bool,
  func : @ast.MetricFunc,
) -> String {
  match value_opt {
    None => "null"
    Some(_) => format_metric_value(value_opt, is_duration, func)
  }
}

///|
/// Evaluates a TraceQL metrics query over evenly spaced time buckets
/// `[start_ns, end_ns]` with step `step_ns` (nanoseconds).
///
/// Spans are bucketed by `span.start_time_unix_nano`. When `start_ns` or
/// `end_ns` are omitted (`None`), bounds are inferred from the loaded store.
pub fn eval_range_metrics(
  store : @model.TraceStore,
  query : @ast.Query,
  step_ns~ : Int64,
  start_ns~ : Int64? = None,
  end_ns~ : Int64? = None,
  empty_policy~ : EmptyBucketPolicy = Auto,
) -> RangeMetricsResult raise EvalError {
  if step_ns <= 0L {
    raise InvalidQuery("Range metric `step` must be greater than 0ns")
  }
  let mut metrics_stage : (
    @ast.MetricFunc,
    @ast.AttributeRef?,
    Array[@ast.AttributeRef],
  )? = None
  let pre_stages : Array[@ast.PipelineStage] = []
  for i = 0; i < query.pipeline.length(); i = i + 1 {
    if !(metrics_stage is None) {
      raise InvalidQuery(
        "Pipeline stage cannot follow a terminal TraceQL metrics stage",
      )
    }
    match query.pipeline[i] {
      MetricsOp(mfunc, attr_opt, group_by, _) => {
        match mfunc {
          QuantileOverTime(qs) => {
            if qs.length() == 0 {
              raise InvalidQuery(
                "`quantile_over_time` requires at least one quantile parameter in [0.0, 1.0]",
              )
            }
            for k = 0; k < qs.length(); k = k + 1 {
              let p = qs[k]
              if !(p >= 0.0 && p <= 1.0) {
                raise InvalidQuery(
                  "Quantile parameter `\{p}` must be in range [0.0, 1.0]",
                )
              }
            }
          }
          _ => ()
        }
        metrics_stage = Some((mfunc, attr_opt, group_by))
      }
      other => pre_stages.push(other)
    }
  }

  let (func, attr_opt, group_by) = match metrics_stage {
    Some(stage) => stage
    None =>
      raise InvalidQuery(
        "Range metrics query requires a metrics pipeline stage (e.g. `| rate()`, `| count_over_time()`, or `| quantile_over_time(duration, 0.95)`)",
      )
  }

  let (store_min, store_max) = compute_store_time_bounds(store)
  let range_start = match start_ns {
    Some(s) => s
    None => store_min
  }
  let range_end = match end_ns {
    Some(e) => e
    None =>
      if store_max > range_start {
        store_max
      } else {
        range_start + step_ns
      }
  }
  if range_end <= range_start {
    raise InvalidQuery("Range `end` must be strictly greater than `start`")
  }
  let span_ns = range_end - range_start
  let bucket_count_64 = (span_ns + step_ns - 1L) / step_ns
  if bucket_count_64 <= 0L || bucket_count_64 > MAX_RANGE_BUCKETS.to_int64() {
    raise InvalidQuery(
      "Range query produces \{bucket_count_64} buckets (max \{MAX_RANGE_BUCKETS}); choose a larger step interval",
    )
  }
  let bucket_count = bucket_count_64.to_int()

  let regex_cache : Map[String, @regex.Regex] = Map([])
  let group_labels : Map[String, Array[(String, String)]] = Map([])
  let group_bucket_counts : Map[String, Array[Int32]] = Map([])
  let group_bucket_samples : Map[String, Array[Array[Double]]] = Map([])
  let group_order : Array[String] = []
  let mut is_duration = false
  let mut saw_any_val = false

  match attr_opt {
    Some(IntrinsicRef(Duration | TraceDuration | EventTimeSinceStart)) =>
      is_duration = true
    _ => ()
  }

  for i = 0; i < store.traces.length(); i = i + 1 {
    let trace = store.traces[i]
    let raw_sets = eval_spanset_on_trace(trace, query.spanset, regex_cache)
    if raw_sets.length() == 0 {
      continue
    }
    let (final_sets, _) = apply_trace_pipeline(
      trace, raw_sets, pre_stages, regex_cache,
    )
    if final_sets.length() == 0 {
      continue
    }
    let flat_indices = flatten_spansets(final_sets)
    for j = 0; j < flat_indices.length(); j = j + 1 {
      let sp = trace.spans[flat_indices[j]]
      let ts = sp.start_time_unix_nano
      if ts < range_start || ts > range_end {
        continue
      }
      let raw_b = if ts == range_end {
        bucket_count - 1
      } else {
        ((ts - range_start) / step_ns).to_int()
      }
      let b = if raw_b < 0 {
        0
      } else if raw_b >= bucket_count {
        bucket_count - 1
      } else {
        raw_b
      }

      let labels : Array[(String, String)] = []
      for k = 0; k < group_by.length(); k = k + 1 {
        let gname = @ast.format_attr_ref(group_by[k])
        let gval = resolve_attr(trace, sp, group_by[k]).to_display_string()
        labels.push((gname, gval))
      }
      let gkey = encode_group_key(labels)
      if !group_bucket_counts.contains(gkey) {
        group_order.push(gkey)
        group_labels[gkey] = labels
        group_bucket_counts[gkey] = Array::make(bucket_count, 0)
        let bucket_lists : Array[Array[Double]] = []
        for _bi = 0; _bi < bucket_count; _bi = _bi + 1 {
          bucket_lists.push([])
        }
        group_bucket_samples[gkey] = bucket_lists
      }
      let counts_arr = group_bucket_counts.get(gkey).unwrap()
      counts_arr[b] = counts_arr[b] + 1

      match attr_opt {
        Some(attr) => {
          let v = resolve_attr(trace, sp, attr)
          let samples_arr = group_bucket_samples.get(gkey).unwrap()[b]
          match v {
            Duration(ns) => {
              if !saw_any_val {
                is_duration = true
                saw_any_val = true
              }
              samples_arr.push(ns.to_double())
            }
            Int(n) => {
              saw_any_val = true
              is_duration = false
              samples_arr.push(n.to_double())
            }
            Float(f) => {
              saw_any_val = true
              is_duration = false
              samples_arr.push(f)
            }
            _ => ()
          }
        }
        None => ()
      }
    }
  }

  group_order.sort()
  let series : Array[RangeMetricSeries] = []
  for i = 0; i < group_order.length(); i = i + 1 {
    let gkey = group_order[i]
    let labels = group_labels.get(gkey).unwrap()
    let counts_arr = group_bucket_counts.get(gkey).unwrap()
    let samples_by_b = group_bucket_samples.get(gkey).unwrap()

    match func {
      QuantileOverTime(qs) => {
        for b = 0; b < bucket_count; b = b + 1 {
          samples_by_b[b].sort()
        }
        for q_idx = 0; q_idx < qs.length(); q_idx = q_idx + 1 {
          let p = qs[q_idx]
          let q_labels = if qs.length() > 1 {
            clone_labels_with_quantile(labels, p)
          } else {
            labels
          }
          let points : Array[RangeBucketPoint] = []
          for b = 0; b < bucket_count; b = b + 1 {
            let b_start = range_start + b.to_int64() * step_ns
            let raw_end = b_start + step_ns
            let b_end = if raw_end > range_end { range_end } else { raw_end }
            let matched_cnt = counts_arr[b]
            let s_arr = samples_by_b[b]
            let val_opt : Double? = if s_arr.length() == 0 {
              empty_bucket_value(func, empty_policy)
            } else {
              Some(linear_quantile(s_arr, p))
            }
            points.push({
              timestamp_ns: b_start,
              end_ns: b_end,
              value: val_opt,
              sample_count: s_arr.length(),
              matched_span_count: matched_cnt,
              formatted_value: format_range_point_value(
                val_opt, is_duration, func,
              ),
            })
          }
          series.push({ labels: q_labels, points, })
        }
      }
      _ => {
        let points : Array[RangeBucketPoint] = []
        for b = 0; b < bucket_count; b = b + 1 {
          let b_start = range_start + b.to_int64() * step_ns
          let raw_end = b_start + step_ns
          let b_end = if raw_end > range_end { range_end } else { raw_end }
          let b_dur_ns = b_end - b_start
          let b_secs = if b_dur_ns > 0L {
            b_dur_ns.to_double() / 1_000_000_000.0
          } else {
            1.0
          }
          let matched_cnt = counts_arr[b]
          let s_arr = samples_by_b[b]
          s_arr.sort()
          let (val_opt, eff_samples) : (Double?, Int32) = match func {
            Rate =>
              if matched_cnt == 0 {
                (empty_bucket_value(func, empty_policy), 0)
              } else {
                (Some(matched_cnt.to_double() / b_secs), matched_cnt)
              }
            CountOverTime =>
              if matched_cnt == 0 {
                (empty_bucket_value(func, empty_policy), 0)
              } else {
                (Some(matched_cnt.to_double()), matched_cnt)
              }
            HistogramOverTime =>
              if s_arr.length() == 0 {
                (empty_bucket_value(func, empty_policy), 0)
              } else {
                (Some(s_arr.length().to_double()), s_arr.length())
              }
            AvgOverTime =>
              if s_arr.length() == 0 {
                (empty_bucket_value(func, empty_policy), 0)
              } else {
                let mut sum = 0.0
                for k = 0; k < s_arr.length(); k = k + 1 {
                  sum = sum + s_arr[k]
                }
                (Some(sum / s_arr.length().to_double()), s_arr.length())
              }
            SumOverTime =>
              if s_arr.length() == 0 {
                (empty_bucket_value(func, empty_policy), 0)
              } else {
                let mut sum = 0.0
                for k = 0; k < s_arr.length(); k = k + 1 {
                  sum = sum + s_arr[k]
                }
                (Some(sum), s_arr.length())
              }
            MinOverTime =>
              if s_arr.length() == 0 {
                (empty_bucket_value(func, empty_policy), 0)
              } else {
                (Some(s_arr[0]), s_arr.length())
              }
            MaxOverTime =>
              if s_arr.length() == 0 {
                (empty_bucket_value(func, empty_policy), 0)
              } else {
                (Some(s_arr[s_arr.length() - 1]), s_arr.length())
              }
            QuantileOverTime(_) => (None, 0)
          }
          points.push({
            timestamp_ns: b_start,
            end_ns: b_end,
            value: val_opt,
            sample_count: eff_samples,
            matched_span_count: matched_cnt,
            formatted_value: format_range_point_value(
              val_opt, is_duration, func,
            ),
          })
        }
        series.push({ labels, points, })
      }
    }
  }

  {
    metric_name: metric_func_name(func),
    is_duration,
    start_ns: range_start,
    end_ns: range_end,
    step_ns,
    empty_policy,
    bucket_count,
    series,
  }
}
