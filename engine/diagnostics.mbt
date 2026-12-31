///|
/// A single span's contribution on a trace's wall-clock critical path.
#derive(Eq, Debug)
pub(all) struct CriticalPathSegment {
  span_index : Int32
  span_id : String
  service_name : String
  span_name : String
  self_time_ns : Int64
  total_time_ns : Int64
  pct_of_trace : Double
}

///|
/// Aggregated critical-path time attributed to a single service.
#derive(Eq, Debug)
pub(all) struct ServiceCriticalTime {
  service_name : String
  self_time_ns : Int64
  pct_of_trace : Double
}

///|
/// Complete critical-path analysis report for a distributed trace.
/// Inferred from parent-child wall-clock interval overlap; includes data quality
/// indicators when a trace has multiple roots, orphan spans, or clock skew.
#derive(Eq, Debug)
pub(all) struct CriticalPathReport {
  trace_id : String
  total_duration_ns : Int64
  selected_root_duration_ns : Int64
  attributed_duration_ns : Int64
  unattributed_duration_ns : Int64
  root_count : Int32
  orphan_count : Int32
  clock_skew_count : Int32
  data_quality_notes : Array[String]
  segments : Array[CriticalPathSegment]
  service_breakdown : Array[ServiceCriticalTime]
  critical_span_ids : Array[String]
}

