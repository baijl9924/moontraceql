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
fn build_histogram(
  values : Array[Double],
  is_duration : Bool,
) -> Array[HistogramBucket] {
  let bounds : Array[(Double, String)] = if is_duration {
    [
      (10_000_000.0, "10ms"),
      (50_000_000.0, "50ms"),
      (100_000_000.0, "100ms"),
      (250_000_000.0, "250ms"),
      (500_000_000.0, "500ms"),
      (1_000_000_000.0, "1s"),
      (5_000_000_000.0, "5s"),
    ]
  } else {
    [
      (10.0, "10"),
      (50.0, "50"),
      (100.0, "100"),
      (500.0, "500"),
      (1000.0, "1000"),
      (5000.0, "5000"),
    ]
  }
  let buckets : Array[HistogramBucket] = []
  for i = 0; i < bounds.length(); i = i + 1 {
    let (limit, label) = bounds[i]
    let mut c = 0
    for j = 0; j < values.length(); j = j + 1 {
      if values[j] <= limit {
        c = c + 1
      }
    }
    buckets.push({ le_label: label, count: c, })
  }
  buckets.push({ le_label: "+Inf", count: values.length(), })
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
        CountOverTime => value.round().to_int64().to_string()
        HistogramOverTime => "\{value.round().to_int64()} samples"
        _ =>
          if is_duration {
            @model.format_duration_ns(value.round().to_int64())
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
fn eval_metrics(
  store : @model.TraceStore,
  matched_traces : Array[MatchedTrace],
  func : @ast.MetricFunc,
  attr_opt : @ast.AttributeRef?,
  group_by : Array[@ast.AttributeRef],
) -> MetricsResult {
  let window_secs = compute_store_window_secs(store)
  let group_labels : Map[String, Array[(String, String)]] = Map([])
  let group_samples : Map[String, Array[Double]] = Map([])
  let group_counts : Map[String, Int32] = Map([])
  let group_order : Array[String] = []
  let mut is_duration = false
  let mut saw_any_val = false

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
      }
      group_counts[gkey] = group_counts.get(gkey).unwrap() + 1

      match attr_opt {
        Some(attr) => {
          let v = resolve_attr(trace, sp, attr)
          match v {
            Duration(ns) => {
              if !saw_any_val {
                is_duration = true
                saw_any_val = true
              }
              group_samples.get(gkey).unwrap().push(ns.to_double())
            }
            Int(n) => {
              saw_any_val = true
              is_duration = false
              group_samples.get(gkey).unwrap().push(n.to_double())
            }
            Float(f) => {
              saw_any_val = true
              is_duration = false
              group_samples.get(gkey).unwrap().push(f)
            }
            _ => ()
          }
        }
        None => ()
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
            Some(linear_quantile(samples, p))
          }
          series.push({
            labels: q_labels,
            value: val_opt,
            sample_count: samples.length(),
            matched_span_count: matched_count,
            formatted_value: format_metric_value(val_opt, is_duration, func),
            buckets: [],
          })
        }
      _ => {
        let (val_opt, eff_sample_count, buckets) : (
          Double?,
          Int32,
          Array[HistogramBucket],
        ) = match func {
          Rate =>
            (Some(matched_count.to_double() / window_secs), matched_count, [])
          CountOverTime => (Some(matched_count.to_double()), matched_count, [])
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
              (Some(s), samples.length(), [])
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
            (Some(samples.length().to_double()), samples.length(), b)
          }
          QuantileOverTime(_) => (None, 0, [])
        }
        series.push({
          labels,
          value: val_opt,
          sample_count: eff_sample_count,
          matched_span_count: matched_count,
          formatted_value: format_metric_value(val_opt, is_duration, func),
          buckets,
        })
      }
    }
  }
  { metric_name: metric_func_name(func), is_duration, window_secs, series, }
}
