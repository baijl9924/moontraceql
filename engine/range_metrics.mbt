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
        Rate | CountOverTime | HistogramOverTime | Compare(_, _, _, _) =>
          Some(0.0)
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
/// Tempo 2.9.x per-bucket `topk(N)` / `bottomk(N)` filter on range time series.
fn apply_second_stage_range(
  series : Array[RangeMetricSeries],
  bucket_count : Int32,
  second_stage : (@ast.MetricsSecondStageOp, Int32)?,
) -> Array[RangeMetricSeries] {
  match second_stage {
    None => series
    Some((op, limit)) => {
      if series.length() <= limit {
        return series
      }
      // Track which (series_idx, bucket_idx) pairs survive topk/bottomk at each bucket
      let keep_point : Array[Array[Bool]] = []
      let series_alive : Array[Bool] = Array::make(series.length(), false)
      for s = 0; s < series.length(); s = s + 1 {
        keep_point.push(Array::make(bucket_count, false))
      }
      for b = 0; b < bucket_count; b = b + 1 {
        let candidates : Array[(Int32, Double)] = []
        for s = 0; s < series.length(); s = s + 1 {
          match series[s].points[b].value {
            Some(v) => candidates.push((s, v))
            None => ()
          }
        }
        candidates.sort_by(fn(a, c) {
          let cmp = match op {
            TopK => c.1.compare(a.1)
            BottomK => a.1.compare(c.1)
          }
          if cmp != 0 {
            cmp
          } else {
            a.0.compare(c.0)
          }
        })
        let take = if candidates.length() < limit {
          candidates.length()
        } else {
          limit
        }
        for k = 0; k < take; k = k + 1 {
          let s_idx = candidates[k].0
          keep_point[s_idx][b] = true
          series_alive[s_idx] = true
        }
      }
      let out : Array[RangeMetricSeries] = []
      for s = 0; s < series.length(); s = s + 1 {
        if !series_alive[s] {
          continue
        }
        let pts : Array[RangeBucketPoint] = []
        for b = 0; b < bucket_count; b = b + 1 {
          let orig = series[s].points[b]
          if keep_point[s][b] {
            pts.push(orig)
          } else {
            pts.push({
              timestamp_ns: orig.timestamp_ns,
              end_ns: orig.end_ns,
              value: None,
              sample_count: 0,
              matched_span_count: orig.matched_span_count,
              formatted_value: "null",
            })
          }
        }
        out.push({ labels: series[s].labels, points: pts, })
      }
      out
    }
  }
}

