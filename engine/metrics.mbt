///|
fn metric_func_name(func : @ast.MetricFunc) -> String {
  match func {
    Rate => "rate"
    CountOverTime => "count_over_time"
    AvgOverTime => "avg_over_time"
    MinOverTime => "min_over_time"
    MaxOverTime => "max_over_time"
    SumOverTime => "sum_over_time"
    QuantileOverTime(qs) => {
      let buf = StringBuilder()
      buf.write_string("quantile_over_time(")
      for i = 0; i < qs.length(); i = i + 1 {
        if i > 0 {
          buf.write_string(", ")
        }
        buf.write_string("p=\{qs[i]}")
      }
      buf.write_char(')')
      buf.to_string()
    }
    HistogramOverTime => "histogram_over_time"
    Compare(_, _, _, _) => "compare"
  }
}

///|
fn compute_store_window_secs(store : @model.TraceStore) -> Double {
  if store.traces.length() == 0 {
    return 1.0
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
  let diff_ns = max_t - min_t
  if diff_ns <= 0L {
    1.0
  } else {
    diff_ns.to_double() / 1_000_000_000.0
  }
}

///|
/// Tempo v2.9.5 power-of-2 bucketizer: rounds integer/nanosecond values >= 2 up to
/// the smallest power of 2 >= v (`2^ceil(log2(v))`). Values < 2 return `None`.
pub fn log2_bucketize(raw : Double) -> Double? {
  if raw < 2.0 {
    return None
  }
  let mut p = 2.0
  while p < raw {
    p = p * 2.0
  }
  Some(p)
}

///|
fn format_bucket_bound(val : Double, is_duration : Bool) -> String {
  if is_duration {
    val.to_string()
  } else {
    let rounded = val.round()
    if (val - rounded).abs() < 0.000000001 &&
      rounded >= 0.0 &&
      rounded <= 9007199254740991.0 {
      rounded.to_int64().to_string()
    } else {
      val.to_string()
    }
  }
}

///|
/// Computes Tempo v2.9.5 power-of-2 histogram buckets (`(upper_bound, count)` sorted ascending).
/// For duration metrics, inputs are in seconds and bucketized at nanosecond resolution then
/// converted back to seconds (`2^k / 1e9`, matching Tempo's `__bucket` series).
fn compute_log2_buckets(
  values : Array[Double],
  is_duration : Bool,
) -> Array[(Double, Int32)] {
  let counts : Map[Double, Int32] = Map([])
  let keys : Array[Double] = []
  for i = 0; i < values.length(); i = i + 1 {
    let raw = if is_duration {
      (values[i] * 1_000_000_000.0).round()
    } else {
      values[i]
    }
    match log2_bucketize(raw) {
      Some(b_raw) => {
        let bound = if is_duration { b_raw / 1_000_000_000.0 } else { b_raw }
        match counts.get(bound) {
          Some(c) => counts[bound] = c + 1
          None => {
            counts[bound] = 1
            keys.push(bound)
          }
        }
      }
      None => ()
    }
  }
  keys.sort()
  let out : Array[(Double, Int32)] = []
  for i = 0; i < keys.length(); i = i + 1 {
    let k = keys[i]
    out.push((k, counts.get(k).unwrap_or(0)))
  }
  out
}

///|
/// Tempo v2.9.5 Log2 exponential-bucket quantile estimator.
/// Given power-of-2 buckets `(upper, count)`, interpolates within the target bucket
/// `(upper/2, upper]` via `(upper / 2) * 2^((ceil(p * N) - cum) / count)`.
/// Falls back to exact linear quantile when inputs have no values >= 2 (e.g. small floats
/// or negative attributes).
fn tempo_quantile(
  sorted : Array[Double],
  p : Double,
  is_duration : Bool,
  all_int_or_dur : Bool,
) -> Double {
  if sorted.length() == 0 {
    return 0.0
  }
  let clamped = if p < 0.0 { 0.0 } else if p > 1.0 { 1.0 } else { p }
  if all_int_or_dur {
    let buckets = compute_log2_buckets(sorted, is_duration)
    if buckets.length() > 0 {
      let mut total = 0
      for i = 0; i < buckets.length(); i = i + 1 {
        total = total + buckets[i].1
      }
      let raw_rank = (clamped * total.to_double()).ceil()
      let rank = if raw_rank < 1.0 { 1.0 } else { raw_rank }
      let mut cum = 0.0
      for i = 0; i < buckets.length(); i = i + 1 {
        let (upper, cnt) = buckets[i]
        let cnt_d = cnt.to_double()
        if cum + cnt_d >= rank {
          let lower = if i == 0 { upper / 2.0 } else { buckets[i - 1].0 }
          let frac = (rank - cum) / cnt_d
          return lower * @math.pow(upper / lower, frac)
        }
        cum = cum + cnt_d
      }
      return buckets[buckets.length() - 1].0
    }
  }
  linear_quantile(sorted, clamped)
}

///|
fn linear_quantile(sorted : Array[Double], p : Double) -> Double {
  let n = sorted.length()
  if n == 0 {
    return 0.0
  }
  if n == 1 {
    return sorted[0]
  }
  let clamped = if p < 0.0 { 0.0 } else if p > 1.0 { 1.0 } else { p }
  let rank = clamped * (n - 1).to_double()
  let lo = rank.floor().to_int()
  let hi = rank.ceil().to_int()
  if lo == hi {
    sorted[lo]
  } else {
    let frac = rank - lo.to_double()
    sorted[lo] + frac * (sorted[hi] - sorted[lo])
  }
}

///|
/// Builds Grafana Tempo v2.9.5 power-of-2 histogram buckets (in seconds for duration,
/// power-of-2 bounds for numeric attributes).
fn build_histogram(
  values : Array[Double],
  is_duration : Bool,
) -> Array[HistogramBucket] {
  let log2_b = compute_log2_buckets(values, is_duration)
  let buckets : Array[HistogramBucket] = []
  for i = 0; i < log2_b.length(); i = i + 1 {
    let (bound, cnt) = log2_b[i]
    buckets.push({
      le_label: format_bucket_bound(bound, is_duration),
      count: cnt,
    })
  }
  buckets
}

///|
fn format_metric_value(
  value_opt : Double?,
  is_duration : Bool,
  func : @ast.MetricFunc,
) -> String {
  match value_opt {
    None => "N/A (no numeric samples)"
    Some(value) =>
      match func {
        Rate => {
          let scaled = (value * 100.0).round() / 100.0
          "\{scaled}/s"
        }
        CountOverTime | Compare(_, _, _, _) =>
          value.round().to_int64().to_string()
        HistogramOverTime => "\{value.round().to_int64()} samples"
        _ =>
          if is_duration {
            @model.format_duration_ns(
              (value * 1_000_000_000.0).round().to_int64(),
            )
          } else {
            let scaled = (value * 100.0).round() / 100.0
            scaled.to_string()
          }
      }
  }
}

///|
/// Encodes a label tuple with unambiguous length-prefixed framing so arbitrary
/// delimiters (such as `|` or `=`) inside label values can never collide.
fn encode_group_key(labels : Array[(String, String)]) -> String {
  let buf = StringBuilder()
  for i = 0; i < labels.length(); i = i + 1 {
    let (k, v) = labels[i]
    buf.write_string("\{k.length()}:\{k}=\{v.length()}:\{v};")
  }
  buf.to_string()
}

///|
fn clone_labels_with_quantile(
  labels : Array[(String, String)],
  q : Double,
) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  for i = 0; i < labels.length(); i = i + 1 {
    out.push(labels[i])
  }
  out.push(("quantile", q.to_string()))
  out
}