///|
/// Computes the wall-clock critical path of a distributed trace using backward
/// child-completion traversal (O(k log k) sorted-child sweep per visited node).
pub fn compute_critical_path(trace : @model.Trace) -> CriticalPathReport {
  if trace.root_index < 0 || trace.spans.length() == 0 {
    return {
      trace_id: trace.trace_id,
      total_duration_ns: 0L,
      selected_root_duration_ns: 0L,
      attributed_duration_ns: 0L,
      unattributed_duration_ns: 0L,
      root_count: trace.root_count,
      orphan_count: trace.orphan_count,
      clock_skew_count: trace.clock_skew_count,
      data_quality_notes: [],
      segments: [],
      service_breakdown: [],
      critical_span_ids: [],
    }
  }
  let self_times : Map[Int32, Int64] = Map([])
  let visited_order : Array[Int32] = []
  let on_path : Map[Int32, Bool] = Map([])
  let visited : Map[Int32, Bool] = Map([])

  fn add_self_time(idx : Int32, delta : Int64) -> Unit {
    if !on_path.contains(idx) {
      on_path[idx] = true
      visited_order.push(idx)
    }
    let prev = match self_times.get(idx) {
      Some(v) => v
      None => 0L
    }
    let add = if delta > 0L { delta } else { 0L }
    self_times[idx] = prev + add
  }

  // Accounts for one span and returns the children on its path, latest first,
  // each with the part of the window that it covers
  fn visit(
    idx : Int32,
    win_start : Int64,
    win_end : Int64,
  ) -> Array[(Int32, Int64, Int64)] {
    let picked : Array[(Int32, Int64, Int64)] = []
    if visited.contains(idx) {
      return picked
    }
    visited[idx] = true
    let sp = trace.spans[idx]
    let eff_start = if sp.start_time_unix_nano > win_start {
      sp.start_time_unix_nano
    } else {
      win_start
    }
    let eff_end = if sp.end_time_unix_nano < win_end {
      sp.end_time_unix_nano
    } else {
      win_end
    }
    add_self_time(idx, 0L)
    if eff_end <= eff_start {
      return picked
    }

    // Sort candidate children once by end_time descending, then start_time ascending (O(k log k)).
    let sorted_children : Array[Int32] = []
    for i = 0; i < sp.children.length(); i = i + 1 {
      let cidx = sp.children[i]
      if !visited.contains(cidx) {
        let csp = trace.spans[cidx]
        if csp.end_time_unix_nano > eff_start &&
          csp.start_time_unix_nano < eff_end &&
          csp.end_time_unix_nano > csp.start_time_unix_nano {
          sorted_children.push(cidx)
        }
      }
    }
    sorted_children.sort_by(fn(a, b) {
      let end_cmp = trace.spans[b].end_time_unix_nano.compare(
        trace.spans[a].end_time_unix_nano,
      )
      if end_cmp != 0 {
        end_cmp
      } else {
        trace.spans[a].start_time_unix_nano.compare(
          trace.spans[b].start_time_unix_nano,
        )
      }
    })

    let mut cursor = eff_end
    let mut ptr = 0
    let k = sorted_children.length()
    while cursor > eff_start {
      let mut best_child = -1
      let mut best_start = cursor
      // Advance across all children covering `cursor`; pick the earliest start (blocks longest).
      while ptr < k &&
            trace.spans[sorted_children[ptr]].end_time_unix_nano >= cursor {
        let cidx = sorted_children[ptr]
        ptr = ptr + 1
        if visited.contains(cidx) {
          continue
        }
        let csp = trace.spans[cidx]
        if csp.start_time_unix_nano < cursor {
          let c_start = if csp.start_time_unix_nano < eff_start {
            eff_start
          } else {
            csp.start_time_unix_nano
          }
          if best_child == -1 || c_start < best_start {
            best_child = cidx
            best_start = c_start
          }
        }
      }
      // If no child covers `cursor`, pick the next remaining child ending latest before `cursor`.
      if best_child < 0 {
        while ptr < k {
          let cidx = sorted_children[ptr]
          let csp = trace.spans[cidx]
          if csp.end_time_unix_nano <= eff_start {
            ptr = k
            break
          }
          ptr = ptr + 1
          if visited.contains(cidx) {
            continue
          }
          if csp.start_time_unix_nano < cursor {
            best_child = cidx
            break
          }
        }
      }
      if best_child < 0 {
        add_self_time(idx, cursor - eff_start)
        break
      }
      let csp = trace.spans[best_child]
      let clamped_end = if csp.end_time_unix_nano > cursor {
        cursor
      } else {
        csp.end_time_unix_nano
      }
      if cursor > clamped_end {
        add_self_time(idx, cursor - clamped_end)
      }
      let clamped_start = if csp.start_time_unix_nano < eff_start {
        eff_start
      } else {
        csp.start_time_unix_nano
      }
      picked.push((best_child, clamped_start, clamped_end))
      if clamped_start >= cursor {
        break
      }
      cursor = clamped_start
    }
    picked
  }

  let root = trace.spans[trace.root_index]
  let selected_root_duration_ns = root.duration_ns()
  // An explicit stack, because traces can be deeper than the call stack
  let pending = [
    (trace.root_index, root.start_time_unix_nano, root.end_time_unix_nano),
  ]
  while pending.pop() is Some((idx, win_start, win_end)) {
    let picked = visit(idx, win_start, win_end)
    picked.rev_in_place()
    pending.append(picked)
  }

  let denom = if trace.trace_duration_ns > 0L {
    trace.trace_duration_ns.to_double()
  } else {
    1.0
  }
  let segments : Array[CriticalPathSegment] = []
  let critical_span_ids : Array[String] = []
  let svc_totals : Map[String, Int64] = Map([])
  let svc_names : Array[String] = []
  let mut attributed_duration_ns = 0L

  for i = 0; i < visited_order.length(); i = i + 1 {
    let idx = visited_order[i]
    let sp = trace.spans[idx]
    let st = self_times.get(idx).unwrap_or(0L)
    attributed_duration_ns = attributed_duration_ns + st
    let pct = (st.to_double() / denom * 1000.0).round() / 10.0
    segments.push({
      span_index: idx,
      span_id: sp.span_id,
      service_name: sp.service_name(),
      span_name: sp.name,
      self_time_ns: st,
      total_time_ns: sp.duration_ns(),
      pct_of_trace: pct,
    })
    critical_span_ids.push(sp.span_id)
    let sname = sp.service_name()
    match svc_totals.get(sname) {
      Some(prev) => svc_totals[sname] = prev + st
      None => {
        svc_names.push(sname)
        svc_totals[sname] = st
      }
    }
  }

  let service_breakdown : Array[ServiceCriticalTime] = []
  for i = 0; i < svc_names.length(); i = i + 1 {
    let sname = svc_names[i]
    let st = svc_totals.get(sname).unwrap_or(0L)
    let pct = (st.to_double() / denom * 1000.0).round() / 10.0
    service_breakdown.push({
      service_name: sname,
      self_time_ns: st,
      pct_of_trace: pct,
    })
  }
  service_breakdown.sort_by(fn(a, b) { b.self_time_ns.compare(a.self_time_ns) })

  let unattributed_duration_ns = if trace.trace_duration_ns >
    attributed_duration_ns {
    trace.trace_duration_ns - attributed_duration_ns
  } else {
    0L
  }
  let data_quality_notes : Array[String] = []
  if trace.root_count > 1 {
    data_quality_notes.push(
      "Trace has \{trace.root_count} roots; critical path follows earliest root `\{root.span_id}` (\{@model.format_duration_ns(selected_root_duration_ns)} of \{@model.format_duration_ns(trace.trace_duration_ns)} trace window).",
    )
  }
  if trace.orphan_count > 0 {
    data_quality_notes.push(
      "Trace contains \{trace.orphan_count} orphan span(s) whose parentSpanId was not present.",
    )
  }
  if trace.clock_skew_count > 0 {
    data_quality_notes.push(
      "Trace has \{trace.clock_skew_count} span(s) with clock skew or inverted timestamps.",
    )
  }

  {
    trace_id: trace.trace_id,
    total_duration_ns: trace.trace_duration_ns,
    selected_root_duration_ns,
    attributed_duration_ns,
    unattributed_duration_ns,
    root_count: trace.root_count,
    orphan_count: trace.orphan_count,
    clock_skew_count: trace.clock_skew_count,
    data_quality_notes,
    segments,
    service_breakdown,
    critical_span_ids,
  }
}