///|
fn eval_compare_range(
  store : @model.TraceStore,
  query : @ast.Query,
  pre_stages : Array[@ast.PipelineStage],
  filter_expr : @ast.FieldExpr,
  top_n : Int32,
  sel_start_ns : Int64,
  sel_end_ns : Int64,
  range_start : Int64,
  range_end : Int64,
  step_ns : Int64,
  bucket_count : Int32,
  empty_policy : EmptyBucketPolicy,
  hint_cfg : HintConfig,
  regex_cache : Map[String, @regex.Regex],
) -> RangeMetricsResult raise EvalError {
  let mult = hint_metric_multiplier(hint_cfg)
  let baselines : Map[String, Map[String, Array[Int32]]] = Map([])
  let selections : Map[String, Map[String, Array[Int32]]] = Map([])
  let baseline_totals : Map[String, Array[Int32]] = Map([])
  let selection_totals : Map[String, Array[Int32]] = Map([])
  let attr_order : Array[String] = []
  let attr_seen : Map[String, Bool] = Map([])

  for i = 0; i < store.traces.length(); i = i + 1 {
    let trace = store.traces[i]
    if !should_keep_sample(trace.trace_id, hint_cfg.trace_sample) {
      continue
    }
    let (final_sets, _) = eval_trace_spansets(
      trace, query, pre_stages, regex_cache,
    )
    if final_sets.length() == 0 {
      continue
    }
    let flat_indices = flatten_eval_spansets(final_sets)
    for j = 0; j < flat_indices.length(); j = j + 1 {
      let sp = trace.spans[flat_indices[j]]
      if !should_keep_sample(
          "\{trace.trace_id}:\{sp.span_id}",
          hint_cfg.span_sample,
        ) {
        continue
      }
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
      let in_sel = is_compare_selection(
        trace, sp, filter_expr, sel_start_ns, sel_end_ns, regex_cache,
      )
      let attrs = collect_compare_attrs(trace, sp)
      for k = 0; k < attrs.length(); k = k + 1 {
        let (a_name, a_val) = attrs[k]
        if !attr_seen.contains(a_name) {
          attr_seen[a_name] = true
          attr_order.push(a_name)
        }
        let target_map = if in_sel { selections } else { baselines }
        let target_totals = if in_sel {
          selection_totals
        } else {
          baseline_totals
        }
        let val_map = match target_map.get(a_name) {
          Some(vm) => vm
          None => {
            let vm : Map[String, Array[Int32]] = Map([])
            target_map[a_name] = vm
            vm
          }
        }
        let arr = match val_map.get(a_val) {
          Some(a) => a
          None => {
            let a = Array::make(bucket_count, 0)
            val_map[a_val] = a
            a
          }
        }
        arr[b] = arr[b] + 1
        let tot = match target_totals.get(a_name) {
          Some(a) => a
          None => {
            let a = Array::make(bucket_count, 0)
            target_totals[a_name] = a
            a
          }
        }
        tot[b] = tot[b] + 1
      }
    }
  }

  attr_order.sort()
  let series : Array[RangeMetricSeries] = []
  let func_tag : @ast.MetricFunc = Compare(
    filter_expr, top_n, sel_start_ns, sel_end_ns,
  )

  fn counts_to_points(counts : Array[Int32]) -> Array[RangeBucketPoint] {
    let pts : Array[RangeBucketPoint] = []
    for b = 0; b < bucket_count; b = b + 1 {
      let b_start = range_start + b.to_int64() * step_ns
      let raw_end = b_start + step_ns
      let b_end = if raw_end > range_end { range_end } else { raw_end }
      let c = counts[b]
      let val_opt : Double? = if c == 0 {
        empty_bucket_value(func_tag, empty_policy)
      } else {
        Some(c.to_double() * mult)
      }
      pts.push({
        timestamp_ns: b_start,
        end_ns: b_end,
        value: val_opt,
        sample_count: c,
        matched_span_count: c,
        formatted_value: format_range_point_value(val_opt, false, func_tag),
      })
    }
    pts
  }

  fn emit_range_group(
    meta_type : String,
    source : Map[String, Map[String, Array[Int32]]],
  ) -> Unit {
    for i = 0; i < attr_order.length(); i = i + 1 {
      let a_name = attr_order[i]
      match source.get(a_name) {
        None => ()
        Some(val_map) => {
          let entries : Array[(String, Int32, Array[Int32])] = []
          val_map.each(fn(v, arr) {
            let mut sum = 0
            for b = 0; b < arr.length(); b = b + 1 {
              sum = sum + arr[b]
            }
            entries.push((v, sum, arr))
          })
          entries.sort_by(fn(a, c) {
            let cmp = c.1.compare(a.1)
            if cmp != 0 {
              cmp
            } else {
              lexical_compare_str(a.0, c.0)
            }
          })
          let take = if entries.length() < top_n {
            entries.length()
          } else {
            top_n
          }
          for t = 0; t < take; t = t + 1 {
            let (v, _, arr) = entries[t]
            series.push({
              labels: [("__meta_type", meta_type), (a_name, v)],
              points: counts_to_points(arr),
            })
          }
        }
      }
    }
  }

  emit_range_group("baseline", baselines)
  emit_range_group("selection", selections)
  for i = 0; i < attr_order.length(); i = i + 1 {
    let a_name = attr_order[i]
    match baseline_totals.get(a_name) {
      Some(arr) =>
        series.push({
          labels: [("__meta_type", "baseline_total"), (a_name, "")],
          points: counts_to_points(arr),
        })
      None => ()
    }
    match selection_totals.get(a_name) {
      Some(arr) =>
        series.push({
          labels: [("__meta_type", "selection_total"), (a_name, "")],
          points: counts_to_points(arr),
        })
      None => ()
    }
  }
  {
    metric_name: "compare",
    is_duration: false,
    start_ns: range_start,
    end_ns: range_end,
    step_ns,
    empty_policy,
    bucket_count,
    series,
  }
}

///|
/// Evaluates a pre-compiled `PreparedQuery` over evenly spaced time buckets.
pub fn eval_range_prepared(
  store : @model.TraceStore,
  prepared : PreparedQuery,
  step_ns~ : Int64,
  start_ns~ : Int64? = None,
  end_ns~ : Int64? = None,
  empty_policy~ : EmptyBucketPolicy = Auto,
  limits~ : EvalLimits = EvalLimits::default(),
) -> RangeMetricsResult raise EvalError {
  eval_range_with_plan(
    store,
    prepared.query,
    prepared.plan,
    prepared.hint_cfg,
    prepared.regex_cache,
    step_ns~,
    start_ns~,
    end_ns~,
    empty_policy~,
    limits~,
  )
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
  limits~ : EvalLimits = EvalLimits::default(),
) -> RangeMetricsResult raise EvalError {
  let plan = build_pipeline_plan(query)
  let hint_cfg = extract_hints(query.hints)
  let regex_cache : Map[String, @regex.Regex] = Map([])
  eval_range_with_plan(
    store,
    query,
    plan,
    hint_cfg,
    regex_cache,
    step_ns~,
    start_ns~,
    end_ns~,
    empty_policy~,
    limits~,
  )
}