///|
/// Collects compare-eligible attributes from a span (excluding durations and high-cardinality IDs).
fn collect_compare_attrs(
  trace : @model.Trace,
  span : @model.Span,
) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  out.push(("name", span.name))
  out.push(("status", span.status.to_string()))
  out.push(("kind", span.kind.to_string()))
  if trace.root_name != "" {
    out.push(("rootName", trace.root_name))
  }
  if trace.root_service_name != "" {
    out.push(("rootServiceName", trace.root_service_name))
  }
  if span.instrumentation_name != "" {
    out.push(("instrumentation:name", span.instrumentation_name))
  }
  if span.instrumentation_version != "" {
    out.push(("instrumentation:version", span.instrumentation_version))
  }
  let res_keys : Array[String] = []
  span.resource_attrs.each(fn(k, _) { res_keys.push(k) })
  res_keys.sort()
  for i = 0; i < res_keys.length(); i = i + 1 {
    let k = res_keys[i]
    match span.resource_attrs.get(k) {
      Some(Duration(_)) | Some(Nil) | None => ()
      Some(v) => out.push(("resource.\{k}", v.to_display_string()))
    }
  }
  let span_keys : Array[String] = []
  span.span_attrs.each(fn(k, _) { span_keys.push(k) })
  span_keys.sort()
  for i = 0; i < span_keys.length(); i = i + 1 {
    let k = span_keys[i]
    match span.span_attrs.get(k) {
      Some(Duration(_)) | Some(Nil) | None => ()
      Some(v) => out.push(("span.\{k}", v.to_display_string()))
    }
  }
  out
}

