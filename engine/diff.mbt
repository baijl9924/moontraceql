///|
/// Per-service critical-path self-time delta between baseline and candidate traces.
#derive(Eq, Debug)
pub(all) struct ServiceDelta {
  service_name : String
  baseline_self_ns : Int64
  candidate_self_ns : Int64
  delta_ns : Int64
  baseline_pct : Double
  candidate_pct : Double
}

///|
/// Per-operation (`service:span_name`) latency, call-count, and error delta between
/// two traces, highlighting latency regressions and N+1 call amplifications.
#derive(Eq, Debug)
pub(all) struct OperationDelta {
  service_name : String
  span_name : String
  baseline_count : Int32
  candidate_count : Int32
  baseline_total_ns : Int64
  candidate_total_ns : Int64
  baseline_avg_ns : Int64
  candidate_avg_ns : Int64
  delta_total_ns : Int64
  baseline_errors : Int32
  candidate_errors : Int32
  status_tag : String
}

///|
/// Structural and latency comparison report between a baseline trace and a candidate trace.
#derive(Eq, Debug)
pub(all) struct TraceDiffReport {
  baseline_trace_id : String
  candidate_trace_id : String
  baseline_duration_ns : Int64
  candidate_duration_ns : Int64
  delta_duration_ns : Int64
  duration_ratio : Double
  baseline_span_count : Int32
  candidate_span_count : Int32
  baseline_error_count : Int32
  candidate_error_count : Int32
  service_deltas : Array[ServiceDelta]
  operation_deltas : Array[OperationDelta]
}

///|
priv struct OpAgg {
  service_name : String
  span_name : String
  mut count : Int32
  mut total_ns : Int64
  mut errors : Int32
}

///|
fn count_trace_errors(trace : @model.Trace) -> Int32 {
  let mut errs = 0
  for i = 0; i < trace.spans.length(); i = i + 1 {
    if trace.spans[i].status == Error {
      errs = errs + 1
    }
  }
  errs
}

///|
fn aggregate_operations(trace : @model.Trace) -> Map[String, OpAgg] {
  let map : Map[String, OpAgg] = Map([])
  for i = 0; i < trace.spans.length(); i = i + 1 {
    let sp = trace.spans[i]
    let svc = sp.service_name()
    let key = "\{svc}\u0000\{sp.name}"
    let dur = sp.duration_ns()
    let is_err = if sp.status == Error { 1 } else { 0 }
    match map.get(key) {
      Some(agg) => {
        agg.count = agg.count + 1
        agg.total_ns = agg.total_ns + dur
        agg.errors = agg.errors + is_err
      }
      None =>
        map[key] = {
          service_name: svc,
          span_name: sp.name,
          count: 1,
          total_ns: dur,
          errors: is_err,
        }
    }
  }
  map
}

///|
fn abs_int64(v : Int64) -> Int64 {
  if v < 0L {
    -v
  } else {
    v
  }
}