///|
fn eval_range_with_plan(
  store : @model.TraceStore,
  query : @ast.Query,
  plan : ParsedPipelinePlan,
  hint_cfg : HintConfig,
  regex_cache : Map[String, @regex.Regex],
  step_ns~ : Int64,
  start_ns~ : Int64? = None,
  end_ns~ : Int64? = None,
  empty_policy~ : EmptyBucketPolicy = Auto,
  limits~ : EvalLimits,
) -> RangeMetricsResult raise EvalError {
  if limits.max_traces > 0 && store.traces.length() > limits.max_traces {
    raise RuntimeError(
      "Trace count \{store.traces.length()} exceeds EvalLimits.max_traces (\{limits.max_traces})",
    )
  }
  if step_ns <= 0L {
    raise InvalidQuery("Range metric `step` must be greater than 0ns")
  }
  let mult = hint_metric_multiplier(hint_cfg)

  let (func, attr_opt, group_by) = match plan.metrics_stage {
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
  let max_buckets = if limits.max_range_buckets > 0 {
    limits.max_range_buckets
  } else {
    MAX_RANGE_BUCKETS
  }
  if bucket_count_64 <= 0L || bucket_count_64 > max_buckets.to_int64() {
    raise InvalidQuery(
      "Range query produces \{bucket_count_64} buckets (max \{max_buckets}); choose a larger step interval or adjust EvalLimits.max_range_buckets",
    )
  }
  let bucket_count = bucket_count_64.to_int()

  match func {
    Compare(filter_expr, top_n, sel_start, sel_end) =>
      return eval_compare_range(
        store,
        query,
        plan.pre_stages,
        filter_expr,
        top_n,
        sel_start,
        sel_end,
        range_start,
        range_end,
        step_ns,
        bucket_count,
        empty_policy,
        hint_cfg,
        regex_cache,
      )
    _ => ()
  }

  let group_labels : Map[String, Array[(String, String)]] = Map([])
  let group_bucket_counts : Map[String, Array[Int32]] = Map([])
  let group_bucket_samples : Map[String, Array[Array[Double]]] = Map([])
  let group_order : Array[String] = []
  let mut is_duration = false
  let mut saw_any_val = false
  let mut saw_float = false

  match attr_opt {
    Some(IntrinsicRef(Duration | TraceDuration | EventTimeSinceStart)) =>
      is_duration = true
    _ => ()
  }

  for i = 0; i < store.traces.length(); i = i + 1 {
    let trace = store.traces[i]
    if !should_keep_sample(trace.trace_id, hint_cfg.trace_sample) {
      continue
    }
    let (final_sets, _) = eval_trace_spansets(
      trace,
      query,
      plan.pre_stages,
      regex_cache,
    )
    if final_sets.length() == 0 {
      continue
    }
    let flat_indices = flatten_eval_spansets(final_sets)
    for j = 0; j < flat_indices.length(); j = j + 1 {
      let sp = trace.spans[flat_indices[j]]
      if !should_keep_sample(
          "\{trace.trace_id}:\{sp.span_id}",
          hint_cfg.span_sample,
        ) {
        continue
      }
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
              samples_arr.push(ns.to_double() / 1_000_000_000.0)
            }
            Int(n) => {
              saw_any_val = true
              is_duration = false
              samples_arr.push(n.to_double())
            }
            Float(f) => {
              saw_any_val = true
              saw_float = true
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
              Some(tempo_quantile(s_arr, p, is_duration, !saw_float))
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
                (Some(matched_cnt.to_double() * mult / b_secs), matched_cnt)
              }
            CountOverTime =>
              if matched_cnt == 0 {
                (empty_bucket_value(func, empty_policy), 0)
              } else {
                (Some(matched_cnt.to_double() * mult), matched_cnt)
              }
            HistogramOverTime =>
              if s_arr.length() == 0 {
                (empty_bucket_value(func, empty_policy), 0)
              } else {
                (Some(s_arr.length().to_double() * mult), s_arr.length())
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
                (Some(sum * mult), s_arr.length())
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
            QuantileOverTime(_) | Compare(_, _, _, _) => (None, 0)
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

  let final_series = apply_second_stage_range(
    series,
    bucket_count,
    plan.second_stage,
  )
  if limits.max_metric_series > 0 &&
    final_series.length() > limits.max_metric_series {
    raise RuntimeError(
      "Range metric series count \{final_series.length()} exceeds EvalLimits.max_metric_series (\{limits.max_metric_series})",
    )
  }

  {
    metric_name: metric_func_name(func),
    is_duration,
    start_ns: range_start,
    end_ns: range_end,
    step_ns,
    empty_policy,
    bucket_count,
    series: final_series,
  }
}