///|
fn is_compare_selection(
  trace : @model.Trace,
  span : @model.Span,
  filter_expr : @ast.FieldExpr,
  start_ns : Int64,
  end_ns : Int64,
  regex_cache : Map[String, @regex.Regex],
) -> Bool raise EvalError {
  if start_ns > 0L && end_ns > 0L {
    let ts = span.start_time_unix_nano
    if ts <= start_ns || ts > end_ns {
      return false
    }
  }
  is_truthy(eval_field_value(trace, span, filter_expr, regex_cache))
}

///|
fn eval_compare_snapshot(
  store : @model.TraceStore,
  matched_traces : Array[MatchedTrace],
  filter_expr : @ast.FieldExpr,
  top_n : Int32,
  start_ns : Int64,
  end_ns : Int64,
  window_secs : Double,
  hint_cfg : HintConfig,
  regex_cache : Map[String, @regex.Regex],
) -> MetricsResult raise EvalError {
  let mult = hint_metric_multiplier(hint_cfg)
  let baselines : Map[String, Map[String, Int32]] = Map([])
  let selections : Map[String, Map[String, Int32]] = Map([])
  let baseline_totals : Map[String, Int32] = Map([])
  let selection_totals : Map[String, Int32] = Map([])
  let attr_order : Array[String] = []
  let attr_seen : Map[String, Bool] = Map([])

  for i = 0; i < matched_traces.length(); i = i + 1 {
    let mt = matched_traces[i]
    let trace = match store.get_trace(mt.trace_id) {
      Some(t) => t
      None => continue
    }
    for j = 0; j < mt.matched_span_indices.length(); j = j + 1 {
      let sp = trace.spans[mt.matched_span_indices[j]]
      let in_sel = is_compare_selection(
        trace, sp, filter_expr, start_ns, end_ns, regex_cache,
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
        match target_map.get(a_name) {
          Some(vals) => vals[a_val] = vals.get(a_val).unwrap_or(0) + 1
          None => {
            let m : Map[String, Int32] = Map([])
            m[a_val] = 1
            target_map[a_name] = m
          }
        }
        target_totals[a_name] = target_totals.get(a_name).unwrap_or(0) + 1
      }
    }
  }

  attr_order.sort()
  let series : Array[MetricSeries] = []
  let too_many : Array[String] = []

  fn emit_group(
    meta_type : String,
    source : Map[String, Map[String, Int32]],
    erred_set : Map[String, Bool],
  ) -> Unit {
    for i = 0; i < attr_order.length(); i = i + 1 {
      let a_name = attr_order[i]
      match source.get(a_name) {
        None => ()
        Some(val_map) => {
          let entries : Array[(String, Int32)] = []
          val_map.each(fn(v, c) { entries.push((v, c)) })
          entries.sort_by(fn(a, b) {
            let cmp = b.1.compare(a.1)
            if cmp != 0 {
              cmp
            } else {
              lexical_compare_str(a.0, b.0)
            }
          })
          if entries.length() > top_n {
            erred_set[a_name] = true
          }
          let take = if entries.length() < top_n {
            entries.length()
          } else {
            top_n
          }
          for t = 0; t < take; t = t + 1 {
            let (v, c) = entries[t]
            let scaled = c.to_double() * mult
            series.push({
              labels: [("__meta_type", meta_type), (a_name, v)],
              value: Some(scaled),
              sample_count: c,
              matched_span_count: c,
              formatted_value: scaled.round().to_int64().to_string(),
              buckets: [],
              exemplars: [],
            })
          }
        }
      }
    }
  }

  let erred_set : Map[String, Bool] = Map([])
  emit_group("baseline", baselines, erred_set)
  emit_group("selection", selections, erred_set)
  for i = 0; i < attr_order.length(); i = i + 1 {
    let a_name = attr_order[i]
    match baseline_totals.get(a_name) {
      Some(c) => {
        let scaled = c.to_double() * mult
        series.push({
          labels: [("__meta_type", "baseline_total"), (a_name, "")],
          value: Some(scaled),
          sample_count: c,
          matched_span_count: c,
          formatted_value: scaled.round().to_int64().to_string(),
          buckets: [],
          exemplars: [],
        })
      }
      None => ()
    }
    match selection_totals.get(a_name) {
      Some(c) => {
        let scaled = c.to_double() * mult
        series.push({
          labels: [("__meta_type", "selection_total"), (a_name, "")],
          value: Some(scaled),
          sample_count: c,
          matched_span_count: c,
          formatted_value: scaled.round().to_int64().to_string(),
          buckets: [],
          exemplars: [],
        })
      }
      None => ()
    }
    if erred_set.contains(a_name) {
      too_many.push(a_name)
    }
  }
  for i = 0; i < too_many.length(); i = i + 1 {
    series.push({
      labels: [("__meta_error", "__too_many_values__"), (too_many[i], "")],
      value: None,
      sample_count: 0,
      matched_span_count: 0,
      formatted_value: "N/A",
      buckets: [],
      exemplars: [],
    })
  }
  { metric_name: "compare", is_duration: false, window_secs, series, }
}