///|
fn pad_right(s : String, width : Int32) -> String {
  let len = s.length()
  if len >= width {
    if width <= 3 {
      s.clamped_view(start=0, end=width).to_owned()
    } else {
      s.clamped_view(start=0, end=width - 3).to_owned() + "..."
    }
  } else {
    s + String::make(width - len, ' ')
  }
}

///|
fn pad_left(s : String, width : Int32) -> String {
  let len = s.length()
  if len >= width {
    s
  } else {
    String::make(width - len, ' ') + s
  }
}

///|
/// Renders an OpenTelemetry trace as a terminal ASCII Gantt waterfall timeline,
/// optionally highlighting query-matched spans (`*`) and critical-path spans (`=`).
pub fn render_waterfall(
  trace : @model.Trace,
  matched_span_ids~ : Array[String] = [],
  highlight_critical_path~ : Bool = true,
  bar_width~ : Int32 = 36,
) -> String {
  let matched_set : Map[String, Bool] = Map([])
  for i = 0; i < matched_span_ids.length(); i = i + 1 {
    matched_set[matched_span_ids[i]] = true
  }
  let crit_set : Map[String, Bool] = Map([])
  if highlight_critical_path {
    let report = compute_critical_path(trace)
    for i = 0; i < report.critical_span_ids.length(); i = i + 1 {
      crit_set[report.critical_span_ids[i]] = true
    }
  }

  let buf = StringBuilder()
  let total_str = @model.format_duration_ns(trace.trace_duration_ns)
  buf.write_string(
    "Trace \{trace.trace_id} | Root: \{@model.root_label(trace.root_service_name, trace.root_name)} | Total: \{total_str} | Spans: \{trace.spans.length()}\n",
  )

  let label_col = 34
  let dur_col = 9
  let ruler_mid = @model.format_duration_ns(trace.trace_duration_ns / 2L)
  buf.write_string(pad_right("Service / Span", label_col))
  buf.write_string(" | ")
  buf.write_string(pad_left("Duration", dur_col))
  buf.write_string(" | ")
  let half = bar_width / 2
  let mid_width = bar_width - half - total_str.length()
  buf.write_string(pad_right("0ms", half))
  if mid_width > 0 {
    buf.write_string(pad_right(ruler_mid, mid_width))
  }
  buf.write_string(total_str)
  buf.write_char('\n')
  buf.write_string(String::make(label_col + dur_col + bar_width + 7, '-'))
  buf.write_char('\n')

  // Order spans by DFS pre-order (`nested_set_left`)
  let order : Array[Int32] = []
  for i = 0; i < trace.spans.length(); i = i + 1 {
    order.push(i)
  }
  order.sort_by(fn(a, b) {
    trace.spans[a].nested_set_left.compare(trace.spans[b].nested_set_left)
  })

  let trace_start = trace.start_time_unix_nano
  let trace_dur = if trace.trace_duration_ns > 0L {
    trace.trace_duration_ns.to_double()
  } else {
    1.0
  }

  for i = 0; i < order.length(); i = i + 1 {
    let sp = trace.spans[order[i]]
    let indent = if sp.depth == 0 {
      ""
    } else {
      String::make((sp.depth - 1) * 2, ' ') + "|- "
    }
    let mark_match = if matched_set.contains(sp.span_id) { "*" } else { " " }
    let mark_err = if sp.status == Error { "!" } else { " " }
    let label = "\{mark_match}\{mark_err}\{indent}\{sp.service_name()}:\{sp.name}"
    let dur_str = @model.format_duration_ns(sp.duration_ns())

    let rel_start = (sp.start_time_unix_nano - trace_start).to_double() /
      trace_dur
    let rel_end = (sp.end_time_unix_nano - trace_start).to_double() / trace_dur
    let mut start_col = (rel_start * bar_width.to_double()).floor().to_int()
    let mut end_col = (rel_end * bar_width.to_double()).ceil().to_int()
    if start_col < 0 {
      start_col = 0
    }
    if start_col >= bar_width {
      start_col = bar_width - 1
    }
    if end_col <= start_col {
      end_col = start_col + 1
    }
    if end_col > bar_width {
      end_col = bar_width
    }

    let fill_ch = if crit_set.contains(sp.span_id) { '=' } else { '-' }
    let bar = StringBuilder()
    for c = 0; c < bar_width; c = c + 1 {
      if c >= start_col && c < end_col {
        bar.write_char(fill_ch)
      } else {
        bar.write_char('.')
      }
    }

    buf.write_string(pad_right(label, label_col))
    buf.write_string(" | ")
    buf.write_string(pad_left(dur_str, dur_col))
    buf.write_string(" | ")
    buf.write_string(bar.to_string())
    buf.write_char('\n')
  }
  buf.write_string(
    "Legend: [*] matched  [!] error  [===] critical path  [---] non-critical",
  )
  buf.to_string()
}