///|
/// Compares two distributed traces (typically a healthy baseline vs a slower or
/// failing candidate) by critical-path service self-time and per-operation totals.
pub fn diff_traces(
  baseline : @model.Trace,
  candidate : @model.Trace,
) -> TraceDiffReport {
  let base_cp = compute_critical_path(baseline)
  let cand_cp = compute_critical_path(candidate)

  let base_svc : Map[String, ServiceCriticalTime] = Map([])
  let svc_keys : Array[String] = []
  let seen_svc : Map[String, Bool] = Map([])
  for i = 0; i < base_cp.service_breakdown.length(); i = i + 1 {
    let item = base_cp.service_breakdown[i]
    base_svc[item.service_name] = item
    if !seen_svc.contains(item.service_name) {
      seen_svc[item.service_name] = true
      svc_keys.push(item.service_name)
    }
  }
  let cand_svc : Map[String, ServiceCriticalTime] = Map([])
  for i = 0; i < cand_cp.service_breakdown.length(); i = i + 1 {
    let item = cand_cp.service_breakdown[i]
    cand_svc[item.service_name] = item
    if !seen_svc.contains(item.service_name) {
      seen_svc[item.service_name] = true
      svc_keys.push(item.service_name)
    }
  }

  let service_deltas : Array[ServiceDelta] = []
  for i = 0; i < svc_keys.length(); i = i + 1 {
    let sname = svc_keys[i]
    let (b_ns, b_pct) = match base_svc.get(sname) {
      Some(s) => (s.self_time_ns, s.pct_of_trace)
      None => (0L, 0.0)
    }
    let (c_ns, c_pct) = match cand_svc.get(sname) {
      Some(s) => (s.self_time_ns, s.pct_of_trace)
      None => (0L, 0.0)
    }
    service_deltas.push({
      service_name: sname,
      baseline_self_ns: b_ns,
      candidate_self_ns: c_ns,
      delta_ns: c_ns - b_ns,
      baseline_pct: b_pct,
      candidate_pct: c_pct,
    })
  }
  service_deltas.sort_by(fn(a, b) {
    let cmp = abs_int64(b.delta_ns).compare(abs_int64(a.delta_ns))
    if cmp != 0 {
      cmp
    } else {
      a.service_name.compare(b.service_name)
    }
  })

  let base_ops = aggregate_operations(baseline)
  let cand_ops = aggregate_operations(candidate)
  let op_keys : Array[String] = []
  let seen_op : Map[String, Bool] = Map([])
  base_ops.each(fn(k, _) {
    if !seen_op.contains(k) {
      seen_op[k] = true
      op_keys.push(k)
    }
  })
  cand_ops.each(fn(k, _) {
    if !seen_op.contains(k) {
      seen_op[k] = true
      op_keys.push(k)
    }
  })

  let operation_deltas : Array[OperationDelta] = []
  for i = 0; i < op_keys.length(); i = i + 1 {
    let key = op_keys[i]
    let b_opt = base_ops.get(key)
    let c_opt = cand_ops.get(key)
    let (svc, name) = match (b_opt, c_opt) {
      (Some(b), _) => (b.service_name, b.span_name)
      (None, Some(c)) => (c.service_name, c.span_name)
      (None, None) => ("unknown", "")
    }
    let (bc, bt, be) = match b_opt {
      Some(b) => (b.count, b.total_ns, b.errors)
      None => (0, 0L, 0)
    }
    let (cc, ct, ce) = match c_opt {
      Some(c) => (c.count, c.total_ns, c.errors)
      None => (0, 0L, 0)
    }
    let b_avg = if bc > 0 { bt / bc.to_int64() } else { 0L }
    let c_avg = if cc > 0 { ct / cc.to_int64() } else { 0L }
    let delta = ct - bt
    let status_tag = if bc == 0 && cc > 0 {
      "added"
    } else if cc == 0 && bc > 0 {
      "removed"
    } else if delta > 0L || cc > bc || ce > be {
      "regressed"
    } else if delta < 0L || ce < be {
      "improved"
    } else {
      "unchanged"
    }
    operation_deltas.push({
      service_name: svc,
      span_name: name,
      baseline_count: bc,
      candidate_count: cc,
      baseline_total_ns: bt,
      candidate_total_ns: ct,
      baseline_avg_ns: b_avg,
      candidate_avg_ns: c_avg,
      delta_total_ns: delta,
      baseline_errors: be,
      candidate_errors: ce,
      status_tag,
    })
  }
  operation_deltas.sort_by(fn(a, b) {
    let cmp = abs_int64(b.delta_total_ns).compare(abs_int64(a.delta_total_ns))
    if cmp != 0 {
      cmp
    } else {
      let svc_cmp = a.service_name.compare(b.service_name)
      if svc_cmp != 0 {
        svc_cmp
      } else {
        a.span_name.compare(b.span_name)
      }
    }
  })

  let ratio = if baseline.trace_duration_ns > 0L {
    let raw = candidate.trace_duration_ns.to_double() /
      baseline.trace_duration_ns.to_double()
    (raw * 100.0).round() / 100.0
  } else {
    0.0
  }

  {
    baseline_trace_id: baseline.trace_id,
    candidate_trace_id: candidate.trace_id,
    baseline_duration_ns: baseline.trace_duration_ns,
    candidate_duration_ns: candidate.trace_duration_ns,
    delta_duration_ns: candidate.trace_duration_ns - baseline.trace_duration_ns,
    duration_ratio: ratio,
    baseline_span_count: baseline.spans.length(),
    candidate_span_count: candidate.spans.length(),
    baseline_error_count: count_trace_errors(baseline),
    candidate_error_count: count_trace_errors(candidate),
    service_deltas,
    operation_deltas,
  }
}

///|
fn format_signed_duration(ns : Int64) -> String {
  if ns > 0L {
    "+\{@model.format_duration_ns(ns)}"
  } else {
    @model.format_duration_ns(ns)
  }
}

///|
/// Formats a `TraceDiffReport` into a concise terminal regression report.
pub fn render_trace_diff(report : TraceDiffReport) -> String {
  let buf = StringBuilder()
  buf.write_string(
    "Trace Diff: \{report.baseline_trace_id} -> \{report.candidate_trace_id}\n",
  )
  buf.write_string(
    "  Total duration: \{@model.format_duration_ns(report.baseline_duration_ns)} -> \{@model.format_duration_ns(report.candidate_duration_ns)} (\{format_signed_duration(report.delta_duration_ns)}, \{report.duration_ratio}x)\n",
  )
  buf.write_string(
    "  Spans: \{report.baseline_span_count} -> \{report.candidate_span_count} | Errors: \{report.baseline_error_count} -> \{report.candidate_error_count}\n",
  )
  buf.write_string("  Critical-Path Service Shifts:\n")
  for i = 0; i < report.service_deltas.length(); i = i + 1 {
    let s = report.service_deltas[i]
    buf.write_string(
      "    - \{s.service_name}: \{@model.format_duration_ns(s.baseline_self_ns)} -> \{@model.format_duration_ns(s.candidate_self_ns)} (\{format_signed_duration(s.delta_ns)})\n",
    )
  }
  buf.write_string("  Operation Breakdown:\n")
  for i = 0; i < report.operation_deltas.length(); i = i + 1 {
    let op = report.operation_deltas[i]
    buf.write_string(
      "    - [\{op.status_tag}] \{op.service_name}:\{op.span_name} calls \{op.baseline_count}->\{op.candidate_count}, total \{@model.format_duration_ns(op.baseline_total_ns)}->\{@model.format_duration_ns(op.candidate_total_ns)} (\{format_signed_duration(op.delta_total_ns)}), errors \{op.baseline_errors}->\{op.candidate_errors}\n",
    )
  }
  buf.to_string()
}