///|
fn apply_second_stage_snapshot(
  series : Array[MetricSeries],
  second_stage : (@ast.MetricsSecondStageOp, Int32)?,
) -> Array[MetricSeries] {
  match second_stage {
    None => series
    Some((op, limit)) => {
      let valid : Array[MetricSeries] = []
      for i = 0; i < series.length(); i = i + 1 {
        if series[i].value is Some(_) {
          valid.push(series[i])
        }
      }
      valid.sort_by(fn(a, b) {
        let av = a.value.unwrap()
        let bv = b.value.unwrap()
        let cmp = match op {
          TopK => bv.compare(av)
          BottomK => av.compare(bv)
        }
        if cmp != 0 {
          cmp
        } else {
          lexical_compare_str(
            encode_group_key(a.labels),
            encode_group_key(b.labels),
          )
        }
      })
      if valid.length() <= limit {
        valid
      } else {
        let out : Array[MetricSeries] = []
        for i = 0; i < limit; i = i + 1 {
          out.push(valid[i])
        }
        out
      }
    }
  }
}

///|
const MAX_EXEMPLARS_PER_SERIES : Int32 = 16

///|
fn eval_metrics(
  store : @model.TraceStore,
  matched_traces : Array[MatchedTrace],
  func : @ast.MetricFunc,
  attr_opt : @ast.AttributeRef?,
  group_by : Array[@ast.AttributeRef],
  second_stage : (@ast.MetricsSecondStageOp, Int32)?,
  hint_cfg : HintConfig,
  regex_cache : Map[String, @regex.Regex],
) -> MetricsResult raise EvalError {
  let window_secs = compute_store_window_secs(store)
  match func {
    Compare(filter_expr, top_n, start_ns, end_ns) =>
      return eval_compare_snapshot(
        store, matched_traces, filter_expr, top_n, start_ns, end_ns, window_secs,
        hint_cfg, regex_cache,
      )
    _ => ()
  }
  let mult = hint_metric_multiplier(hint_cfg)
  let group_labels : Map[String, Array[(String, String)]] = Map([])
  let group_samples : Map[String, Array[Double]] = Map([])
  let group_counts : Map[String, Int32] = Map([])
  let group_exemplars : Map[String, Array[MetricExemplar]] = Map([])
  let group_order : Array[String] = []
  let mut is_duration = false
  let mut saw_any_val = false
  let mut saw_float = false

  match attr_opt {
    Some(IntrinsicRef(Duration | TraceDuration | EventTimeSinceStart)) =>
      is_duration = true
    _ => ()
  }

  for i = 0; i < matched_traces.length(); i = i + 1 {
    let mt = matched_traces[i]
    let trace = match store.get_trace(mt.trace_id) {
      Some(t) => t
      None => continue
    }
    for j = 0; j < mt.matched_span_indices.length(); j = j + 1 {
      let sp = trace.spans[mt.matched_span_indices[j]]
      let labels : Array[(String, String)] = []
      for k = 0; k < group_by.length(); k = k + 1 {
        let gname = @ast.format_attr_ref(group_by[k])
        let gval = resolve_attr(trace, sp, group_by[k]).to_display_string()
        labels.push((gname, gval))
      }
      let gkey = encode_group_key(labels)
      if !group_counts.contains(gkey) {
        group_order.push(gkey)
        group_labels[gkey] = labels
        group_samples[gkey] = []
        group_counts[gkey] = 0
        group_exemplars[gkey] = []
      }
      group_counts[gkey] = group_counts.get(gkey).unwrap() + 1

      let mut obs_val : Double? = None
      match attr_opt {
        Some(attr) => {
          let v = resolve_attr(trace, sp, attr)
          match v {
            Duration(ns) => {
              if !saw_any_val {
                is_duration = true
                saw_any_val = true
              }
              // Grafana Tempo v2.9.5 reports duration metrics in seconds.
              let d = ns.to_double() / 1_000_000_000.0
              group_samples.get(gkey).unwrap().push(d)
              obs_val = Some(d)
            }
            Int(n) => {
              saw_any_val = true
              is_duration = false
              let d = n.to_double()
              group_samples.get(gkey).unwrap().push(d)
              obs_val = Some(d)
            }
            Float(f) => {
              saw_any_val = true
              saw_float = true
              is_duration = false
              group_samples.get(gkey).unwrap().push(f)
              obs_val = Some(f)
            }
            _ => ()
          }
        }
        None => ()
      }
      if hint_cfg.exemplars {
        let ex_arr = group_exemplars.get(gkey).unwrap()
        if ex_arr.length() < MAX_EXEMPLARS_PER_SERIES {
          ex_arr.push({
            trace_id: trace.trace_id,
            span_id: sp.span_id,
            timestamp_ns: sp.start_time_unix_nano,
            value: obs_val,
          })
        }
      }
    }
  }

  group_order.sort()
  let series : Array[MetricSeries] = []
  for i = 0; i < group_order.length(); i = i + 1 {
    let gkey = group_order[i]
    let labels = group_labels.get(gkey).unwrap()
    let samples = group_samples.get(gkey).unwrap()
    let matched_count = group_counts.get(gkey).unwrap()
    let exemplars = group_exemplars.get(gkey).unwrap()
    samples.sort()
    match func {
      QuantileOverTime(qs) =>
        for q_idx = 0; q_idx < qs.length(); q_idx = q_idx + 1 {
          let p = qs[q_idx]
          let q_labels = if qs.length() > 1 {
            clone_labels_with_quantile(labels, p)
          } else {
            labels
          }
          let val_opt : Double? = if samples.length() == 0 {
            None
          } else {
            Some(tempo_quantile(samples, p, is_duration, !saw_float))
          }
          series.push({
            labels: q_labels,
            value: val_opt,
            sample_count: samples.length(),
            matched_span_count: matched_count,
            formatted_value: format_metric_value(val_opt, is_duration, func),
            buckets: [],
            exemplars,
          })
        }
      _ => {
        let (val_opt, eff_sample_count, buckets) : (
          Double?,
          Int32,
          Array[HistogramBucket],
        ) = match func {
          Rate =>
            (
              Some(matched_count.to_double() * mult / window_secs),
              matched_count,
              [],
            )
          CountOverTime =>
            (Some(matched_count.to_double() * mult), matched_count, [])
          AvgOverTime =>
            if samples.length() == 0 {
              (None, 0, [])
            } else {
              let mut s = 0.0
              for k = 0; k < samples.length(); k = k + 1 {
                s = s + samples[k]
              }
              (Some(s / samples.length().to_double()), samples.length(), [])
            }
          SumOverTime =>
            if samples.length() == 0 {
              (None, 0, [])
            } else {
              let mut s = 0.0
              for k = 0; k < samples.length(); k = k + 1 {
                s = s + samples[k]
              }
              (Some(s * mult), samples.length(), [])
            }
          MinOverTime =>
            if samples.length() == 0 {
              (None, 0, [])
            } else {
              (Some(samples[0]), samples.length(), [])
            }
          MaxOverTime =>
            if samples.length() == 0 {
              (None, 0, [])
            } else {
              (Some(samples[samples.length() - 1]), samples.length(), [])
            }
          HistogramOverTime => {
            let b = build_histogram(samples, is_duration)
            let mut bkt_total = 0
            for bi = 0; bi < b.length(); bi = bi + 1 {
              bkt_total = bkt_total + b[bi].count
            }
            (Some(bkt_total.to_double() * mult), bkt_total, b)
          }
          QuantileOverTime(_) | Compare(_, _, _, _) => (None, 0, [])
        }
        series.push({
          labels,
          value: val_opt,
          sample_count: eff_sample_count,
          matched_span_count: matched_count,
          formatted_value: format_metric_value(val_opt, is_duration, func),
          buckets,
          exemplars,
        })
      }
    }
  }
  let final_series = apply_second_stage_snapshot(series, second_stage)
  {
    metric_name: metric_func_name(func),
    is_duration,
    window_secs,
    series: final_series,
  }
}
